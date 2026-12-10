import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/config/app_config.dart';
import '../core/network/api_client.dart';
import '../core/security/rbac_policy.dart';
import '../core/services/notification_service.dart';
import '../core/services/offline_employee_service.dart';
import '../models/vms_visit_model.dart';
import 'auth_provider.dart';

/// Outcome of an authoritative visit lookup at the gate.
///
/// Distinguishing [none] from [failed] is essential: telling a visitor who holds
/// a valid booking that they have "no visit" because the network blipped is a
/// correctness failure, not a cosmetic one.
enum VisitLookupOutcome {
  /// Server (or warm cache) returned an open visit.
  found,

  /// Server answered definitively: this person has no open visit.
  none,

  /// We could not reach the server — the answer is UNKNOWN, not negative.
  failed,
}

class VisitLookupResult {
  final VisitLookupOutcome outcome;
  final VmsVisitModel? visit;
  final String? error;

  const VisitLookupResult(this.outcome, {this.visit, this.error});

  bool get isFound => outcome == VisitLookupOutcome.found;
  bool get isNone => outcome == VisitLookupOutcome.none;
  bool get isFailed => outcome == VisitLookupOutcome.failed;
}

class VmsProvider extends ChangeNotifier {
  final ApiClient _apiClient = ApiClient();

  /// Current user's RBAC policy. Set by the UI after auth so the provider can
  /// enforce host-scope on the client (defense-in-depth; server is authoritative).
  RbacPolicy _rbac = const RbacPolicy(null);


  void clearAll() {
    debugPrint('[VmsProvider] Purging all visits, approvals, and registered visitors.');
    _visits = [];
    _approvals = [];
    _myVisits = [];
    _myApprovals = [];
    _registeredVisitors = [];
    _analyticsData = null;
    _settingsData = null;
    _stats = {
      'total': 0,
      'checkedIn': 0,
      'checkedOut': 0,
      'scheduled': 0,
      'visitsToday': 0,
    };
    _isLoading = false;
    _isApprovalsLoading = false;
    _mineLoadedOnce = false;
    _mineError = null;
    notifyListeners();
  }

  void updateRbac(RbacPolicy policy) {
    if (_rbac.user?.id != policy.user?.id) {
      // Different (or no) user: host-scoped data must never carry over.
      _myVisits = [];
      _myApprovals = [];
      _mineLoadedOnce = false;
      _mineError = null;
    }
    _rbac = policy;
    if (!_rbac.canViewAllVisits && _activeStatusFilter == 'all') {
      _activeStatusFilter = 'scheduled';
    }
    notifyListeners();
  }

  RbacPolicy get rbac => _rbac;

  List<VmsVisitModel> _visits = [];
  List<VmsVisitModel> _approvals = [];

  // Host-scoped ("mine") data. Fetched with ?scope=mine so the SERVER restricts
  // results to visits where the signed-in user is the host — even for admins.
  // Kept separate from _visits/_approvals so the company-wide gate dashboard and
  // the personal host inbox never bleed into each other.
  List<VmsVisitModel> _myVisits = [];
  List<VmsVisitModel> _myApprovals = [];
  bool _isMineLoading = false;
  bool _mineLoadedOnce = false;
  String? _mineError;
  Future<void>? _mineInFlight;

  List<Map<String, dynamic>> _registeredVisitors = [];
  Map<String, dynamic>? _analyticsData;
  Map<String, dynamic>? _settingsData;

  Map<String, int> _stats = {
    'total': 0,
    'checkedIn': 0,
    'checkedOut': 0,
    'scheduled': 0,
    'visitsToday': 0,
  };

  bool _isLoading = false;
  bool _isApprovalsLoading = false;
  bool _isVisitorsLoading = false;
  bool _isAnalyticsLoading = false;
  String? _errorMessage;

  String _searchQuery = '';
  String _activeStatusFilter = 'all'; // 'all', 'scheduled', 'checked_in', 'checked_out', 'rejected', 'overstay'
  String _activeDateFilter = 'all'; // 'all', 'today', 'yesterday', 'past_7_days', 'past_month', 'custom'
  DateTime? _selectedCustomDate;
  DateTimeRange? _selectedCustomDateRange;
  String _scopeFilter = 'all'; // 'all', 'my'
  String _visitorScopeFilter = 'my'; // 'my', 'all'
  String _activeSection = 'visits'; // 'visits', 'approvals', 'visitors', 'overview'

  VmsProvider() {
    AuthProvider.registerSessionPurgeCallback(() => clearAll());
    _loadCachedVisits();
    NotificationService().visitorRevision.addListener(_onVisitorRevision);
  }

  Timer? _visitorRefreshDebounce;

  /// A visitor changed elsewhere: refresh the directory if this session has loaded it.
  void _onVisitorRevision() {
    if (_registeredVisitors.isEmpty && !_isVisitorsLoading) return;
    _visitorRefreshDebounce?.cancel();
    _visitorRefreshDebounce = Timer(const Duration(milliseconds: 800), fetchVisitors);
  }

  @override
  void dispose() {
    _visitorRefreshDebounce?.cancel();
    NotificationService().visitorRevision.removeListener(_onVisitorRevision);
    super.dispose();
  }

  // Getters
  List<VmsVisitModel> get visits => _filteredVisits;
  List<VmsVisitModel> get rawVisits => _visits;
  List<VmsVisitModel> get approvals => _approvals.where(_matchesDateFilter).toList();
  List<VmsVisitModel> get rawApprovals => _approvals;
  String get activeDateFilter => _activeDateFilter;
  DateTime? get selectedCustomDate => _selectedCustomDate;
  DateTimeRange? get selectedCustomDateRange => _selectedCustomDateRange;
  List<VmsVisitModel> get myVisits => _myVisits;
  List<VmsVisitModel> get myApprovals => _myApprovals;
  bool get isMineLoading => _isMineLoading;
  bool get mineLoadedOnce => _mineLoadedOnce;
  String? get mineError => _mineError;
  List<Map<String, dynamic>> get allRegisteredVisitors => _registeredVisitors;

  /// Scoped registered visitors: by default for hosts, only shows visitors
  /// registered by this user or invited in visits hosted by this user.
  List<Map<String, dynamic>> get registeredVisitors {
    if (_rbac.canViewAllVisits && _visitorScopeFilter == 'all') {
      return _registeredVisitors;
    }

    final hostVisitorPhones = _scopedVisits
        .map((v) => v.visitorMobile.replaceAll(RegExp(r'[^0-9]'), ''))
        .where((p) => p.isNotEmpty)
        .toSet();
    final hostVisitorNames = _scopedVisits
        .map((v) => v.visitorName.toLowerCase().trim())
        .where((n) => n.isNotEmpty)
        .toSet();
    final hostVisitorEmails = _scopedVisits
        .map((v) => (v.visitorEmail ?? '').toLowerCase().trim())
        .where((e) => e.isNotEmpty)
        .toSet();

    return _registeredVisitors.where((v) {
      if (_rbac.isHostOfVisitor(v)) return true;
      final phone = (v['phone'] ?? v['visitorMobile'] ?? v['mobile'] ?? '')
          .toString()
          .replaceAll(RegExp(r'[^0-9]'), '');
      if (phone.isNotEmpty && hostVisitorPhones.contains(phone)) return true;
      final name = (v['visitorName'] ?? v['name'] ?? '').toString().toLowerCase().trim();
      if (name.isNotEmpty && hostVisitorNames.contains(name)) return true;
      final email = (v['email'] ?? v['visitorEmail'] ?? '').toString().toLowerCase().trim();
      if (email.isNotEmpty && hostVisitorEmails.contains(email)) return true;
      return false;
    }).toList();
  }

  Map<String, dynamic>? get analyticsData => _analyticsData;
  Map<String, dynamic>? get settingsData => _settingsData;
  Map<String, int> get stats => _stats;
  bool get isLoading => _isLoading;
  /// True only during a full refreshAll() sync — used for the thin top bar so it
  /// never stays stuck on due to an incidental filter/list fetch.
  bool get isSyncing => _refreshing;
  bool get isApprovalsLoading => _isApprovalsLoading;
  bool get isVisitorsLoading => _isVisitorsLoading;
  bool get isAnalyticsLoading => _isAnalyticsLoading;
  String? get errorMessage => _errorMessage;
  String get searchQuery => _searchQuery;
  String get activeStatusFilter => _activeStatusFilter;
  String get scopeFilter => _scopeFilter;
  String get visitorScopeFilter => _visitorScopeFilter;
  String get activeSection => _activeSection;

  void setActiveSection(String section) {
    _activeSection = section;
    notifyListeners();
    if (section == 'visitors' && _registeredVisitors.isEmpty) {
      fetchVisitors();
    } else if (section == 'overview' && _analyticsData == null) {
      fetchAnalytics();
    } else if (section == 'approvals' && _approvals.isEmpty) {
      fetchMyApprovals();
    }
  }

  void setVisitorScopeFilter(String scope) {
    if (_visitorScopeFilter == scope) return;
    _visitorScopeFilter = scope;
    notifyListeners();
    fetchVisitors();
  }

  /// Find active or scheduled visit for a visitor by ID, mobile number, or name.
  /// Prioritizes:
  /// 1. Currently checked_in visit
  /// 2. Approved / scheduled / pre_registered / pending_approval visits
  VmsVisitModel? findActiveVisitForVisitor({
    String? visitorId,
    String? phone,
    String? name,
  }) {
    final cleanPhone = phone?.replaceAll(RegExp(r'[^0-9]'), '').trim() ?? '';
    final last10Phone = cleanPhone.length >= 10 ? cleanPhone.substring(cleanPhone.length - 10) : cleanPhone;
    final cleanName = name?.toLowerCase().trim() ?? '';

    bool matches(VmsVisitModel v) {
      if (visitorId != null && visitorId.isNotEmpty && v.visitorId != null && v.visitorId == visitorId) {
        return true;
      }
      if (last10Phone.isNotEmpty) {
        final vPhone = v.visitorMobile.replaceAll(RegExp(r'[^0-9]'), '');
        final vLast10 = vPhone.length >= 10 ? vPhone.substring(vPhone.length - 10) : vPhone;
        if (vLast10.isNotEmpty && vLast10 == last10Phone) return true;
      }
      // Exact name only, and only when no stronger key exists. Substring matching
      // ("Raj" vs "Rajesh") attached the wrong person's visit while offline.
      if (cleanName.isNotEmpty && v.visitorName.isNotEmpty &&
          (visitorId == null || visitorId.isEmpty) && last10Phone.isEmpty) {
        if (v.visitorName.toLowerCase().trim() == cleanName) return true;
      }
      return false;
    }

    final now = DateTime.now();
    final startOfToday = DateTime(now.year, now.month, now.day);

    // 1. Check for checked_in visit
    try {
      final checkedIn = _visits.firstWhere((v) => v.status == 'checked_in' && matches(v));
      return checkedIn;
    } catch (_) {}

    // 2. Check for approved, scheduled, pre_registered, or pending_approval for today or future
    try {
      final matchingVisits = _visits.where((v) =>
          ['approved', 'scheduled', 'pre_registered', 'pending_approval'].contains(v.status) && matches(v)).toList();

      // Filter to today or future visits (or missing expectedArrival)
      final validUpcoming = matchingVisits.where((v) {
        if (v.expectedArrival == null) return true;
        return !v.expectedArrival!.isBefore(startOfToday);
      }).toList();

      if (validUpcoming.isNotEmpty) {
        // Sort: soonest arrival first
        validUpcoming.sort((a, b) {
          final tA = a.expectedArrival ?? a.createdAt ?? DateTime.now();
          final tB = b.expectedArrival ?? b.createdAt ?? DateTime.now();
          return tA.compareTo(tB);
        });
        return validUpcoming.first;
      }
    } catch (_) {}

    return null;
  }

  /// AUTHORITATIVE visit resolution for a person recognised at the gate.
  ///
  /// [findActiveVisitForVisitor] only searches the locally cached `_visits`
  /// list, which is fetched periodically — so a visit scheduled moments ago is
  /// invisible and the kiosk wrongly reports "No Pre-Scheduled Visit Found".
  /// A gate decision must never depend on a stale cache, so this asks the server
  /// directly (scan-pass resolves by visitor phone and returns the live visit,
  /// including pending_approval), then falls back to the local cache if the
  /// network call fails.
  Future<VisitLookupResult> resolveVisitForVisitor({
    String? visitorId,
    String? phone,
    String? name,
  }) async {
    final cleanPhone = normalizePhone(phone);
    // Phone is the best key; a 24-hex visitor id is the fallback (scan-pass
    // resolves visitors by _id and visits by visitorId).
    final idKey = (visitorId != null && RegExp(r'^[0-9a-fA-F]{24}$').hasMatch(visitorId)) ? visitorId : '';
    final lookupKey = cleanPhone.isNotEmpty ? cleanPhone : idKey;

    // 1. Server truth, retried because this device shows intermittent DNS
    //    failures and a single blip must not decide a gate outcome.
    bool sawNetworkFailure = false;
    if (lookupKey.isNotEmpty) {
      const delays = [Duration(milliseconds: 250), Duration(milliseconds: 600), Duration(milliseconds: 1200)];
      for (var attempt = 0; attempt < delays.length; attempt++) {
        // Hard per-attempt cap. Without it, a DNS stall rode the 12s Dio connect
        // timeout on every retry (~36s total) and froze the gate flow.
        final res = await scanPassCode(lookupKey).timeout(
          const Duration(seconds: 4),
          onTimeout: () => {'matched': false, 'networkError': true, 'error': 'Visit lookup timed out'},
        );

        if (res['matched'] == true && res['visit'] is Map) {
          // A PARSE failure here is a data/code bug, not a connectivity problem.
          // Letting it escape made the kiosk claim "could not reach the server"
          // even though the lookup returned HTTP 200.
          try {
            final visit = VmsVisitModel.fromJson(Map<String, dynamic>.from(res['visit'] as Map));

            // If the visit returned is already checked_out, expired/rejected, or from a prior day,
            // do not treat it as an active visit for kiosk entry.
            final now = DateTime.now();
            final startOfToday = DateTime(now.year, now.month, now.day);
            final isPastSchedule = visit.expectedArrival != null && visit.expectedArrival!.isBefore(startOfToday);
            final isTerminal = visit.isCheckedOut || visit.isRejected || visit.isExpired;

            if (isTerminal || (isPastSchedule && !visit.isCheckedIn)) {
              debugPrint('[VMS] resolveVisitForVisitor: ignoring past/completed visit '
                  '(${visit.status}, scheduled: ${visit.expectedArrival})');
              fetchVisits(isSilent: true);
              return const VisitLookupResult(VisitLookupOutcome.none);
            }

            fetchVisits(isSilent: true); // keep the cache warm
            return VisitLookupResult(VisitLookupOutcome.found, visit: visit);
          } catch (e) {
            debugPrint('[VMS] visit parse FAILED (not a network issue): $e');
            return const VisitLookupResult(
              VisitLookupOutcome.failed,
              error: 'Visit record could not be read.',
            );
          }
        }

        if (res['networkError'] == true) {
          sawNetworkFailure = true;
          debugPrint('[VMS] visit lookup transport failure '
              '(attempt ${attempt + 1}/${delays.length}): ${res['error']}');
          if (attempt < delays.length - 1) {
            await Future.delayed(delays[attempt]);
            continue;
          }
          break; // retries exhausted
        }

        // Server answered definitively: visitor/pass known but no open visit.
        return const VisitLookupResult(VisitLookupOutcome.none);
      }
    }

    // 2. Transport failed — try the local cache before giving up.
    final cached = findActiveVisitForVisitor(visitorId: visitorId, phone: phone, name: name);
    if (cached != null) {
      return VisitLookupResult(VisitLookupOutcome.found, visit: cached);
    }

    // 3. We genuinely could not verify. Report FAILED — never "no visit" — so the
    //    kiosk doesn't tell a visitor with a valid booking that they have none.
    if (sawNetworkFailure || lookupKey.isEmpty) {
      return const VisitLookupResult(
        VisitLookupOutcome.failed,
        error: 'Could not reach the server to verify the visit.',
      );
    }
    return const VisitLookupResult(VisitLookupOutcome.none);
  }

  // Server /stats is already scope-correct; fallbacks count only in-scope visits.
  List<VmsVisitModel> get _scopedVisits => _rbac.canViewAllVisits
      ? _visits
      : _visits.where((v) => _rbac.isHostOf(v)).toList();

  int get totalVisits => _stats['total'] ?? _scopedVisits.length;
  int get totalCheckedIn => _stats['checkedIn'] ?? _scopedVisits.where((v) => v.isCheckedIn).length;
  int get totalCheckedOut => _stats['checkedOut'] ?? _scopedVisits.where((v) => v.isCheckedOut).length;
  int get totalScheduled => _stats['scheduled'] ?? _scopedVisits.where((v) => v.isScheduled).length;
  int get totalVisitsToday => _stats['visitsToday'] ?? 0;
  int get totalPendingApprovals => _approvals.length;

  List<VmsVisitModel> get _filteredVisits {
    return _visits.where((v) {
      // RBAC host-scope: users without full visibility only see visits they host.
      if (!_rbac.canViewAllVisits && !_rbac.isHostOf(v)) {
        return false;
      }

      // Filter by status
      if (_activeStatusFilter != 'all') {
        if (_activeStatusFilter == 'overstay') {
          if (!v.isOverstayed) return false;
        } else if (v.status != _activeStatusFilter) {
          return false;
        }
      }

      // Filter by search query (name, mobile, company, pass code, purpose, host)
      if (_searchQuery.trim().isNotEmpty) {
        final q = _searchQuery.trim().toLowerCase();
        final matchesName = v.visitorName.toLowerCase().contains(q);
        final matchesMobile = v.visitorMobile.toLowerCase().contains(q);
        final matchesOrg = v.organization.toLowerCase().contains(q);
        final matchesPass = v.passCode?.toLowerCase().contains(q) ?? false;
        final matchesPurpose = v.purpose.toLowerCase().contains(q);
        final matchesHost = v.hostEmployeeName.toLowerCase().contains(q);

        if (!matchesName &&
            !matchesMobile &&
            !matchesOrg &&
            !matchesPass &&
            !matchesPurpose &&
            !matchesHost) {
          return false;
        }
      }

      // Filter by Date
      if (!_matchesDateFilter(v)) {
        return false;
      }

      return true;
    }).toList();
  }

  void setSearchQuery(String query) {
    _searchQuery = query;
    notifyListeners();
  }

  void setStatusFilter(String filter) {
    _activeStatusFilter = filter;
    notifyListeners();
  }

  void setScopeFilter(String scope) {
    _scopeFilter = scope;
    fetchVisits();
  }

  bool _matchesDateFilter(VmsVisitModel v) {
    if (_activeDateFilter == 'all') return true;
    final targetDate = v.expectedArrival ?? v.actualArrival ?? v.createdAt;
    if (targetDate == null) return false;
    final now = DateTime.now();
    final startOfToday = DateTime(now.year, now.month, now.day);
    final endOfToday = DateTime(now.year, now.month, now.day, 23, 59, 59, 999);

    if (_activeDateFilter == 'today') {
      return !targetDate.isBefore(startOfToday) && !targetDate.isAfter(endOfToday);
    } else if (_activeDateFilter == 'yesterday') {
      final startOfYesterday = startOfToday.subtract(const Duration(days: 1));
      final endOfYesterday = DateTime(startOfYesterday.year, startOfYesterday.month, startOfYesterday.day, 23, 59, 59, 999);
      return !targetDate.isBefore(startOfYesterday) && !targetDate.isAfter(endOfYesterday);
    } else if (_activeDateFilter == 'past_7_days') {
      final start7 = startOfToday.subtract(const Duration(days: 7));
      return !targetDate.isBefore(start7) && !targetDate.isAfter(endOfToday);
    } else if (_activeDateFilter == 'past_month') {
      final start30 = startOfToday.subtract(const Duration(days: 30));
      return !targetDate.isBefore(start30) && !targetDate.isAfter(endOfToday);
    } else if (_activeDateFilter == 'custom') {
      if (_selectedCustomDate != null) {
        final start = DateTime(_selectedCustomDate!.year, _selectedCustomDate!.month, _selectedCustomDate!.day);
        final end = DateTime(_selectedCustomDate!.year, _selectedCustomDate!.month, _selectedCustomDate!.day, 23, 59, 59, 999);
        return !targetDate.isBefore(start) && !targetDate.isAfter(end);
      } else if (_selectedCustomDateRange != null) {
        final start = DateTime(_selectedCustomDateRange!.start.year, _selectedCustomDateRange!.start.month, _selectedCustomDateRange!.start.day);
        final end = DateTime(_selectedCustomDateRange!.end.year, _selectedCustomDateRange!.end.month, _selectedCustomDateRange!.end.day, 23, 59, 59, 999);
        return !targetDate.isBefore(start) && !targetDate.isAfter(end);
      }
    }
    return true;
  }

  void setDateFilter(String filter, {DateTime? customDate, DateTimeRange? customDateRange}) {
    _activeDateFilter = filter;
    _selectedCustomDate = customDate;
    _selectedCustomDateRange = customDateRange;
    notifyListeners();
    fetchVisits();
    fetchMyApprovals(isSilent: true);
  }

  /// Parses a list of raw visit maps, SKIPPING any individual record that fails
  /// instead of aborting the whole list.
  ///
  /// Previously one malformed/unparseable record threw and the entire visits list
  /// came back empty — which is how a real, existing visit ended up invisible to
  /// the kiosk ("No Pre-Scheduled Visit Found"). One bad row must never hide the
  /// other 11.
  static List<VmsVisitModel> parseVisitsSafely(List<dynamic> rawList) {
    final out = <VmsVisitModel>[];
    var failed = 0;
    for (final v in rawList) {
      try {
        if (v is Map) {
          out.add(VmsVisitModel.fromJson(Map<String, dynamic>.from(v)));
        }
      } catch (e) {
        failed++;
        debugPrint('[VMS] skipped unparseable visit: $e');
      }
    }
    if (failed > 0) {
      debugPrint('[VMS] parseVisitsSafely: ${out.length} ok, $failed skipped');
    }
    return out;
  }

  Future<void> _loadCachedVisits() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedStr = prefs.getString('vms_cached_visits');
      if (cachedStr != null && cachedStr.isNotEmpty) {
        final decoded = jsonDecode(cachedStr);
        if (decoded is List) {
          _visits = parseVisitsSafely(decoded);
          notifyListeners();
        }
      }
    } catch (_) {}
  }

  Future<void> _saveCachedVisits(List<dynamic> rawList) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('vms_cached_visits', jsonEncode(rawList));
    } catch (_) {}
  }

  bool _refreshing = false;

  Future<void> refreshAll() async {
    // Re-entrancy guard: overlapping refreshes (rebuilds, pull-to-refresh,
    // tab switches) must not leave the loading flag stuck on.
    if (_refreshing) return;
    _refreshing = true;
    _isLoading = true;
    _isApprovalsLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      // Each call is silent + self-guarded so one slow/failing request can never
      // hang the whole refresh or the top progress bar.
      await Future.wait([
        fetchVisits(isSilent: true).catchError((e) => debugPrint('[VMS] visits error: $e')),
        fetchStats().catchError((e) => debugPrint('[VMS] stats error: $e')),
        fetchMyApprovals(isSilent: true).catchError((e) => debugPrint('[VMS] approvals error: $e')),
      ]);
    } finally {
      _refreshing = false;
      _isLoading = false;
      _isApprovalsLoading = false;
      notifyListeners();
    }
  }

  Future<void> fetchVisits({bool isSilent = false}) async {
    if (!isSilent) {
      _isLoading = true;
      _errorMessage = null;
      notifyListeners();
    }

    try {
      // NOTE: Zod pagination schema requires page & limit as strings
      final queryParams = <String, dynamic>{
        'limit': '100',
        'page': '1',
        // Photo references instead of inline base64 (~26 MB → tens of KB).
        'media': 'url',
      };

      if (_activeDateFilter != 'all') {
        if (['today', 'yesterday', 'past_7_days', 'past_month'].contains(_activeDateFilter)) {
          queryParams['dateRange'] = _activeDateFilter;
        } else if (_activeDateFilter == 'custom') {
          if (_selectedCustomDate != null) {
            final y = _selectedCustomDate!.year.toString().padLeft(4, '0');
            final m = _selectedCustomDate!.month.toString().padLeft(2, '0');
            final d = _selectedCustomDate!.day.toString().padLeft(2, '0');
            queryParams['date'] = '$y-$m-$d';
          } else if (_selectedCustomDateRange != null) {
            final sy = _selectedCustomDateRange!.start.year.toString().padLeft(4, '0');
            final sm = _selectedCustomDateRange!.start.month.toString().padLeft(2, '0');
            final sd = _selectedCustomDateRange!.start.day.toString().padLeft(2, '0');
            final ey = _selectedCustomDateRange!.end.year.toString().padLeft(4, '0');
            final em = _selectedCustomDateRange!.end.month.toString().padLeft(2, '0');
            final ed = _selectedCustomDateRange!.end.day.toString().padLeft(2, '0');
            queryParams['startDate'] = '$sy-$sm-$sd';
            queryParams['endDate'] = '$ey-$em-$ed';
          }
        }
      }

      final res = await _apiClient.get(
        AppConfig.vmsVisitsEndpoint,
        queryParameters: queryParams,
      );

      if (res.data != null) {
        List<dynamic>? rawList;
        if (res.data['visits'] is List) {
          rawList = res.data['visits'] as List;
        } else if (res.data['data'] is List) {
          rawList = res.data['data'] as List;
        } else if (res.data is List) {
          rawList = res.data as List;
        }

        if (rawList != null) {
          _visits = parseVisitsSafely(rawList);
          _saveCachedVisits(rawList);
        }
      }
    } catch (e) {
      _errorMessage = 'Could not load visits: $e';
      debugPrint('[VMS] fetchVisits error: $e');
    } finally {
      if (!isSilent) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> fetchStats() async {
    try {
      final res = await _apiClient.get(AppConfig.vmsVisitsStatsEndpoint);
      if (res.data != null && res.data is Map<String, dynamic>) {
        final data = res.data as Map<String, dynamic>;
        _stats = {
          'total': (data['total'] as num?)?.toInt() ?? 0,
          'checkedIn': (data['checkedIn'] as num?)?.toInt() ?? 0,
          'checkedOut': (data['checkedOut'] as num?)?.toInt() ?? 0,
          'scheduled': (data['scheduled'] as num?)?.toInt() ?? 0,
          'visitsToday': (data['visitsToday'] as num?)?.toInt() ?? 0,
        };
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[VMS] fetchStats error: $e');
    }
  }

  Future<void> fetchMyApprovals({bool isSilent = false}) async {
    if (!isSilent) {
      _isApprovalsLoading = true;
      notifyListeners();
    }

    try {
      final queryParams = <String, dynamic>{'media': 'url'};
      if (_activeDateFilter != 'all') {
        if (['today', 'yesterday', 'past_7_days', 'past_month'].contains(_activeDateFilter)) {
          queryParams['dateRange'] = _activeDateFilter;
        } else if (_activeDateFilter == 'custom') {
          if (_selectedCustomDate != null) {
            final y = _selectedCustomDate!.year.toString().padLeft(4, '0');
            final m = _selectedCustomDate!.month.toString().padLeft(2, '0');
            final d = _selectedCustomDate!.day.toString().padLeft(2, '0');
            queryParams['date'] = '$y-$m-$d';
          } else if (_selectedCustomDateRange != null) {
            final sy = _selectedCustomDateRange!.start.year.toString().padLeft(4, '0');
            final sm = _selectedCustomDateRange!.start.month.toString().padLeft(2, '0');
            final sd = _selectedCustomDateRange!.start.day.toString().padLeft(2, '0');
            final ey = _selectedCustomDateRange!.end.year.toString().padLeft(4, '0');
            final em = _selectedCustomDateRange!.end.month.toString().padLeft(2, '0');
            final ed = _selectedCustomDateRange!.end.day.toString().padLeft(2, '0');
            queryParams['startDate'] = '$sy-$sm-$sd';
            queryParams['endDate'] = '$ey-$em-$ed';
          }
        }
      }

      final res = await _apiClient.get(AppConfig.vmsApprovalsEndpoint, queryParameters: queryParams);
      if (res.data != null) {
        List<dynamic>? rawList;
        // Backend GET /visits/my-approvals returns { visits, total, pendingCount }
        if (res.data['visits'] is List) {
          rawList = res.data['visits'] as List;
        } else if (res.data['approvals'] is List) {
          rawList = res.data['approvals'] as List;
        } else if (res.data['data'] is List) {
          rawList = res.data['data'] as List;
        }

        if (rawList != null) {
          final mapped = parseVisitsSafely(rawList);
          // Surface only visits that still need a host decision in the approvals queue.
          _approvals = mapped.where((v) => v.isPendingApproval).toList();
          // Oldest waiter first: the visitor at the gate longest is most urgent.
          _approvals.sort((a, b) => (a.waitingSince ?? a.createdAt ?? DateTime.now())
              .compareTo(b.waitingSince ?? b.createdAt ?? DateTime.now()));
          _isApprovalsLoading = false;
          notifyListeners(); // immediately unblock approvals tab!
        }
      }
    } catch (e) {
      debugPrint('[VMS] fetchMyApprovals error: $e');
    } finally {
      if (!isSilent) {
        _isApprovalsLoading = false;
        notifyListeners();
      }
    }
  }

  static List<dynamic>? _extractList(dynamic data, List<String> keys) {
    if (data is List) return data;
    if (data is Map) {
      for (final k in keys) {
        if (data[k] is List) return data[k] as List;
      }
    }
    return null;
  }

  /// Today's visits for the gate board (kiosk side panel). Leaves the
  /// dashboard's list and date filter untouched. Null when it couldn't load.
  Future<List<VmsVisitModel>?> fetchTodayGateVisits() async {
    try {
      final res = await _apiClient.get(AppConfig.vmsVisitsEndpoint, queryParameters: {
        'limit': '100',
        'page': '1',
        'media': 'url',
        'dateRange': 'today',
      });
      final raw = _extractList(res.data, const ['visits', 'data']);
      return raw == null ? const [] : parseVisitsSafely(raw);
    } catch (e) {
      debugPrint('[VMS] fetchTodayGateVisits error: $e');
      return null;
    }
  }

  /// Loads the signed-in user's OWN visits and pending approvals.
  ///
  /// Both requests carry `scope=mine`; the server applies host scope regardless
  /// of role, so nothing outside the user's hosting is ever sent to the device.
  /// Concurrent callers share one in-flight request.
  Future<void> fetchMine({bool isSilent = false}) {
    final existing = _mineInFlight;
    if (existing != null) return existing;
    final f = _fetchMineImpl(isSilent: isSilent);
    _mineInFlight = f;
    return f.whenComplete(() => _mineInFlight = null);
  }

  Future<void> _fetchMineImpl({bool isSilent = false}) async {
    if (!isSilent || !_mineLoadedOnce) {
      _isMineLoading = true;
      notifyListeners();
    }
    String? error;
    try {
      Future<Response<dynamic>?> safeGet(String url, Map<String, dynamic> q) async {
        try {
          return await _apiClient
              .get(url, queryParameters: q)
              .timeout(const Duration(seconds: 20));
        } catch (e) {
          debugPrint('[VMS] fetchMine $url failed: $e');
          error = 'Could not load your visits. Pull to retry.';
          return null;
        }
      }

      final results = await Future.wait([
        // media=url: photos come back as small, cacheable references instead of
        // inline base64 (which made these responses 25–50 MB).
        safeGet(AppConfig.vmsVisitsEndpoint, {'scope': 'mine', 'media': 'url', 'limit': '200', 'page': '1'}),
        safeGet(AppConfig.vmsApprovalsEndpoint, {'scope': 'mine', 'media': 'url'}),
      ]);

      {
        final visitsRaw = _extractList(results[0]?.data, const ['visits', 'data']);
        if (visitsRaw != null) {
          final parsed = parseVisitsSafely(visitsRaw);
          parsed.sort((a, b) {
            final tA = a.expectedArrival ?? a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
            final tB = b.expectedArrival ?? b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
            return tB.compareTo(tA);
          });
          _myVisits = parsed;
        }

        final apprRaw = _extractList(results[1]?.data, const ['visits', 'approvals', 'data']);
        if (apprRaw != null) {
          final pending = parseVisitsSafely(apprRaw).where((v) => v.isPendingApproval).toList();
          pending.sort((a, b) => (a.waitingSince ?? a.createdAt ?? DateTime.now())
              .compareTo(b.waitingSince ?? b.createdAt ?? DateTime.now()));
          _myApprovals = pending;
        }
        if (results.any((r) => r != null)) _mineLoadedOnce = true;
      }
    } catch (e) {
      error = 'Could not load your visits: $e';
      debugPrint('[VMS] fetchMine error: $e');
    } finally {
      _mineError = error;
      _isMineLoading = false;
      notifyListeners();
    }
  }

  /// Applies a local status change to host lists and re-syncs in the background.
  void _afterMineMutation(String visitId, {String? status, bool dropApproval = true}) {
    if (dropApproval) _myApprovals.removeWhere((v) => v.id == visitId);
    if (status != null) {
      final i = _myVisits.indexWhere((v) => v.id == visitId);
      if (i != -1) _myVisits[i] = _myVisits[i].copyWith(status: status);
    }
    notifyListeners();
    fetchMine(isSilent: true);
  }

  Future<void> fetchVisitors() async {
    _isVisitorsLoading = true;
    notifyListeners();

    try {
      const pageSize = 500; // server maximum per page
      final queryParams = <String, dynamic>{
        'page': '1',
        'limit': '$pageSize',
        // media=url: photo references instead of inline base64 (~26 MB → tens of KB).
        'media': 'url',
      };
      if (!_rbac.canViewAllVisits || _visitorScopeFilter == 'my') {
        queryParams['myVisitorsOnly'] = 'true';
      }

      // Page through the directory so phone/face reuse checks see everyone.
      final all = <Map<String, dynamic>>[];
      bool gotAnswer = false;
      for (var page = 1; page <= 20; page++) {
        queryParams['page'] = '$page';
        final res = await _apiClient.get(AppConfig.vmsVisitorsEndpoint, queryParameters: queryParams);
        final data = res.data;
        final rawList = data is Map ? (data['visitors'] ?? data['data']) : null;
        if (rawList is! List) break;
        gotAnswer = true;
        all.addAll(rawList.map((e) => Map<String, dynamic>.from(e as Map)));
        final total = int.tryParse((data as Map)['total']?.toString() ?? '') ?? 0;
        if (rawList.length < pageSize || all.length >= total) break;
      }
      // Deleted profiles must never be reused for a new visit.
      if (gotAnswer) _registeredVisitors = all.where((v) => v['status'] != 'deleted').toList();
    } catch (e) {
      debugPrint('[VMS] fetchVisitors error: $e');
    } finally {
      _isVisitorsLoading = false;
      notifyListeners();
    }
  }

  Future<void> fetchAnalytics({bool isSilent = false}) async {
    if (!isSilent) {
      _isAnalyticsLoading = true;
      notifyListeners();
    }
    try {
      final res = await _apiClient.get(AppConfig.vmsAnalyticsEndpoint);
      if (res.data != null && res.data is Map<String, dynamic>) {
        _analyticsData = res.data as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[VMS] fetchAnalytics error: $e');
    } finally {
      _isAnalyticsLoading = false;
      notifyListeners();
    }
  }

  Future<void> fetchSettings() async {
    try {
      final res = await _apiClient.get(AppConfig.vmsSettingsEndpoint);
      if (res.data != null && res.data is Map<String, dynamic>) {
        _settingsData = res.data as Map<String, dynamic>;
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[VMS] fetchSettings error: $e');
    }
  }

  /// Fetches the company's active Digital NDA configuration (title, version,
  /// content/body, optional poster image) from VMS settings so the walk-in
  /// visitor can read the actual agreement served from the DB before accepting.
  /// Returns null if unavailable.
  Future<Map<String, dynamic>?> fetchNdaConfig() async {
    // The settings endpoint responds as { settings: {...}, metrics: {...} },
    // so the NDA block lives at settings.nda — NOT at the top level.
    Map<String, dynamic>? extractNda(dynamic root) {
      if (root is! Map) return null;
      // Handle both the wrapped ({settings:{nda}}) and any flat ({nda}) shape.
      final settings = root['settings'] is Map ? root['settings'] as Map : root;
      final nda = settings['nda'];
      return nda is Map ? Map<String, dynamic>.from(nda) : null;
    }

    try {
      // Reuse cached settings if we already have them.
      final cached = extractNda(_settingsData);
      if (cached != null) return cached;

      final res = await _apiClient.get(AppConfig.vmsSettingsEndpoint);
      final data = res.data;
      if (data is Map) {
        _settingsData = Map<String, dynamic>.from(data);
        return extractNda(data);
      }
      return null;
    } catch (e) {
      debugPrint('[VMS] fetchNdaConfig error: $e');
      return null;
    }
  }

  Future<Map<String, dynamic>> scheduleVisit({
    required String visitorName,
    required String visitorMobile,
    String? visitorEmail,
    String? organization,
    String? visitorCategory,
    required String purpose,
    DateTime? expectedArrival,
    DateTime? expectedDeparture,
    double durationHours = 2.0,
    String? hostEmployeeId,
    String? hostEmployeeName,
    String? belongings,
    String? lunchPreference,
    String? passCode,
  }) async {
    try {
      final payload = <String, dynamic>{
        'visitorName': visitorName.trim(),
        'visitorMobile': visitorMobile.trim(),
        'purpose': purpose.trim(),
        'durationHours': durationHours,
        'lunchPreference': lunchPreference ?? 'none',
      };

      if (visitorEmail != null && visitorEmail.trim().isNotEmpty) {
        payload['visitorEmail'] = visitorEmail.trim();
      }
      if (organization != null && organization.trim().isNotEmpty) {
        payload['organization'] = organization.trim();
      }
      if (visitorCategory != null && visitorCategory.trim().isNotEmpty) {
        payload['visitorCategory'] = visitorCategory.trim();
      }
      if (expectedArrival != null) {
        payload['expectedArrival'] = expectedArrival.toIso8601String();
      }
      if (expectedDeparture != null) {
        payload['expectedDeparture'] = expectedDeparture.toIso8601String();
      }
      if (hostEmployeeId != null && hostEmployeeId.isNotEmpty) {
        payload['hostEmployeeId'] = hostEmployeeId;
      }
      if (hostEmployeeName != null && hostEmployeeName.isNotEmpty) {
        payload['hostEmployeeName'] = hostEmployeeName;
      }
      if (belongings != null && belongings.trim().isNotEmpty) {
        payload['belongings'] = belongings.trim();
      }
      if (passCode != null && passCode.trim().isNotEmpty) {
        payload['passCode'] = passCode.trim();
      }

      final res = await _apiClient.post(
        AppConfig.vmsVisitsEndpoint,
        data: payload,
      );

      if (res.statusCode == 200 || res.statusCode == 201) {
        final resData = res.data as Map<String, dynamic>?;
        final passCode = resData?['passCode']?.toString();
        final passLink = resData?['passLink']?.toString();
        final message = resData?['message']?.toString() ?? 'Visit pre-registered successfully!';

        // Refresh visits list and stats in background
        fetchVisits(isSilent: true);
        fetchStats();

        return {
          'success': true,
          'message': message,
          'passCode': passCode,
          'passLink': passLink,
          'visit': resData?['visit'] != null
              ? VmsVisitModel.fromJson(resData!['visit'] as Map<String, dynamic>)
              : null,
        };
      }

      return {
        'success': false,
        'error': 'Failed to schedule visit. Unexpected response (${res.statusCode})',
      };
    } on DioException catch (e) {
      String errorMessage = 'Failed to pre-register visitor.';
      if (e.response?.data != null && e.response?.data is Map) {
        final err = (e.response!.data as Map)['error'] ?? (e.response!.data as Map)['message'];
        if (err != null) errorMessage = err.toString();
      } else if (e.message != null) {
        errorMessage = e.message!;
      }
      return {
        'success': false,
        'error': errorMessage,
      };
    } catch (e) {
      return {
        'success': false,
        'error': 'An unexpected error occurred: $e',
      };
    }
  }

  /// Build the public self-registration link for a pass code.
  /// This is the link a visitor opens to complete their biometric face enrollment.
  String selfRegistrationLink(String passCode) =>
      '${AppConfig.baseUrl}/vms/preregister/${passCode.trim()}';

  /// Build the public digital pass credential link for an approved visit.
  String digitalPassLink(String passCode) =>
      '${AppConfig.baseUrl}/vms/pass/${passCode.trim()}';

  /// Normalizes a phone number down to its last-10 significant digits so
  /// numbers written with/without country code or formatting compare equal.
  static String normalizePhone(String? raw) {
    final digits = (raw ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    return digits.length >= 10 ? digits.substring(digits.length - 10) : digits;
  }

  /// Strips any `data:image/...;base64,` prefix, returning raw base64 (what the
  /// Python FR service expects).
  static String _rawBase64(String value) {
    final v = value.trim();
    final idx = v.indexOf('base64,');
    if (v.startsWith('data:') && idx != -1) {
      return v.substring(idx + 'base64,'.length);
    }
    return v;
  }

  /// Ensures the value is a browser-renderable image data URL using the given
  /// [mime] (must match the actual bytes, or the web renders a blank image).
  static String _asImageDataUrl(String value, [String mime = 'image/jpeg']) {
    final v = value.trim();
    if (v.startsWith('data:') || v.startsWith('http://') || v.startsWith('https://')) {
      return v;
    }
    return 'data:$mime;base64,$v';
  }

  /// Whether the visitor's face is enrolled for gate recognition. Prefers the
  /// server's embedding state; falls back to "has a photo" for responses that
  /// don't carry it (e.g. /visitors/lookup).
  static bool visitorHasFace(Map? v) {
    if (v == null) return false;
    final flag = v['hasFaceEmbedding'];
    if (flag is bool) return flag;
    final emb = v['embedding_arcface'];
    if (emb is List && emb.isNotEmpty) return true;
    final state = v['embeddingState']?.toString();
    if (state != null && state.isNotEmpty) {
      return state == 'formed' || state == 'reformed' || state == 'pending_approval';
    }
    final photo = v['photoUrl'] ?? v['photo'] ?? v['visitorPhoto'] ?? v['faceImage'] ?? v['imageUrl'] ?? v['avatar'];
    return photo != null && photo.toString().trim().isNotEmpty;
  }

  /// A 409 from POST /visitors that may be resolved by using the existing
  /// profile: same phone or email, and the face (if any) agrees. Name, photo
  /// and face-only matches are other people (or need an operator decision).
  static bool isReusableDuplicate(Map res) {
    if (res['isDuplicate'] != true || res['faceMismatch'] == true) return false;
    final t = res['duplicateType']?.toString();
    return t == 'phone' || t == 'email';
  }

  /// Profile fields PUT /visitors/:id resets to blank/defaults when missing.
  /// Spread this under any partial update so nothing is wiped.
  static Map<String, dynamic> visitorProfilePayload(Map v) {
    final out = <String, dynamic>{};
    void put(String key, List<String> sources) {
      for (final s in sources) {
        final val = v[s];
        if (val != null && val.toString().trim().isNotEmpty) {
          out[key] = val;
          return;
        }
      }
    }

    put('visitorName', ['visitorName', 'name']);
    put('name', ['visitorName', 'name']);
    put('phone', ['phone', 'visitorMobile']);
    put('email', ['email', 'visitorEmail']);
    put('organization', ['organization', 'companyName']);
    put('visitorType', ['visitorType']);
    put('visitorCategory', ['visitorCategory']);
    put('idType', ['idType']);
    put('idNumber', ['idNumber']);
    put('purpose', ['purpose']);
    put('belongings', ['belongings']);
    return out;
  }

  /// Enrolls (or replaces) an existing visitor's face. The server runs its
  /// face gate on the new photoUrl and forms the embedding synchronously.
  Future<Map<String, dynamic>> enrollVisitorFace(Map visitor, Uint8List jpegBytes) async {
    final id = (visitor['_id'] ?? visitor['id'])?.toString();
    if (id == null || id.isEmpty) return {'success': false, 'error': 'Visitor id missing'};
    // PUT replaces the whole profile, so start from the server copy (lookup and
    // list maps omit idType/idNumber/belongings, which would otherwise be wiped).
    final full = await fetchVisitorProfile(id);
    if (full == null) {
      return {'success': false, 'error': 'Could not load the visitor profile. Check the connection and try again.'};
    }
    final res = await updateVisitor(id, {
      ...visitorProfilePayload(full),
      'photoUrl': _asImageDataUrl(base64Encode(jpegBytes)),
    });
    if (res['success'] == true) {
      final idx = _registeredVisitors.indexWhere((v) => (v['_id'] ?? v['id'])?.toString() == id);
      if (idx != -1) {
        _registeredVisitors[idx] = {..._registeredVisitors[idx], 'hasFaceEmbedding': true, 'embeddingState': 'formed'};
        notifyListeners();
      }
    }
    return res;
  }

  /// Finds an already-registered visitor by phone number (normalized), if one
  /// exists in the loaded directory. Returns the raw visitor map or null.
  Map<String, dynamic>? findRegisteredVisitorByPhone(String? phone) {
    final target = normalizePhone(phone);
    if (target.isEmpty) return null;
    for (final v in _registeredVisitors) {
      final vPhone = normalizePhone(
        (v['phone'] ?? v['visitorMobile'] ?? v['mobile'] ?? '').toString(),
      );
      if (vPhone.isNotEmpty && vPhone == target) return v;
    }
    return null;
  }

  /// Authoritative, directory-wide duplicate check for a phone number (and/or
  /// email) against the ENTIRE enterprise visitor database via the server.
  ///
  /// The local [findRegisteredVisitorByPhone] only scans the first page of
  /// visitors held in memory (fetchVisitors caps at 100), so it silently misses
  /// matches in larger directories. This hits GET /visitors/lookup which the
  /// backend runs against all visitors (current tenant first, then global).
  ///
  /// Returns:
  ///   { 'exists': bool, 'visitor': Map?|null, 'isGlobalDirectoryMatch': bool }
  Future<Map<String, dynamic>> lookupVisitorByContact({String? phone, String? email}) async {
    final cleanPhone = (phone ?? '').trim();
    final cleanEmail = (email ?? '').trim();
    if (cleanPhone.isEmpty && cleanEmail.isEmpty) {
      return {'exists': false, 'visitor': null, 'isGlobalDirectoryMatch': false};
    }

    try {
      final res = await _apiClient.get(
        AppConfig.vmsVisitorLookupEndpoint,
        queryParameters: {
          if (cleanPhone.isNotEmpty) 'phone': cleanPhone,
          if (cleanEmail.isNotEmpty) 'email': cleanEmail,
        },
      );

      final data = res.data;
      if (data is Map && data['exists'] == true) {
        return {
          'exists': true,
          'visitor': data['visitor'] is Map
              ? Map<String, dynamic>.from(data['visitor'] as Map)
              : null,
          'isGlobalDirectoryMatch': data['isGlobalDirectoryMatch'] == true,
        };
      }
      return {'exists': false, 'visitor': null, 'isGlobalDirectoryMatch': false};
    } catch (e) {
      debugPrint('[VMS] lookupVisitorByContact error: $e');
      // On failure, fall back to the locally-loaded directory so we still catch
      // duplicates that happen to be in the current page.
      final local = findRegisteredVisitorByPhone(cleanPhone);
      if (local != null) {
        return {'exists': true, 'visitor': local, 'isGlobalDirectoryMatch': false};
      }
      return {'exists': false, 'visitor': null, 'isGlobalDirectoryMatch': false};
    }
  }

  /// Dynamic organization/company suggestions ranked by visit frequency, so the
  /// walk-in form can autocomplete against companies already in the DB (or let
  /// the operator type a brand-new one). Mirrors the web registration modal.
  ///
  /// Backend: GET /visitors/organizations/suggestions?q=&limit=
  /// Returns a list of company name strings (most frequent first).
  Future<List<String>> fetchOrganizationSuggestions({String? q, int limit = 30}) async {
    try {
      final res = await _apiClient.get(
        AppConfig.vmsOrgSuggestionsEndpoint,
        queryParameters: {
          if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
          'limit': '$limit',
        },
      );

      final data = res.data;
      final raw = (data is Map && data['suggestions'] is List) ? data['suggestions'] as List : const [];
      final names = <String>[];
      for (final item in raw) {
        if (item is Map && item['name'] != null) {
          final name = item['name'].toString().trim();
          if (name.isNotEmpty) names.add(name);
        } else if (item is String && item.trim().isNotEmpty) {
          names.add(item.trim());
        }
      }
      return names;
    } catch (e) {
      debugPrint('[VMS] fetchOrganizationSuggestions error: $e');
      return const [];
    }
  }

  /// Step 1 of the guided flow — register a visitor PROFILE only (no schedule yet).
  ///
  /// Uses POST /visitors with isPreRegistration:true so a government ID is not
  /// required at this stage. Returns the created visitorId (and passCode/link if
  /// the backend issued one for self-registration).
  Future<Map<String, dynamic>> registerVisitorProfile({
    required String visitorName,
    required String visitorMobile,
    String? visitorEmail,
    String? organization,
    String? visitorCategory,
    String? purpose,
    String? hostEmployeeId,
    String? hostEmployeeName,
    String? photoBase64,
    String? photoUrl,
    String photoMime = 'image/jpeg',
    String? signatureData,
    bool ndaAccepted = false,
    String? ndaVersion,
  }) async {
    try {
      final payload = <String, dynamic>{
        'visitorName': visitorName.trim(),
        'name': visitorName.trim(),
        'phone': visitorMobile.trim(),
        'isPreRegistration': true,
        // NDA acceptance is driven ONLY by explicit visitor consent, never by the
        // mere presence of a signature stroke.
        if (ndaAccepted) 'ndaAccepted': true,
        if (ndaAccepted && ndaVersion != null && ndaVersion.isNotEmpty) 'ndaVersion': ndaVersion,
        if (ndaAccepted && signatureData != null && signatureData.isNotEmpty) 'signatureData': signatureData,
        if (ndaAccepted && signatureData != null && signatureData.isNotEmpty) 'signatureUrl': signatureData,
        if (visitorEmail != null && visitorEmail.trim().isNotEmpty) 'email': visitorEmail.trim(),
        if (organization != null && organization.trim().isNotEmpty) 'organization': organization.trim(),
        if (visitorCategory != null && visitorCategory.trim().isNotEmpty) 'visitorCategory': visitorCategory.trim(),
        if (purpose != null && purpose.trim().isNotEmpty) 'purpose': purpose.trim(),
        if (hostEmployeeId != null && hostEmployeeId.isNotEmpty) 'hostEmployeeId': hostEmployeeId,
        if (hostEmployeeName != null && hostEmployeeName.isNotEmpty) 'hostEmployeeName': hostEmployeeName,
        // The backend forms the ArcFace embedding from `photo_base64` (raw base64 is
        // fine) and stores `photoUrl` VERBATIM for <img> display. So photoUrl MUST be
        // a proper data URL — sending raw base64 there rendered a blank/black photo in
        // the web directory even though the face enrolled fine.
        if (photoBase64 != null && photoBase64.isNotEmpty) 'photo_base64': _rawBase64(photoBase64),
        // A real hosted URL (if provided) wins for storage; otherwise store a data URL.
        if (photoUrl != null && photoUrl.isNotEmpty)
          'photoUrl': photoUrl
        else if (photoBase64 != null && photoBase64.isNotEmpty)
          'photoUrl': _asImageDataUrl(photoBase64, photoMime),
      };

      final res = await _apiClient.post(AppConfig.vmsVisitorsEndpoint, data: payload);

      if (res.statusCode == 200 || res.statusCode == 201) {
        final data = res.data as Map<String, dynamic>?;
        final visitor = data?['visitor'] as Map<String, dynamic>?;
        final visitorId = (visitor?['_id'] ?? visitor?['id'])?.toString();
        final passCode = visitor?['passCode']?.toString();

        // Refresh the directory in the background.
        fetchVisitors();

        return {
          'success': true,
          'visitorId': visitorId,
          'passCode': passCode,
          'selfRegistrationLink': passCode != null ? selfRegistrationLink(passCode) : null,
          'visitor': visitor,
          'message': 'Visitor profile registered',
        };
      }

      return {
        'success': false,
        'error': 'Failed to register visitor (${res.statusCode})',
      };
    } on DioException catch (e) {
      final data = e.response?.data;
      // A duplicate visitor already exists — surface it so the UI can reuse it.
      if (e.response?.statusCode == 409 && data is Map) {
        return {
          'success': false,
          'isDuplicate': true,
          // phone | email | name | photo_url | biometric_vector | identity_conflict
          'duplicateType': data['duplicateType']?.toString(),
          'faceMismatch': data['faceMismatch'] == true,
          'existingVisitor': data['existingVisitor'],
          'error': data['error']?.toString() ?? 'This visitor already exists.',
        };
      }
      return {
        'success': false,
        'error': (data is Map ? (data['error'] ?? data['message']) : null)?.toString() ??
            e.message ??
            'Failed to register visitor',
      };
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Step 2 of the guided flow — schedule a visit for an EXISTING visitor.
  ///
  /// Uses POST /visitors/:id/schedule and returns the issued pass details.
  Future<Map<String, dynamic>> scheduleForVisitor(
    String visitorId, {
    required String purpose,
    DateTime? expectedArrival,
    DateTime? expectedDeparture,
    double durationHours = 2.0,
    String? hostEmployeeId,
    String? hostEmployeeName,
    String? declaredAssets,
    String? lunchPreference,
  }) async {
    try {
      final payload = <String, dynamic>{
        'purpose': purpose.trim(),
        'durationHours': durationHours,
        'lunchPreference': lunchPreference ?? 'none',
        if (expectedArrival != null) 'expectedArrival': expectedArrival.toIso8601String(),
        if (expectedDeparture != null) 'expectedDeparture': expectedDeparture.toIso8601String(),
        if (hostEmployeeId != null && hostEmployeeId.isNotEmpty) 'hostEmployeeId': hostEmployeeId,
        if (hostEmployeeName != null && hostEmployeeName.isNotEmpty) 'hostEmployeeName': hostEmployeeName,
        if (declaredAssets != null && declaredAssets.trim().isNotEmpty) 'declaredAssets': declaredAssets.trim(),
      };

      final res = await _apiClient.post(
        '${AppConfig.vmsVisitorsEndpoint}/$visitorId/schedule',
        data: payload,
      );

      if (res.statusCode == 200 || res.statusCode == 201) {
        final data = res.data as Map<String, dynamic>?;
        final rawVisit = data?['visit'] as Map<String, dynamic>?;
        final visit = rawVisit != null ? VmsVisitModel.fromJson(rawVisit) : null;
        final passCode = visit?.passCode ?? rawVisit?['passCode']?.toString();

        if (visit != null) {
          _visits.removeWhere((v) => v.id == visit.id);
          _visits.insert(0, visit);
          _myVisits.removeWhere((v) => v.id == visit.id);
          _myVisits.insert(0, visit);
          notifyListeners();
        }

        fetchVisits(isSilent: true);
        fetchStats();

        return {
          'success': true,
          'message': data?['message']?.toString() ?? 'Visit scheduled successfully',
          'visit': visit,
          'passCode': passCode,
          'passLink': passCode != null ? selfRegistrationLink(passCode) : null,
        };
      }

      return {'success': false, 'error': 'Failed to schedule visit (${res.statusCode})'};
    } on DioException catch (e) {
      final data = e.response?.data;
      return {
        'success': false,
        'error': (data is Map ? (data['error'] ?? data['message']) : null)?.toString() ??
            e.message ??
            'Failed to schedule visit',
        'code': data is Map ? data['code']?.toString() : null,
        'requiresBiometricRegistration': data is Map ? data['requiresBiometricRegistration'] == true : false,
        'passCode': data is Map ? data['passCode']?.toString() : null,
        'preregisterLink': data is Map ? data['preregisterLink']?.toString() : null,
      };
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  Future<Map<String, dynamic>> approveVisit(String visitId, {String? note, bool directCheckin = false}) async {
    try {
      final res = await _apiClient.patch(
        '${AppConfig.vmsVisitsEndpoint}/$visitId/approve',
        data: {
          'notes': note ?? 'Approved via Bharatlytics Mobile',
          // Admit straight in (server only honours it when NDA/SOP are complete).
          if (directCheckin) 'directCheckin': true,
        },
      );

      if (res.statusCode == 200 || res.statusCode == 204) {
        final status = res.data is Map && res.data['visit'] is Map ? res.data['visit']['status']?.toString() : null;

        // Optimistically remove from approvals
        _approvals.removeWhere((v) => v.id == visitId);
        _afterMineMutation(visitId, status: status ?? 'approved');

        // Refresh lists
        fetchVisits(isSilent: true);
        fetchStats();
        fetchMyApprovals(isSilent: true);

        return {
          'success': true,
          'checkedIn': status == 'checked_in',
          'message': status == 'checked_in' ? 'Approved and checked in' : 'Visit approved successfully',
        };
      }
      return {
        'success': false,
        'error': res.data?['error'] ?? 'Approval failed',
      };
    } on DioException catch (e) {
      return {
        'success': false,
        'error': e.response?.data?['error'] ?? e.message ?? 'Approval failed',
      };
    } catch (e) {
      return {
        'success': false,
        'error': e.toString(),
      };
    }
  }

  Future<Map<String, dynamic>> rejectVisit(String visitId, String reason) async {
    try {
      final res = await _apiClient.patch(
        '${AppConfig.vmsVisitsEndpoint}/$visitId/reject',
        data: {'reason': reason.trim().isNotEmpty ? reason.trim() : 'Declined by host'},
      );

      if (res.statusCode == 200 || res.statusCode == 204) {
        _approvals.removeWhere((v) => v.id == visitId);
        _afterMineMutation(visitId, status: 'rejected');

        fetchVisits(isSilent: true);
        fetchStats();
        fetchMyApprovals(isSilent: true);

        return {
          'success': true,
          'message': 'Visit rejected',
        };
      }
      return {
        'success': false,
        'error': res.data?['error'] ?? 'Rejection failed',
      };
    } on DioException catch (e) {
      return {
        'success': false,
        'error': e.response?.data?['error'] ?? e.message ?? 'Rejection failed',
      };
    } catch (e) {
      return {
        'success': false,
        'error': e.toString(),
      };
    }
  }

  Future<Map<String, dynamic>> extendVisit(
    String visitId, {
    double additionalHours = 1.0,
    String reason = 'Meeting extended by host',
  }) async {
    try {
      final res = await _apiClient.patch(
        '${AppConfig.vmsVisitsEndpoint}/$visitId/extend',
        data: {
          'additionalHours': additionalHours,
          'extensionReason': reason,
        },
      );

      if (res.statusCode == 200) {
        fetchVisits(isSilent: true);
        fetchStats();
        fetchMine(isSilent: true);
        return {
          'success': true,
          'message': 'Visit extended by ${additionalHours.toStringAsFixed(1)} hr(s)',
        };
      }
      return {
        'success': false,
        'error': res.data?['error'] ?? 'Extend failed',
      };
    } on DioException catch (e) {
      return {
        'success': false,
        'error': e.response?.data?['error'] ?? e.message ?? 'Extend failed',
      };
    } catch (e) {
      return {
        'success': false,
        'error': e.toString(),
      };
    }
  }

  /// Authorize / clear visitor exit (Host concludes meeting or grants clearance).
  ///
  /// Backend: PATCH /api/modules/vms/visits/:id/approve-exit
  Future<Map<String, dynamic>> approveExit(String visitId) async {
    try {
      final res = await _apiClient.patch(
        '${AppConfig.vmsVisitsEndpoint}/$visitId/approve-exit',
      );

      if (res.statusCode == 200) {
        fetchVisits(isSilent: true);
        fetchStats();
        fetchMine(isSilent: true);
        return {
          'success': true,
          'message': res.data?['message'] ?? 'Host exit clearance granted',
          'visit': res.data?['visit'],
        };
      }
      return {
        'success': false,
        'error': res.data?['error'] ?? 'Exit authorization failed',
      };
    } on DioException catch (e) {
      return {
        'success': false,
        'error': e.response?.data?['error'] ?? e.message ?? 'Exit authorization failed',
      };
    } catch (e) {
      return {
        'success': false,
        'error': e.toString(),
      };
    }
  }

  /// Check a visitor in at the gate.
  ///
  /// Backend: PATCH /api/modules/vms/visits/:id/checkin
  /// May respond 403 COMPLIANCE_PENDING (NDA/SOP not signed) or
  /// SECURITY_WATCHLIST_RESTRICTION. Pass [guardOverride] to bypass a pending
  /// NDA/SOP, and [guardSecurityOverride] to override a watchlist block.
  Future<Map<String, dynamic>> checkInVisit(
    String visitId, {
    bool guardOverride = false,
    bool guardSecurityOverride = false,
    String? guardOverrideReason,
    String? deviceLocation,
    String? passCode,
  }) async {
    try {
      final payload = <String, dynamic>{
        if (guardOverride) 'guardOverride': true,
        if (guardOverride) 'bypassNda': true,
        if (guardSecurityOverride) 'guardSecurityOverride': true,
        if ((guardOverride || guardSecurityOverride) && guardOverrideReason != null && guardOverrideReason.trim().isNotEmpty)
          'guardOverrideReason': guardOverrideReason.trim(),
        if (deviceLocation != null && deviceLocation.trim().isNotEmpty)
          'deviceLocation': deviceLocation.trim(),
        if (passCode != null && passCode.trim().isNotEmpty)
          'passCode': passCode.trim(),
      };

      final res = await _apiClient.patch(
        '${AppConfig.vmsVisitsEndpoint}/$visitId/checkin',
        data: payload,
      );

      if (res.statusCode == 200 || res.statusCode == 204) {
        fetchVisits(isSilent: true);
        fetchStats();
        fetchMyApprovals(isSilent: true);

        final already = res.data is Map && res.data['alreadyCheckedIn'] == true;
        return {
          'success': true,
          // A repeat (retry after timeout / another gate) is still a success.
          'alreadyCheckedIn': already,
          'message': already ? 'Visitor was already checked in' : 'Visitor checked in',
          'visit': res.data?['visit'] != null
              ? VmsVisitModel.fromJson(Map<String, dynamic>.from(res.data!['visit'] as Map))
              : null,
        };
      }
      return {
        'success': false,
        'error': res.data?['error'] ?? res.data?['message'] ?? 'Check-in failed',
      };
    } on DioException catch (e) {
      final data = e.response?.data;
      final errCode = data is Map ? data['error']?.toString() : null;
      final isTransport = e.response == null || isTransientNetworkError(e);
      return {
        'success': false,
        // COMPLIANCE_PENDING, SECURITY_WATCHLIST_RESTRICTION, HOST_APPROVAL_PENDING,
        // VISIT_NOT_TODAY, VISIT_CANCELLED, VISIT_STATE_CHANGED, ...
        'code': errCode != null && RegExp(r'^[A-Z_]+$').hasMatch(errCode) ? errCode : null,
        'statusCode': e.response?.statusCode,
        'networkError': isTransport,
        'missingRequirements':
            data is Map ? data['missingRequirements'] : null,
        'error': isTransport
            ? 'No connection to the server. The visitor was NOT checked in — retry when online.'
            : (data is Map ? (data['message'] ?? data['error']) : null) ?? e.message ?? 'Check-in failed',
      };
    } catch (e) {
      return {
        'success': false,
        'error': e.toString(),
      };
    }
  }

  /// Record the visitor's NDA (and safety rules) on a visit, signed on the gate
  /// device. The server also copies it to the visitor's profile, so the next
  /// visit is not blocked again.
  ///
  /// Backend: PATCH /api/modules/vms/visits/:id/sign-nda (gate staff or the host).
  /// [signatureData] is a `data:image/png;base64,...` image of the signature.
  Future<Map<String, dynamic>> signVisitNda(
    String visitId, {
    required String signatureData,
    bool sopAccepted = true,
  }) async {
    try {
      final res = await _apiClient.patch(
        '${AppConfig.vmsVisitsEndpoint}/$visitId/sign-nda',
        data: {'signatureData': signatureData, 'sopAccepted': sopAccepted},
      );
      if (res.statusCode == 200) return {'success': true};
      final d = res.data;
      return {'success': false, 'error': (d is Map ? (d['error'] ?? d['message']) : null)?.toString() ?? 'Could not record the NDA.'};
    } on DioException catch (e) {
      final d = e.response?.data;
      return {
        'success': false,
        'networkError': e.response == null,
        'error': e.response == null
            ? 'No connection to the server. The NDA was NOT recorded — retry when online.'
            : (d is Map ? (d['error'] ?? d['message']) : null)?.toString() ?? 'Could not record the NDA.',
      };
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Check a visitor out at the gate.
  ///
  /// Backend: PATCH /api/modules/vms/visits/:id/checkout
  /// May respond 400 with cooldownActive when the departure cooldown window is
  /// still active; pass [guardOverride] with a [guardOverrideReason] to bypass.
  Future<Map<String, dynamic>> checkOutVisit(
    String visitId, {
    bool guardOverride = false,
    String? guardOverrideReason,
    bool? assetsReturned,
    bool? badgeReturned,
    String? checkoutNotes,
  }) async {
    try {
      final payload = <String, dynamic>{
        if (guardOverride) 'guardOverride': true,
        if (guardOverride && guardOverrideReason != null && guardOverrideReason.trim().isNotEmpty)
          'guardOverrideReason': guardOverrideReason.trim(),
        if (assetsReturned != null) 'assetsReturned': assetsReturned,
        if (badgeReturned != null) 'badgeReturned': badgeReturned,
        if (checkoutNotes != null && checkoutNotes.trim().isNotEmpty)
          'checkoutNotes': checkoutNotes.trim(),
      };

      final res = await _apiClient.patch(
        '${AppConfig.vmsVisitsEndpoint}/$visitId/checkout',
        data: payload,
      );

      if (res.statusCode == 200 || res.statusCode == 204) {
        fetchVisits(isSilent: true);
        fetchStats();

        final already = res.data is Map && res.data['alreadyCheckedOut'] == true;
        return {
          'success': true,
          'alreadyCheckedOut': already,
          'message': already ? 'Visitor was already checked out' : 'Visitor checked out',
          'visit': res.data?['visit'] != null
              ? VmsVisitModel.fromJson(Map<String, dynamic>.from(res.data!['visit'] as Map))
              : null,
        };
      }
      return {
        'success': false,
        'error': res.data?['error'] ?? res.data?['message'] ?? 'Check-out failed',
      };
    } on DioException catch (e) {
      final data = e.response?.data;
      final isTransport = e.response == null || isTransientNetworkError(e);
      final errCode = data is Map ? data['error']?.toString() : null;
      return {
        'success': false,
        'code': errCode != null && RegExp(r'^[A-Z_]+$').hasMatch(errCode) ? errCode : null,
        'networkError': isTransport,
        'cooldownActive': data is Map ? data['cooldownActive'] == true : false,
        'remainingMinutes': data is Map ? data['remainingMinutes'] : null,
        'error': isTransport
            ? 'No connection to the server. The visitor was NOT checked out — retry when online.'
            : (data is Map ? (data['message'] ?? data['error']) : null) ?? e.message ?? 'Check-out failed',
      };
    } catch (e) {
      return {
        'success': false,
        'error': e.toString(),
      };
    }
  }

  /// Update an existing scheduled or active visit.
  Future<Map<String, dynamic>> updateVisit(String visitId, Map<String, dynamic> payload) async {
    try {
      final res = await _apiClient.patch(
        '${AppConfig.vmsVisitsEndpoint}/$visitId',
        data: payload,
      );

      if (res.statusCode == 200 || res.statusCode == 204) {
        final idx = _visits.indexWhere((v) => v.id == visitId);
        if (idx != -1) {
          final current = _visits[idx];
          DateTime? arrival = current.expectedArrival;
          DateTime? departure = current.expectedDeparture;
          if (payload['expectedArrival'] != null) {
            arrival = DateTime.tryParse(payload['expectedArrival'].toString());
          }
          if (payload['expectedDeparture'] != null) {
            departure = DateTime.tryParse(payload['expectedDeparture'].toString());
          }
          final updated = current.copyWith(
            purpose: payload['purpose']?.toString(),
            expectedArrival: arrival,
            expectedDeparture: departure,
            belongings: payload['belongings']?.toString() ?? payload['declaredAssets']?.toString(),
            lunchPreference: payload['lunchPreference']?.toString(),
            vehicleNumber: payload['vehicleNumber']?.toString(),
          );
          _visits[idx] = updated;
          final myIdx = _myVisits.indexWhere((v) => v.id == visitId);
          if (myIdx != -1) {
            _myVisits[myIdx] = updated;
          }
          notifyListeners();
        }

        fetchVisits(isSilent: true);
        fetchStats();

        return {
          'success': true,
          'message': 'Visit updated successfully',
        };
      }
      return {
        'success': false,
        'error': res.data?['error'] ?? res.data?['message'] ?? 'Failed to update visit',
      };
    } on DioException catch (e) {
      final data = e.response?.data;
      return {
        'success': false,
        'error': (data is Map ? (data['error'] ?? data['message']) : null)?.toString() ??
            e.message ??
            'Failed to update visit',
      };
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Cancel or delete a scheduled visit.
  Future<Map<String, dynamic>> cancelVisit(String visitId, {String? reason}) async {
    try {
      final res = await _apiClient.patch(
        '${AppConfig.vmsVisitsEndpoint}/$visitId/cancel',
        data: {'reason': reason ?? 'Cancelled by host'},
      );

      if (res.statusCode == 200 || res.statusCode == 204) {
        final idx = _visits.indexWhere((v) => v.id == visitId);
        if (idx != -1) {
          _visits[idx] = _visits[idx].copyWith(status: 'cancelled');
          _approvals.removeWhere((v) => v.id == visitId);
          notifyListeners();
        }
        _afterMineMutation(visitId, status: 'cancelled');

        fetchVisits(isSilent: true);
        fetchStats();
        fetchMyApprovals(isSilent: true);

        return {
          'success': true,
          'message': 'Visit cancelled successfully',
        };
      }
      return {
        'success': false,
        'error': res.data?['error'] ?? 'Cancellation failed',
      };
    } on DioException catch (e) {
      try {
        final delRes = await _apiClient.delete('${AppConfig.vmsVisitsEndpoint}/$visitId');
        if (delRes.statusCode == 200 || delRes.statusCode == 204) {
          _visits.removeWhere((v) => v.id == visitId);
          _approvals.removeWhere((v) => v.id == visitId);
          _myVisits.removeWhere((v) => v.id == visitId);
          _afterMineMutation(visitId);
          fetchVisits(isSilent: true);
          fetchStats();
          return {'success': true, 'message': 'Visit removed'};
        }
      } catch (_) {}

      final data = e.response?.data;
      return {
        'success': false,
        'error': (data is Map ? (data['error'] ?? data['message']) : null)?.toString() ??
            e.message ??
            'Failed to cancel visit',
      };
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Create a standalone visitor profile in the directory.
  Future<Map<String, dynamic>> createVisitor({
    required String name,
    required String phone,
    String? email,
    String? organization,
    String? category,
    String? notes,
    String? photoBase64,
  }) async {
    final hostId = _rbac.user?.linkedEmployeeCode ?? _rbac.user?.id;
    final hostName = _rbac.user?.linkedEmployeeName ?? _rbac.user?.name;
    return registerVisitorProfile(
      visitorName: name,
      visitorMobile: phone,
      visitorEmail: email,
      organization: organization,
      visitorCategory: category,
      purpose: notes,
      hostEmployeeId: hostId,
      hostEmployeeName: hostName,
      photoBase64: photoBase64,
    );
  }

  /// Update an existing visitor profile.
  /// Full visitor document (GET /visitors/:id). List and lookup maps omit
  /// fields like idType/idNumber/belongings that PUT would otherwise reset.
  Future<Map<String, dynamic>?> fetchVisitorProfile(String visitorId) async {
    try {
      final r = await _apiClient.get('${AppConfig.vmsVisitorsEndpoint}/$visitorId');
      final v = r.data is Map ? r.data['visitor'] : null;
      return v is Map ? Map<String, dynamic>.from(v) : null;
    } catch (e) {
      debugPrint('[VMS] fetchVisitorProfile error: $e');
      return null;
    }
  }

  /// PUT /visitors/:id. Callers must send the full profile (see
  /// [visitorProfilePayload]) because the server resets omitted fields.
  Future<Map<String, dynamic>> updateVisitor(String visitorId, Map<String, dynamic> data) async {
    try {
      final res = await _apiClient.put(
        '${AppConfig.vmsVisitorsEndpoint}/$visitorId',
        data: data,
      );
      // Cache the server's copy, not the request (which may hold a large photo
      // data URL or fields the server didn't save).
      final server = res.data is Map && res.data['visitor'] is Map
          ? Map<String, dynamic>.from(res.data['visitor'] as Map)
          : null;
      final idx = _registeredVisitors.indexWhere((v) => (v['_id'] ?? v['id'])?.toString() == visitorId);
      if (idx != -1 && server != null) {
        server.remove('embedding_arcface');
        _registeredVisitors[idx] = {..._registeredVisitors[idx], ...server};
        notifyListeners();
      }
      return {'success': true, 'message': 'Visitor profile updated successfully', 'visitor': server};
    } on DioException catch (e) {
      final d = e.response?.data;
      return {
        'success': false,
        'error': (d is Map ? (d['error'] ?? d['message']) : null)?.toString() ??
            (e.response == null ? 'No connection to server. Nothing was saved.' : 'Failed to update visitor'),
        if (d is Map) 'code': d['code'],
        if (d is Map) 'duplicateType': d['duplicateType'],
      };
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Delete or remove a visitor profile from the directory.
  Future<Map<String, dynamic>> deleteVisitor(String visitorId) async {
    try {
      final res = await _apiClient.delete('${AppConfig.vmsVisitorsEndpoint}/$visitorId');

      if (res.statusCode == 200 || res.statusCode == 204) {
        _registeredVisitors.removeWhere((v) => (v['_id'] ?? v['id'])?.toString() == visitorId);
        notifyListeners();
        fetchVisitors();

        return {
          'success': true,
          'message': 'Visitor removed from directory',
        };
      }
      return {
        'success': false,
        'error': res.data?['error'] ?? 'Failed to delete visitor',
      };
    } on DioException catch (e) {
      final d = e.response?.data;
      // Already deleted elsewhere: reflect that locally.
      if (e.response?.statusCode == 404) {
        _registeredVisitors.removeWhere((v) => (v['_id'] ?? v['id'])?.toString() == visitorId);
        notifyListeners();
      }
      return {
        'success': false,
        'error': (d is Map ? (d['error'] ?? d['message']) : null)?.toString() ??
            (e.response == null ? 'No connection to server. Nothing was deleted.' : 'Failed to delete visitor'),
        // VISITOR_WATCHLISTED | VISITOR_HAS_OPEN_VISITS
        if (d is Map) 'code': d['code'],
      };
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Real-time server-side pass code scan & lookup.
  /// Validates QR pass codes, barcodes, visitor mobile numbers, and pass identifiers
  /// directly against the enterprise database.
  /// Backend: GET /api/modules/vms/visitors/scan-pass/:code
  Future<Map<String, dynamic>> scanPassCode(String rawCode) async {
    final cleanCode = rawCode.trim();
    if (cleanCode.isEmpty) {
      return {'matched': false, 'error': 'Pass code cannot be empty.'};
    }

    try {
      final res = await _apiClient.get(
        '${AppConfig.vmsScanPassEndpoint}/${Uri.encodeComponent(cleanCode)}',
      );

      final data = res.data;
      if (data is Map && (data['matched'] == true || data['visitor'] != null || data['visit'] != null)) {
        return {
          'matched': true,
          'visitor': data['visitor'] is Map ? Map<String, dynamic>.from(data['visitor']) : null,
          'visit': data['visit'] is Map ? Map<String, dynamic>.from(data['visit']) : null,
          'passCode': data['passCode']?.toString() ?? cleanCode,
        };
      }

      return {
        'matched': false,
        'error': data is Map ? (data['error'] ?? 'No visitor or pass matched this code.') : 'Pass not found.',
      };
    } on DioException catch (e) {
      final d = e.response?.data;
      final msg = d is Map ? (d['error'] ?? d['message']) : null;
      // A 404 is an AUTHORITATIVE "no pass/visitor matched". Anything without a
      // response (DNS failure, no route, timeout) is a TRANSPORT failure and must
      // never be reported as "not found" — callers need to tell them apart.
      final status = e.response?.statusCode ?? 0;
      // 5xx and 401 are NOT "no such pass": the server failed or the session
      // lapsed. Treat them like transport errors so the kiosk says "could not
      // verify" instead of telling a booked visitor they have no visit.
      final isTransport = e.response == null || isTransientNetworkError(e) || status >= 500 || status == 401;
      return {
        'matched': false,
        if (isTransport) 'networkError': true,
        'error': msg?.toString() ?? e.message ?? 'Pass lookup failed (${e.response?.statusCode ?? 'offline'}).',
      };
    } catch (e) {
      return {
        'matched': false,
        if (isTransientNetworkError(e)) 'networkError': true,
        'error': 'Pass verification failed: $e',
      };
    }
  }

  /// True when the error is a transport-level failure (DNS, no route, timeout,
  /// socket) rather than a real server answer. These are worth retrying and must
  /// never be interpreted as a negative result.
  static bool isTransientNetworkError(Object e) {
    if (e is DioException) {
      switch (e.type) {
        case DioExceptionType.connectionError:
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
          return true;
        default:
          break;
      }
    }
    final s = e.toString().toLowerCase();
    return s.contains('failed host lookup') ||
        s.contains('no address associated') ||
        s.contains('socketexception') ||
        s.contains('connection refused') ||
        s.contains('connection reset') ||
        s.contains('network is unreachable') ||
        s.contains('timed out') ||
        s.contains('timeout');
  }

  /// Register gate arrival for a visitor at the kiosk.
  Future<Map<String, dynamic>> registerGateArrival({
    String? visitorId,
    String? visitorName,
    String? visitorMobile,
    String? visitorEmail,
    String? organization,
    String? visitorCategory,
    String? hostEmployeeId,
    String? hostEmployeeName,
    String? hostDepartment,
    String? purpose,
    String? vehicleNumber,
    String? belongings,
    List<Map<String, String>>? belongingsItems,
    String? signatureData,
    bool ndaAccepted = false,
    String? ndaVersion,
    String? lunchPreference,
    double durationHours = 2.0,
    String? photoBase64,
    String? photoUrl,
    String photoMime = 'image/jpeg',
    bool isWalkin = true,
  }) async {
    try {
      final payload = {
        if (visitorId != null && visitorId.isNotEmpty) 'visitorId': visitorId,
        if (visitorName != null && visitorName.isNotEmpty) 'visitorName': visitorName,
        if (visitorMobile != null && visitorMobile.isNotEmpty) 'visitorMobile': visitorMobile,
        if (visitorEmail != null && visitorEmail.isNotEmpty) 'visitorEmail': visitorEmail,
        if (organization != null && organization.isNotEmpty) 'organization': organization,
        if (visitorCategory != null && visitorCategory.isNotEmpty) 'visitorCategory': visitorCategory,
        if (hostEmployeeId != null && hostEmployeeId.isNotEmpty) 'hostEmployeeId': hostEmployeeId,
        if (hostEmployeeName != null && hostEmployeeName.isNotEmpty) 'hostEmployeeName': hostEmployeeName,
        if (hostDepartment != null && hostDepartment.isNotEmpty) 'hostDepartment': hostDepartment,
        if (purpose != null && purpose.isNotEmpty) 'purpose': purpose,
        if (vehicleNumber != null && vehicleNumber.isNotEmpty) 'vehicleNumber': vehicleNumber,
        if (belongings != null && belongings.isNotEmpty) 'belongings': belongings,
        if (belongingsItems != null && belongingsItems.isNotEmpty) 'belongingsItems': belongingsItems,
        // NDA acceptance is explicit-only; signature is sent only alongside acceptance.
        if (ndaAccepted) 'ndaAccepted': true,
        if (ndaAccepted && ndaVersion != null && ndaVersion.isNotEmpty) 'ndaVersion': ndaVersion,
        if (ndaAccepted && signatureData != null && signatureData.isNotEmpty) 'signatureData': signatureData,
        if (ndaAccepted && signatureData != null && signatureData.isNotEmpty) 'signatureUrl': signatureData,
        if (lunchPreference != null && lunchPreference.isNotEmpty) 'lunchPreference': lunchPreference,
        'durationHours': durationHours,
        // The visit stores `photoUrl` verbatim for <img> display, so send a proper
        // data URL (raw base64 renders blank). Gate-arrival never forms an
        // embedding, so one copy is enough (extra copies risk the 2 MB body limit).
        if (photoUrl != null && photoUrl.isNotEmpty)
          'photoUrl': _asImageDataUrl(photoUrl, photoMime)
        else if (photoBase64 != null && photoBase64.isNotEmpty)
          'photoUrl': _asImageDataUrl(photoBase64, photoMime),
        'isWalkin': isWalkin,
      };

      final res = await _apiClient.post(
        AppConfig.vmsGateArrivalEndpoint,
        data: payload,
      );

      final data = res.data;
      if (res.statusCode == 200 || res.statusCode == 201) {
        fetchVisits(isSilent: true);
        fetchStats();
        return {
          'success': true,
          'data': data is Map ? Map<String, dynamic>.from(data) : null,
          'message': data is Map ? (data['message'] ?? 'Gate arrival recorded') : 'Arrival recorded',
        };
      }

      return {
        'success': false,
        'error': data is Map ? (data['error'] ?? data['message']) : 'Failed to register arrival',
      };
    } on DioException catch (e) {
      final d = e.response?.data;
      return {
        'success': false,
        'code': d is Map ? d['error']?.toString() : null,
        // Prefer the human message: `error` is often a code (VISITOR_NOT_REGISTERED).
        'error': (d is Map ? (d['message'] ?? d['error']) : null)?.toString() ??
            (e.response == null ? 'No connection to the server. Arrival was NOT registered.' : null) ??
            e.message ??
            'Failed to register gate arrival',
      };
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  /// AI Facial Recognition — sends camera frame to Python FR service via Node proxy.
  /// Backend: POST /api/face-recognition/identify
  /// Body: { frame_base64: string, probe_embedding?: List<double> }
  /// Response: { matched, person_name, confidence, employee, visitor, match_type, face_count, face_bbox }
  Future<Map<String, dynamic>> identifyFace({
    required String frameBase64,
    List<double>? probeEmbedding,
  }) async {
    try {
      final payload = <String, dynamic>{
        'frame_base64': frameBase64,
        if (probeEmbedding != null) 'probe_embedding': probeEmbedding,
      };

      final res = await _apiClient.post(
        AppConfig.frIdentifyEndpoint,
        data: payload,
      );

      final data = res.data;
      if (res.statusCode == 200 && data is Map) {
        return Map<String, dynamic>.from(data);
      }
      return {'matched': false, 'error': data is Map ? (data['error'] ?? 'Face not recognized') : 'Not matched'};
    } on DioException catch (e) {
      final d = e.response?.data;
      final statusCode = e.response?.statusCode;

      // EDGE RECOGNITION FALLBACK: If server is unreachable or offline,
      // fallback to offline local edge matching against cached mobile embeddings!
      if (probeEmbedding != null && probeEmbedding.length == 512) {
        debugPrint('[VmsProvider] Server unreachable ($statusCode / ${e.type}), falling back to Edge Offline Face Matching...');
        final offlineMatch = OfflineEmployeeService().matchFaceOffline(probeEmbedding);
        if (offlineMatch['matched'] == true) {
          return offlineMatch;
        }
      }

      if (statusCode == 503) {
        return {'matched': false, 'fr_offline': true, 'error': 'FR service not running. Start the Python FR service.'};
      }
      if (statusCode == 504) {
        return {'matched': false, 'fr_offline': true, 'error': 'FR service timeout'};
      }
      // CRITICAL: a transport failure is NOT "face not recognized". Without this
      // flag the kiosk treated a DNS blip as an unknown visitor and pushed a
      // registered person into walk-in registration.
      return {
        'matched': false,
        if (e.response == null || isTransientNetworkError(e)) 'networkError': true,
        'error': (d is Map ? (d['error'] ?? d['message']) : null)?.toString() ??
            e.message ??
            'Facial recognition failed',
      };
    } catch (e) {
      if (probeEmbedding != null && probeEmbedding.length == 512) {
        final offlineMatch = OfflineEmployeeService().matchFaceOffline(probeEmbedding);
        if (offlineMatch['matched'] == true) {
          return offlineMatch;
        }
      }
      return {
        'matched': false,
        if (isTransientNetworkError(e)) 'networkError': true,
        'error': e.toString(),
      };
    }
  }

  /// Explicit Edge-side offline face recognition matching against cached mobile embeddings
  Map<String, dynamic> identifyFaceOffline({
    required List<double> probeEmbedding,
    double threshold = 0.58,
  }) {
    return OfflineEmployeeService().matchFaceOffline(probeEmbedding, threshold: threshold);
  }

  /// Check FR inference service health.
  /// Backend: GET /api/face-recognition/health
  /// Response: { status: 'ok' | 'degraded', fr_service: { status, roster_size, ... } }
  Future<Map<String, dynamic>> checkFrHealth() async {
    try {
      final res = await _apiClient.get(AppConfig.frHealthEndpoint);
      final data = res.data;
      if (res.statusCode == 200 && data is Map) {
        return Map<String, dynamic>.from(data);
      }
      return {'status': 'degraded', 'error': 'Unexpected response'};
    } on DioException catch (e) {
      return {'status': 'degraded', 'error': e.message ?? 'Health check failed'};
    } catch (e) {
      return {'status': 'degraded', 'error': e.toString()};
    }
  }
}


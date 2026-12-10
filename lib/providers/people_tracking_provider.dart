import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../core/config/app_config.dart';
import '../core/network/api_client.dart';
import '../models/people_tracking_models.dart';
import 'auth_provider.dart';

/// State for the People Tracking & CCTV module.
///
/// All list calls use `lite=1` so the server strips base64 frames; frames are
/// pulled on demand per camera / per event. Day boundaries are computed in IST
/// (Asia/Kolkata) and sent as absolute ISO instants, so "today" means the IST
/// calendar day regardless of server or device timezone.
class PeopleTrackingProvider extends ChangeNotifier {
  final ApiClient _api = ApiClient();

  PeopleTrackingProvider() {
    AuthProvider.registerSessionPurgeCallback(clearAll);
  }

  static const Duration _ist = Duration(hours: 5, minutes: 30);

  // ── Navigation ──────────────────────────────────────────────────────────────
  String _activeSection = 'overview'; // overview | cameras | presence | events | zones
  String get activeSection => _activeSection;
  void setActiveSection(String s) {
    if (_activeSection == s) return;
    _activeSection = s;
    notifyListeners();
  }

  // ── Cameras ─────────────────────────────────────────────────────────────────
  List<PtCamera> _cameras = [];
  PtCameraStats _cameraStats = const PtCameraStats();
  bool _camerasLoading = false;
  String? _camerasError;
  DateTime? _camerasSyncedAt;

  String _cameraFilter = 'all'; // all | live | offline
  String get cameraFilter => _cameraFilter;
  void setCameraFilter(String f) {
    _cameraFilter = f;
    notifyListeners();
  }

  /// Today's IST calendar day (for date pickers / labels).
  DateTime get todayIst => _todayIst();

  List<PtCamera> get cameras => _cameras;
  PtCameraStats get cameraStats => _cameraStats;
  bool get camerasLoading => _camerasLoading;
  String? get camerasError => _camerasError;
  DateTime? get camerasSyncedAt => _camerasSyncedAt;

  // ── Movement / presence report ──────────────────────────────────────────────
  DateTime _reportDate = _todayIst();
  List<PtSubject> _subjects = [];
  List<PtPresenceRow> _presence = [];
  PtPresenceSummary _summary = const PtPresenceSummary();
  bool _reportLoading = false;
  String? _reportError;
  int _reportEventCount = 0;

  /// The selected IST calendar day (date-only, no time component).
  DateTime get reportDate => _reportDate;
  bool get isReportToday => _sameDay(_reportDate, _todayIst());
  List<PtPresenceRow> get presence => _presence;
  PtPresenceSummary get summary => _summary;
  bool get reportLoading => _reportLoading;
  String? get reportError => _reportError;
  int get reportEventCount => _reportEventCount;

  // ── Event log ───────────────────────────────────────────────────────────────
  List<PtEvent> _events = [];
  bool _eventsLoading = false;
  String? _eventsError;
  List<PtEvent> get events => _events;
  String get eventSearch => _eventSearch;
  String? get eventCameraId => _eventCameraId;
  bool get eventsLoading => _eventsLoading;
  String? get eventsError => _eventsError;

  // ── Zones ───────────────────────────────────────────────────────────────────
  List<PtZone> _zones = [];
  bool _zonesLoading = false;
  String? _zonesError;
  List<PtZone> get zones => _zones;
  bool get zonesLoading => _zonesLoading;
  String? get zonesError => _zonesError;

  // ── Helpers ─────────────────────────────────────────────────────────────────

  /// Current IST calendar day as a date-only value.
  static DateTime _todayIst() {
    final n = DateTime.now().toUtc().add(_ist);
    return DateTime(n.year, n.month, n.day);
  }

  static bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  /// IST day [d] → absolute UTC instants for the API's startDate/endDate.
  static Map<String, String> _istDayRange(DateTime d) {
    final startUtc = DateTime.utc(d.year, d.month, d.day).subtract(_ist);
    final endUtc = startUtc.add(const Duration(days: 1)).subtract(const Duration(milliseconds: 1));
    return {'startDate': startUtc.toIso8601String(), 'endDate': endUtc.toIso8601String()};
  }

  /// Hour of day (0-23) in IST for an instant.
  static int istHour(DateTime t) => t.toUtc().add(_ist).hour;

  String _err(Object e, String fallback) {
    if (e is DioException) {
      final data = e.response?.data;
      if (data is Map && (data['error'] ?? data['message']) != null) {
        return (data['error'] ?? data['message']).toString();
      }
      switch (e.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
          return 'Connection timed out. Check your network.';
        case DioExceptionType.connectionError:
          return 'No internet connection.';
        default:
          break;
      }
      final code = e.response?.statusCode;
      if (code == 403) return 'You do not have permission for this action.';
      if (code == 404) return 'Requested data not found.';
      if (code != null && code >= 500) return 'Server error. Please try again.';
    }
    return fallback;
  }

  // ── Cameras API ─────────────────────────────────────────────────────────────

  // Whether the dedicated per-item /frame endpoints are available on the server.
  // Starts optimistic; flipped to false the first time one 404s, after which we
  // read frames inline from the list instead (works on older deployments).
  bool _frameEndpointOk = true;

  // cameraId → latest inline base64 frame (fallback source).
  final Map<String, String> _cameraFrameCache = {};
  // cameraId → liveness captured from the full list (fallback source).
  final Map<String, PtCameraFrame> _cameraLivenessCache = {};

  Future<void> fetchCameras({bool silent = false}) async {
    if (!silent) {
      _camerasLoading = true;
      _camerasError = null;
      notifyListeners();
    }
    try {
      // When the /frame endpoint isn't available, pull full frames inline so the
      // wall still shows live stills (heavier, but the only way on old servers).
      final lite = _frameEndpointOk;
      final results = await Future.wait([
        _api.get(AppConfig.ptCamerasEndpoint, queryParameters: lite ? {'lite': '1'} : null),
        _api.get(AppConfig.ptCameraStatsEndpoint),
      ]);
      final camData = results[0].data;
      if (camData is Map && camData['cameras'] is List) {
        _cameras = (camData['cameras'] as List)
            .whereType<Map>()
            .map((e) => PtCamera.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        // Cache any inline frames/liveness for the fallback renderer.
        for (final c in _cameras) {
          if (c.inlineFrame != null) _cameraFrameCache[c.id] = c.inlineFrame!;
          _cameraLivenessCache[c.id] = PtCameraFrame(
            frame: c.inlineFrame,
            lastFrameAt: c.lastFrameAt,
            isOnline: c.isOnline,
            isFrameLoss: c.isFrameLoss,
            frameLossDurationSec: c.frameLossDurationSec,
            offlineReason: c.offlineReason,
            networkLatencyMs: c.networkLatencyMs,
            authFailure: c.authFailure,
          );
        }
      }
      final statsData = results[1].data;
      if (statsData is Map) {
        _cameraStats = PtCameraStats.fromJson(Map<String, dynamic>.from(statsData));
      }
      _camerasError = null;
      _camerasSyncedAt = DateTime.now();
    } catch (e) {
      _camerasError = _err(e, 'Could not load cameras.');
    } finally {
      _camerasLoading = false;
      notifyListeners();
    }
  }

  /// Latest frame + liveness for one camera.
  ///
  /// Prefers the dedicated `/cameras/:id/frame` endpoint. If that endpoint is
  /// missing (older server → 404) it transparently falls back to the frame the
  /// camera list already carries, refreshing the list when the cache is cold.
  Future<PtCameraFrame?> fetchCameraFrame(String cameraId) async {
    if (_frameEndpointOk) {
      try {
        final res = await _api.get(AppConfig.ptCameraFrameEndpoint.replaceAll('{id}', cameraId));
        if (res.data is Map) {
          final f = PtCameraFrame.fromJson(Map<String, dynamic>.from(res.data));
          if (f.frame != null) _cameraFrameCache[cameraId] = f.frame!;
          return f;
        }
      } on DioException catch (e) {
        if (e.response?.statusCode == 404) {
          _frameEndpointOk = false; // switch to inline-frame mode for the session
          await fetchCameras(silent: true);
        } else if (kDebugMode) {
          debugPrint('[PT] frame fetch failed for $cameraId: $e');
        }
      } catch (e) {
        if (kDebugMode) debugPrint('[PT] frame fetch failed for $cameraId: $e');
      }
    }
    // Fallback: serve from the list-sourced caches.
    final cached = _cameraLivenessCache[cameraId];
    final frame = _cameraFrameCache[cameraId];
    if (cached == null && frame == null) return null;
    return PtCameraFrame(
      frame: frame,
      lastFrameAt: cached?.lastFrameAt,
      isOnline: cached?.isOnline ?? true,
      isFrameLoss: cached?.isFrameLoss ?? false,
      frameLossDurationSec: cached?.frameLossDurationSec ?? 0,
      offlineReason: cached?.offlineReason,
      networkLatencyMs: cached?.networkLatencyMs,
      authFailure: cached?.authFailure ?? false,
    );
  }

  Future<PtCameraDowntime?> fetchDowntime(String cameraId) async {
    try {
      final res = await _api.get(AppConfig.ptCameraDowntimeEndpoint.replaceAll('{id}', cameraId));
      if (res.data is Map) return PtCameraDowntime.fromJson(Map<String, dynamic>.from(res.data));
    } catch (e) {
      if (kDebugMode) debugPrint('[PT] downtime fetch failed for $cameraId: $e');
    }
    return null;
  }

  /// Create ([id] null) or update a camera. Returns `{success, error?}`.
  Future<Map<String, dynamic>> saveCamera(Map<String, dynamic> body, {String? id}) async {
    try {
      if (id == null) {
        await _api.post(AppConfig.ptCamerasEndpoint, data: body);
      } else {
        await _api.put(AppConfig.ptCameraByIdEndpoint.replaceAll('{id}', id), data: body);
      }
      await fetchCameras(silent: true);
      return {'success': true};
    } catch (e) {
      return {'success': false, 'error': _err(e, 'Could not save camera.')};
    }
  }

  Future<Map<String, dynamic>> deleteCamera(String id) async {
    try {
      await _api.delete(AppConfig.ptCameraByIdEndpoint.replaceAll('{id}', id));
      _cameras = _cameras.where((c) => c.id != id).toList();
      notifyListeners();
      await fetchCameras(silent: true);
      return {'success': true};
    } catch (e) {
      return {'success': false, 'error': _err(e, 'Could not delete camera.')};
    }
  }

  // ── Movement report & presence ──────────────────────────────────────────────

  Future<void> setReportDate(DateTime d) async {
    final day = DateTime(d.year, d.month, d.day);
    if (_sameDay(day, _reportDate)) return;
    _reportDate = day;
    _presence = [];
    _subjects = [];
    _summary = const PtPresenceSummary();
    _events = [];
    notifyListeners();
    await Future.wait([fetchReport(), fetchEvents()]);
  }

  Future<void> fetchReport({bool silent = false}) async {
    if (!silent) {
      _reportLoading = true;
      _reportError = null;
      notifyListeners();
    }
    final requestedDay = _reportDate;
    try {
      final res = await _api.get(AppConfig.ptMovementReportEndpoint, queryParameters: {
        'lite': '1',
        // Server clamps to 500; request the same so counts don't appear truncated.
        'limit': '500',
        ..._istDayRange(requestedDay),
      });
      if (!_sameDay(requestedDay, _reportDate)) return; // a newer date was picked
      final data = res.data;
      if (data is Map) {
        _reportEventCount = (data['totalEvents'] as num?)?.toInt() ?? 0;
        if (data['report'] is List) {
          _subjects = (data['report'] as List)
              .whereType<Map>()
              .map((e) => PtSubject.fromJson(Map<String, dynamic>.from(e)))
              .toList();
        }
      }
      _recomputePresence();
      _reportError = null;
    } catch (e) {
      _reportError = _err(e, 'Could not load the in/out report.');
    } finally {
      _reportLoading = false;
      notifyListeners();
    }
  }

  void _recomputePresence() {
    final today = isReportToday;
    final now = DateTime.now();
    final rows = <PtPresenceRow>[];
    final hourlyIn = List<int>.filled(24, 0);
    final hourlyOut = List<int>.filled(24, 0);
    for (final s in _subjects) {
      final row = PtPresenceRow.compute(s, isToday: today, now: now);
      if (row == null) continue;
      rows.add(row);
      for (final e in s.sightings) {
        final h = istHour(e.timestamp);
        if (e.direction == 'OUT') {
          hourlyOut[h]++;
        } else {
          hourlyIn[h]++;
        }
      }
    }
    rows.sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
    _presence = rows;

    final known = rows.where((r) => !r.subject.isUnknown).toList();
    final withTime = known.where((r) => r.timeOnSite > Duration.zero).toList();
    final avgMs = withTime.isEmpty
        ? 0
        : withTime.map((r) => r.timeOnSite.inMilliseconds).reduce((a, b) => a + b) ~/ withTime.length;

    _summary = PtPresenceSummary(
      totalPeople: rows.length,
      inside: rows.where((r) => r.isInside).length,
      exited: rows.where((r) => !r.isInside).length,
      employees: rows.where((r) => !r.subject.isVisitor).length,
      visitors: rows.where((r) => r.subject.isVisitor).length,
      escalations: rows.where((r) => r.flag == PtPresenceFlag.escalation).length,
      anomalies: rows.where((r) => r.flag == PtPresenceFlag.exitOnly || r.flag == PtPresenceFlag.noExitRecorded).length,
      totalIn: rows.fold(0, (a, r) => a + r.inCount),
      totalOut: rows.fold(0, (a, r) => a + r.outCount),
      avgTimeOnSite: Duration(milliseconds: avgMs),
      hourlyIn: hourlyIn,
      hourlyOut: hourlyOut,
    );
  }

  /// CSV of the current presence report (IST times).
  String buildPresenceCsv(String Function(DateTime?) fmtTime, String Function(Duration) fmtDuration) {
    String esc(String v) => '"${v.replaceAll('"', '""')}"';
    final b = StringBuffer()
      ..writeln([
        'Type', 'ID', 'Name', 'Department', 'Status', 'First In', 'First Camera',
        'Last Out', 'Last Camera', 'Time On Site', 'IN Scans', 'OUT Scans', 'Passes', 'Flag',
      ].map(esc).join(','));
    for (final r in _presence) {
      b.writeln([
        r.subject.isVisitor ? 'Visitor' : 'Employee',
        r.subject.employeeId,
        r.subject.name,
        r.subject.department,
        r.isInside ? 'Inside' : 'Exited',
        fmtTime(r.firstIn ?? r.firstSeen),
        r.firstCamera,
        fmtTime(r.lastOut),
        r.lastCamera,
        fmtDuration(r.timeOnSite),
        '${r.inCount}',
        '${r.outCount}',
        '${r.passes}',
        r.flag.name,
      ].map(esc).join(','));
    }
    return b.toString();
  }

  // ── Event log ───────────────────────────────────────────────────────────────

  String _eventSearch = '';
  String? _eventCameraId;

  /// Loads the detections log for the selected day. [search] / [cameraId]
  /// update the remembered filters (pass '' to clear); omitted values keep
  /// the current filters so polling and date changes stay consistent.
  Future<void> fetchEvents({bool silent = false, String? search, String? cameraId}) async {
    if (search != null) _eventSearch = search.trim();
    if (cameraId != null) _eventCameraId = cameraId.isEmpty ? null : cameraId;
    search = _eventSearch;
    cameraId = _eventCameraId;
    if (!silent) {
      _eventsLoading = true;
      _eventsError = null;
      notifyListeners();
    }
    final requestedDay = _reportDate;
    try {
      // On servers without the /events/:id/frame endpoint, pull frames inline so
      // detection snapshots still render.
      final lite = _frameEndpointOk;
      final res = await _api.get(AppConfig.ptEventsEndpoint, queryParameters: {
        if (lite) 'lite': '1',
        'limit': '300',
        ..._istDayRange(requestedDay),
        if (search.isNotEmpty) 'search': search,
        if (cameraId != null && cameraId.isNotEmpty) 'cameraId': cameraId,
      });
      if (!_sameDay(requestedDay, _reportDate)) return;
      final data = res.data;
      if (data is Map && data['events'] is List) {
        _events = (data['events'] as List).whereType<Map>().map((e) {
          final m = Map<String, dynamic>.from(e);
          final ev = PtEvent.fromJson(m);
          _cacheInlineEventFrame(ev.id, m);
          return ev;
        }).toList();
      }
      _eventsError = null;
    } catch (e) {
      _eventsError = _err(e, 'Could not load detections.');
    } finally {
      _eventsLoading = false;
      notifyListeners();
    }
  }

  /// Recent detections for one camera (today, IST), newest first.
  ///
  /// Events reference their camera inconsistently: `cameraId` may be the Mongo
  /// `_id`, the camera name, or the IP depending on which ingest path wrote them
  /// (edge attendance vs the FR event API). Relying on the server's exact
  /// `cameraId` filter misses most of them, so we pull the day's events and
  /// match locally against the camera's id / name / IP.
  Future<List<PtEvent>> fetchCameraEvents(PtCamera camera, {int limit = 400}) async {
    try {
      final res = await _api.get(AppConfig.ptEventsEndpoint, queryParameters: {
        if (_frameEndpointOk) 'lite': '1',
        'limit': '$limit',
        ..._istDayRange(_todayIst()),
      });
      if (res.data is Map && res.data['events'] is List) {
        final all = (res.data['events'] as List).whereType<Map>().map((e) {
          final m = Map<String, dynamic>.from(e);
          final ev = PtEvent.fromJson(m);
          _cacheInlineEventFrame(ev.id, m);
          return ev;
        }).toList();
        return all.where((e) => eventMatchesCamera(e, camera)).toList();
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[PT] camera events failed: $e');
    }
    return const [];
  }

  /// True when a detection belongs to [camera], tolerant of id/name/IP mismatch.
  static bool eventMatchesCamera(PtEvent e, PtCamera camera) {
    final evId = e.cameraId.trim().toLowerCase();
    final evName = e.cameraName.trim().toLowerCase();
    final candidates = <String>{
      camera.id.trim().toLowerCase(),
      camera.name.trim().toLowerCase(),
      if (camera.ipAddress.isNotEmpty) camera.ipAddress.trim().toLowerCase(),
    }..removeWhere((s) => s.isEmpty);
    if (candidates.contains(evId) || candidates.contains(evName)) return true;
    // Last resort: the event's camera name matches the camera name.
    return evName.isNotEmpty && evName == camera.name.trim().toLowerCase();
  }

  final Map<String, String?> _eventFrameCache = {};

  /// Caches an inline frame from a non-lite event payload, if present.
  void _cacheInlineEventFrame(String eventId, Map<String, dynamic> raw) {
    if (eventId.isEmpty) return;
    final f = raw['frame'] ?? raw['snapshot'] ?? raw['faceImage'] ?? raw['face_image'];
    final s = f?.toString();
    if (s != null && s.isNotEmpty) _eventFrameCache[eventId] = s;
  }

  /// Snapshot for one detection (cached for the session).
  ///
  /// Tries `/events/:id/frame`; on 404 (older server) it flips to inline mode,
  /// reloads the day's events without `lite` so frames arrive inline, and
  /// serves from the cache thereafter.
  Future<String?> fetchEventFrame(String eventId) async {
    if (eventId.isEmpty) return null;
    if (_eventFrameCache[eventId] != null) return _eventFrameCache[eventId];

    if (_frameEndpointOk) {
      try {
        final res = await _api.get(AppConfig.ptEventFrameEndpoint.replaceAll('{id}', eventId));
        final f = res.data is Map ? res.data['frame']?.toString() : null;
        if (_eventFrameCache.length > 80) _eventFrameCache.remove(_eventFrameCache.keys.first);
        final val = (f == null || f.isEmpty) ? null : f;
        if (val != null) _eventFrameCache[eventId] = val;
        return val;
      } on DioException catch (e) {
        if (e.response?.statusCode == 404) {
          _frameEndpointOk = false;
          await fetchEvents(silent: true); // reload with inline frames
          return _eventFrameCache[eventId];
        }
        return null;
      } catch (_) {
        return null;
      }
    }
    // Inline mode: the frame should already be cached from the list load.
    return _eventFrameCache[eventId];
  }

  // ── Zones ───────────────────────────────────────────────────────────────────

  Future<void> fetchZones({bool silent = false}) async {
    if (!silent) {
      _zonesLoading = true;
      _zonesError = null;
      notifyListeners();
    }
    try {
      final res = await _api.get(AppConfig.ptZonesEndpoint, queryParameters: {'hours': '24'});
      final data = res.data;
      if (data is Map && data['zones'] is List) {
        _zones = (data['zones'] as List)
            .whereType<Map>()
            .map((e) => PtZone.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
      _zonesError = null;
    } catch (e) {
      _zonesError = _err(e, 'Could not load zones.');
    } finally {
      _zonesLoading = false;
      notifyListeners();
    }
  }

  // ── Aggregate refresh ───────────────────────────────────────────────────────

  Future<void> refreshAll({bool silent = false}) async {
    await Future.wait([
      fetchCameras(silent: silent),
      fetchReport(silent: silent),
      fetchEvents(silent: silent),
    ]);
  }

  void clearAll() {
    _activeSection = 'overview';
    _cameraFilter = 'all';
    _cameras = [];
    _cameraStats = const PtCameraStats();
    _camerasError = null;
    _camerasSyncedAt = null;
    _reportDate = _todayIst();
    _subjects = [];
    _presence = [];
    _summary = const PtPresenceSummary();
    _reportError = null;
    _reportEventCount = 0;
    _events = [];
    _eventsError = null;
    _eventSearch = '';
    _eventCameraId = null;
    _zones = [];
    _zonesError = null;
    _eventFrameCache.clear();
    _cameraFrameCache.clear();
    _cameraLivenessCache.clear();
    notifyListeners();
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/services/notification_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../models/vms_visit_model.dart';
import '../../../../providers/auth_provider.dart';
import '../../../../providers/vms_provider.dart';
import '../widgets/new_visit_sheet.dart';
import 'host_visit_widgets.dart';
import 'vms_entry.dart';

enum HostTab { needsYou, today, onSite, upcoming, history }

/// The employee (visit host) home for Visitor Management.
///
/// Answers, at a glance: who is waiting for me at the gate right now, who is
/// coming today, who is on the premises, and who is booked later — with
/// one-tap approve / decline. Updates live from the server (WebSocket / push)
/// and opens straight onto a visit when launched from a notification.
class HostVisitsScreen extends StatefulWidget {
  /// Visit to open/highlight (from a notification tap).
  final String? focusVisitId;
  const HostVisitsScreen({super.key, this.focusVisitId});

  @override
  State<HostVisitsScreen> createState() => _HostVisitsScreenState();
}

class _HostVisitsScreenState extends State<HostVisitsScreen> with WidgetsBindingObserver {
  HostTab _tab = HostTab.needsYou;
  String? _focusId;
  String _query = '';
  bool _searching = false;
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _poll;
  Timer? _debounce;
  bool _firstLoad = true;
  late final NotificationService _notif;
  StreamSubscription<NotificationTap>? _tapSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _focusId = widget.focusVisitId;
    _notif = context.read<NotificationService>();
    _notif.vmsRevision.addListener(_onServerChange);
    // A notification tapped while this screen is already open focuses that visit.
    _tapSub = NotificationService.taps.listen((t) {
      if (t.moduleId.contains('vms') && t.visitId != null && mounted) _focus(t.visitId!);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh(initial: true));
    // Safety net when the socket is down; live updates normally arrive instantly.
    _poll = Timer.periodic(const Duration(seconds: 45), (_) => _refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _notif.vmsRevision.removeListener(_onServerChange);
    _tapSub?.cancel();
    _poll?.cancel();
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  void _onServerChange() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _refresh);
  }

  Future<void> _refresh({bool initial = false}) async {
    if (!mounted) return;
    final prov = context.read<VmsProvider>();
    prov.updateRbac(context.read<AuthProvider>().rbac);
    // Server-scoped: ?scope=mine returns only visits this user hosts, for every
    // role. No company-wide data reaches this screen.
    await prov.fetchMine(isSilent: !initial);
    if (!mounted) return;
    if (_firstLoad && prov.mineLoadedOnce) {
      _firstLoad = false;
      if (_focusId != null) {
        _focus(_focusId!);
      } else if (prov.myApprovals.isEmpty) {
        // Nothing waiting: land on the most useful list instead of an empty one.
        setState(() => _tab = _onSite(prov).isNotEmpty ? HostTab.onSite : HostTab.today);
      }
    }
  }

  // ── Data slicing ─────────────────────────────────────────────────────────

  bool _matchesQuery(VmsVisitModel v) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return v.visitorName.toLowerCase().contains(q) ||
        v.visitorMobile.toLowerCase().contains(q) ||
        v.organization.toLowerCase().contains(q) ||
        v.purpose.toLowerCase().contains(q) ||
        (v.passCode?.toLowerCase().contains(q) ?? false) ||
        (v.visitorEmail?.toLowerCase().contains(q) ?? false);
  }

  List<VmsVisitModel> _mine(VmsProvider p) => p.myVisits.where(_matchesQuery).toList();

  bool _isToday(DateTime? d) {
    if (d == null) return false;
    final n = DateTime.now();
    return d.year == n.year && d.month == n.month && d.day == n.day;
  }

  List<VmsVisitModel> _needsYou(VmsProvider p) => p.myApprovals.where(_matchesQuery).toList();

  List<VmsVisitModel> _onSite(VmsProvider p) {
    final l = _mine(p).where((v) => v.isCheckedIn).toList();
    l.sort((a, b) => (b.isOverstayed ? 1 : 0).compareTo(a.isOverstayed ? 1 : 0));
    return l;
  }

  List<VmsVisitModel> _today(VmsProvider p) {
    final l = _mine(p).where((v) {
      if (v.isPendingApproval) return false;
      return _isToday(v.expectedArrival) || _isToday(v.actualArrival) || _isToday(v.actualDeparture);
    }).toList();
    int rank(VmsVisitModel v) => v.isCheckedIn ? 0 : (v.isScheduled ? 1 : 2);
    l.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      if (r != 0) return r;
      return (a.expectedArrival ?? a.createdAt ?? DateTime.now()).compareTo(b.expectedArrival ?? b.createdAt ?? DateTime.now());
    });
    return l;
  }

  List<VmsVisitModel> _upcoming(VmsProvider p) {
    final now = DateTime.now();
    final startTomorrow = DateTime(now.year, now.month, now.day).add(const Duration(days: 1));
    final l = _mine(p).where((v) => v.isScheduled && v.expectedArrival != null && !v.expectedArrival!.isBefore(startTomorrow)).toList();
    l.sort((a, b) => a.expectedArrival!.compareTo(b.expectedArrival!));
    return l;
  }

  List<VmsVisitModel> _history(VmsProvider p) {
    final l = _mine(p).where((v) => v.isCheckedOut || v.isRejected || v.isExpired || v.isCancelled).toList();
    l.sort((a, b) => (b.actualDeparture ?? b.createdAt ?? DateTime(2000)).compareTo(a.actualDeparture ?? a.createdAt ?? DateTime(2000)));
    return l.take(60).toList();
  }

  void _focus(String visitId) {
    final p = context.read<VmsProvider>();
    final rbac = context.read<AuthProvider>().rbac;
    VmsVisitModel? v;
    for (final x in [...p.myApprovals, ...p.myVisits]) {
      if (x.id == visitId) {
        v = x;
        break;
      }
    }
    // If not found in personal visits, check company approvals / visits for admins/security
    if (v == null && rbac.canViewAllVisits) {
      for (final x in [...p.approvals, ...p.visits]) {
        if (x.id == visitId) {
          v = x;
          break;
        }
      }
      if (v != null) {
        unawaited(_notif.markVisitRead(visitId));
        openGateOperations(context, initialSection: v.isPendingApproval ? 'approvals' : 'visits');
        return;
      }
    }
    setState(() {
      _focusId = visitId;
      if (v != null) {
        _tab = v.isPendingApproval
            ? HostTab.needsYou
            : v.isCheckedIn
                ? HostTab.onSite
                : (_isToday(v.expectedArrival) || _isToday(v.actualDeparture))
                    ? HostTab.today
                    : (v.isScheduled ? HostTab.upcoming : HostTab.history);
      }
    });
    unawaited(_notif.markVisitRead(visitId));
    // A visit that no longer needs action still opens its detail.
    if (v != null && !v.isPendingApproval) {
      final target = v;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showVisitDetail(context, target);
      });
    }
    // Drop the highlight after a moment.
    Future.delayed(const Duration(seconds: 4), () {
      if (mounted && _focusId == visitId) setState(() => _focusId = null);
    });
  }

  // ── UI ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final prov = context.watch<VmsProvider>();
    final notif = context.watch<NotificationService>();
    final needs = _needsYou(prov);
    final today = _today(prov);
    final onSite = _onSite(prov);
    final upcoming = _upcoming(prov);
    final history = _history(prov);
    final rbac = context.watch<AuthProvider>().rbac;
    final loading = prov.isMineLoading && !prov.mineLoadedOnce;
    final failed = !prov.isMineLoading && !prov.mineLoadedOnce && prov.mineError != null;

    final lists = {
      HostTab.needsYou: needs,
      HostTab.today: today,
      HostTab.onSite: onSite,
      HostTab.upcoming: upcoming,
      HostTab.history: history,
    };
    final current = lists[_tab]!;

    return Scaffold(
      backgroundColor: AppUi.canvas(context),
      appBar: AppBar(
        titleSpacing: 0,
        bottom: prov.isMineLoading && prov.mineLoadedOnce
            ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2))
            : null,
        title: _searching
            ? TextField(
                controller: _searchCtrl,
                autofocus: true,
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(
                  hintText: 'Search name, phone, company, pass…',
                  border: InputBorder.none,
                ),
                onChanged: (v) => setState(() => _query = v),
              )
            : Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('My Visitors', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppUi.textPrimary(context))),
            Row(children: [
              Icon(Icons.circle, size: 7, color: notif.isRealtimeConnected ? AppTheme.success : const Color(0xFF94A3B8)),
              const SizedBox(width: 4),
              Text(
                notif.isRealtimeConnected ? 'Live' : 'Reconnecting… (refreshing every 45s)',
                style: TextStyle(fontSize: 10.5, color: AppUi.textSecondary(context), fontWeight: FontWeight.w600),
              ),
            ]),
          ],
        ),
        actions: [
          IconButton(
            tooltip: _searching ? 'Close search' : 'Search',
            onPressed: () => setState(() {
              _searching = !_searching;
              if (!_searching) {
                _searchCtrl.clear();
                _query = '';
              }
            }),
            icon: Icon(_searching ? Icons.close_rounded : Icons.search_rounded),
          ),
          if (!_searching)
            IconButton(tooltip: 'Refresh', onPressed: () => _refresh(initial: true), icon: const Icon(Icons.refresh_rounded)),
          if (!_searching && rbac.canViewAllVisits)
            IconButton(
              tooltip: 'Gate operations (all visitors)',
              onPressed: () => openGateOperations(context),
              icon: const Icon(Icons.admin_panel_settings_rounded),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => NewVisitSheet.show(context),
        backgroundColor: AppTheme.primaryDark,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.person_add_alt_1_rounded),
        label: const Text('Invite visitor', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: Column(
        children: [
          _summary(context, needs.length, today.length, onSite.length, onSite.where((v) => v.isOverstayed).length),
          _tabs(context, {
            HostTab.needsYou: needs.length,
            HostTab.today: today.length,
            HostTab.onSite: onSite.length,
            HostTab.upcoming: upcoming.length,
            HostTab.history: history.length,
          }),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => _refresh(initial: true),
              child: loading
                  ? ListView(children: const [SizedBox(height: 160), Center(child: CircularProgressIndicator())])
                  : failed
                      ? ListView(children: [const SizedBox(height: 80), _errorState(context, prov.mineError!)])
                  : current.isEmpty
                      ? ListView(children: [const SizedBox(height: 80), _empty(context)])
                      : _list(context, current),
            ),
          ),
        ],
      ),
    );
  }

  Widget _summary(BuildContext context, int waiting, int today, int onSite, int overstay) {
    Widget tile(String label, int n, Color c, HostTab tab, IconData icon) => Expanded(
          child: Semantics(
            button: true,
            label: '$n $label',
            child: InkWell(
              borderRadius: BorderRadius.circular(AppUi.rLg),
              onTap: () => setState(() => _tab = tab),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
                decoration: BoxDecoration(
                  color: n > 0 ? c.withValues(alpha: 0.10) : AppUi.surface(context),
                  borderRadius: BorderRadius.circular(AppUi.rLg),
                  border: Border.all(color: n > 0 ? c.withValues(alpha: 0.45) : AppUi.border(context)),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(icon, size: 16, color: c),
                  const SizedBox(height: 4),
                  Text('$n', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: AppUi.textPrimary(context))),
                  Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppUi.textSecondary(context))),
                ]),
              ),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppUi.md, AppUi.sm, AppUi.md, 0),
      child: Row(children: [
        tile('Waiting', waiting, AppTheme.warning, HostTab.needsYou, Icons.hourglass_top_rounded),
        const SizedBox(width: AppUi.sm),
        tile('Today', today, AppTheme.primary, HostTab.today, Icons.today_rounded),
        const SizedBox(width: AppUi.sm),
        tile(overstay > 0 ? 'On-site · $overstay late' : 'On-site', onSite, overstay > 0 ? AppTheme.error : AppTheme.success, HostTab.onSite, Icons.badge_rounded),
      ]),
    );
  }

  Widget _tabs(BuildContext context, Map<HostTab, int> counts) {
    const labels = {
      HostTab.needsYou: 'Needs you',
      HostTab.today: 'Today',
      HostTab.onSite: 'On-site',
      HostTab.upcoming: 'Upcoming',
      HostTab.history: 'History',
    };
    return SizedBox(
      height: 52,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppUi.md, vertical: AppUi.sm),
        children: [
          for (final t in HostTab.values)
            Padding(
              padding: const EdgeInsets.only(right: AppUi.sm),
              child: ChoiceChip(
                label: Text(
                  counts[t]! > 0 && t != HostTab.history ? '${labels[t]} · ${counts[t]}' : labels[t]!,
                  style: TextStyle(fontSize: 12.5, fontWeight: _tab == t ? FontWeight.w800 : FontWeight.w600),
                ),
                selected: _tab == t,
                onSelected: (_) => setState(() => _tab = t),
              ),
            ),
        ],
      ),
    );
  }

  Widget _list(BuildContext context, List<VmsVisitModel> items) {
    final children = <Widget>[];
    if (_tab == HostTab.upcoming) {
      String? lastDay;
      for (final v in items) {
        final d = dayLabel(v.expectedArrival!);
        if (d != lastDay) {
          children.add(Padding(padding: const EdgeInsets.only(top: AppUi.sm), child: AppUi.sectionLabel(context, d)));
          lastDay = d;
        }
        children.add(VisitRow(visit: v, highlighted: v.id == _focusId, onOpen: () => showVisitDetail(context, v)));
      }
    } else {
      for (final v in items) {
        children.add(_tab == HostTab.needsYou
            ? ApprovalTile(
                key: ValueKey(v.id),
                visit: v,
                highlighted: v.id == _focusId,
                onOpen: () => showVisitDetail(context, v),
              )
            : VisitRow(visit: v, highlighted: v.id == _focusId, onOpen: () => showVisitDetail(context, v)));
      }
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(AppUi.md, 0, AppUi.md, 96),
      children: children,
    );
  }

  Widget _errorState(BuildContext context, String message) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(children: [
        Icon(Icons.cloud_off_rounded, size: 48, color: AppUi.textSecondary(context).withValues(alpha: 0.6)),
        const SizedBox(height: AppUi.md),
        Text("Couldn't load your visitors", textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppUi.tHeading, fontWeight: FontWeight.w800, color: AppUi.textPrimary(context))),
        const SizedBox(height: 6),
        Text(message, textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppUi.tBody, color: AppUi.textSecondary(context), height: 1.4)),
        const SizedBox(height: AppUi.md),
        FilledButton.icon(
          onPressed: () => _refresh(initial: true),
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Try again'),
        ),
      ]),
    );
  }

  Widget _empty(BuildContext context) {
    if (_query.trim().isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Text('No visitors match "${_query.trim()}"', textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppUi.tBody, color: AppUi.textSecondary(context))),
      );
    }
    final prov = context.read<VmsProvider>();
    final rbac = context.read<AuthProvider>().rbac;
    final (IconData icon, String title, String body) = switch (_tab) {
      HostTab.needsYou => (Icons.task_alt_rounded, 'Nobody is waiting for you', 'When a visitor arrives at the gate for you, they appear here and you get a notification.'),
      HostTab.today => (Icons.today_rounded, 'No visitors today', 'Invite someone and share their pass so the gate can let them in quickly.'),
      HostTab.onSite => (Icons.badge_outlined, 'No visitors on the premises', 'Checked-in visitors show here with how long they have been on-site.'),
      HostTab.upcoming => (Icons.event_available_rounded, 'Nothing booked ahead', 'Visits you schedule for later days appear here.'),
      HostTab.history => (Icons.history_rounded, 'No past visits yet', 'Completed, declined and expired visits appear here.'),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(children: [
        Icon(icon, size: 48, color: AppUi.textSecondary(context).withValues(alpha: 0.6)),
        const SizedBox(height: AppUi.md),
        Text(title, textAlign: TextAlign.center, style: TextStyle(fontSize: AppUi.tHeading, fontWeight: FontWeight.w800, color: AppUi.textPrimary(context))),
        const SizedBox(height: 6),
        Text(body, textAlign: TextAlign.center, style: TextStyle(fontSize: AppUi.tBody, color: AppUi.textSecondary(context), height: 1.4)),
        if (rbac.canViewAllVisits && prov.approvals.isNotEmpty) ...[
          const SizedBox(height: 24),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    const Icon(Icons.shield_outlined, color: Color(0xFFB45309), size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${prov.approvals.length} Gate Approval(s) Awaiting Review',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Color(0xFF92400E)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'There are pending visitors awaiting approval in company-wide Gate Operations.',
                  style: TextStyle(fontSize: 11.5, color: Color(0xFF78350F), height: 1.3),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () => openGateOperations(context, initialSection: 'approvals'),
                    icon: const Icon(Icons.checklist_rounded, size: 16),
                    label: const Text('Open Gate Approvals Queue', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFD97706),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ]),
    );
  }
}

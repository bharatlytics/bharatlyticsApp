import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../../models/vms_visit_model.dart';
import '../../../../providers/vms_provider.dart';

/// Sections of the gate board, in display order.
enum GateGroup { waiting, approved, inside, declined }

const _groupMeta = {
  GateGroup.waiting: ('Waiting for host', Color(0xFFD97706), Icons.hourglass_top_rounded),
  GateGroup.approved: ('Approved · can enter', Color(0xFF16A34A), Icons.verified_rounded),
  GateGroup.inside: ('On site', Color(0xFF2563EB), Icons.how_to_reg_rounded),
  GateGroup.declined: ('Declined', Color(0xFFDC2626), Icons.block_rounded),
};

/// Today's visits split by what the guard needs to know. Visits booked for
/// another day, finished or cancelled ones are left out.
Map<GateGroup, List<VmsVisitModel>> groupGateVisits(List<VmsVisitModel> visits, {String query = ''}) {
  final q = query.trim().toLowerCase();
  final digits = q.replaceAll(RegExp(r'\D'), '');
  final out = {for (final g in GateGroup.values) g: <VmsVisitModel>[]};
  for (final v in visits) {
    if (q.isNotEmpty &&
        !v.visitorName.toLowerCase().contains(q) &&
        !v.hostEmployeeName.toLowerCase().contains(q) &&
        !(digits.length >= 3 && v.visitorMobile.replaceAll(RegExp(r'\D'), '').contains(digits))) {
      continue;
    }
    final g = v.isPendingApproval
        ? GateGroup.waiting
        : v.isCheckedIn
            ? GateGroup.inside
            : v.isRejected
                ? GateGroup.declined
                : (v.isScheduled && !v.isForFutureDay)
                    ? GateGroup.approved
                    : null;
    if (g != null) out[g]!.add(v);
  }
  // Longest wait first; the rest by expected time.
  out[GateGroup.waiting]!.sort((a, b) => (a.waitingSince ?? a.createdAt ?? DateTime.now())
      .compareTo(b.waitingSince ?? b.createdAt ?? DateTime.now()));
  int byTime(VmsVisitModel a, VmsVisitModel b) => (a.expectedArrival ?? a.createdAt ?? DateTime(2000))
      .compareTo(b.expectedArrival ?? b.createdAt ?? DateTime(2000));
  out[GateGroup.approved]!.sort(byTime);
  out[GateGroup.inside]!.sort(byTime);
  return out;
}

/// Right-side panel on the kiosk: who is approved, who is still waiting for
/// their host, who is inside. Read-only; refreshes while open.
class KioskGateBoard extends StatefulWidget {
  const KioskGateBoard({super.key});

  @override
  State<KioskGateBoard> createState() => _KioskGateBoardState();
}

class _KioskGateBoardState extends State<KioskGateBoard> {
  List<VmsVisitModel>? _visits;
  bool _failed = false;
  bool _loading = true;
  String _query = '';
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    // Host decisions land within seconds; poll only while the panel is open.
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final list = await context.read<VmsProvider>().fetchTodayGateVisits();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = list == null;
      if (list != null) _visits = list;
    });
  }

  @override
  Widget build(BuildContext context) {
    final groups = groupGateVisits(_visits ?? const [], query: _query);
    final width = MediaQuery.sizeOf(context).width;
    return Drawer(
      width: width < 480 ? width * 0.88 : 420,
      backgroundColor: const Color(0xFFF8FAFC),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 6, 4),
              child: Row(
                children: [
                  const Expanded(
                    child: Text("Today's visitors",
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                  ),
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: () {
                      setState(() => _loading = true);
                      _load();
                    },
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  for (final g in GateGroup.values)
                    Expanded(child: _CountTile(group: g, count: groups[g]!.length)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: TextField(
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  hintText: 'Search name, mobile or host',
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                ),
              ),
            ),
            if (_failed)
              Container(
                margin: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFFECACA)),
                ),
                child: Text(
                  _visits == null
                      ? "Couldn't load today's visits. Check the network."
                      : 'Offline · showing the last list loaded.',
                  style: const TextStyle(fontSize: 11.5, color: Color(0xFF991B1B)),
                ),
              ),
            Expanded(
              child: _loading && _visits == null
                  ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(12, 6, 12, 16),
                        children: [
                          if (groups.values.every((l) => l.isEmpty))
                            Padding(
                              padding: const EdgeInsets.only(top: 40),
                              child: Text(
                                _query.isEmpty ? 'No visits today yet.' : 'No visitor matches "$_query".',
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                              ),
                            ),
                          for (final g in GateGroup.values)
                            if (groups[g]!.isNotEmpty) ...[
                              _SectionHeader(group: g, count: groups[g]!.length),
                              for (final v in groups[g]!) _VisitRow(visit: v, group: g),
                            ],
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CountTile extends StatelessWidget {
  final GateGroup group;
  final int count;
  const _CountTile({required this.group, required this.count});

  @override
  Widget build(BuildContext context) {
    final (label, color, _) = _groupMeta[group]!;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 2),
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        children: [
          Text('$count', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: color)),
          Text(label.split(' ').first, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: color)),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final GateGroup group;
  final int count;
  const _SectionHeader({required this.group, required this.count});

  @override
  Widget build(BuildContext context) {
    final (label, color, icon) = _groupMeta[group]!;
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 4),
      child: Row(
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 6),
          Text('$label ($count)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: color)),
        ],
      ),
    );
  }
}

class _VisitRow extends StatelessWidget {
  final VmsVisitModel visit;
  final GateGroup group;
  const _VisitRow({required this.visit, required this.group});

  @override
  Widget build(BuildContext context) {
    final (_, color, _) = _groupMeta[group]!;
    final time = DateFormat('h:mm a');
    final String note;
    switch (group) {
      case GateGroup.waiting:
        final since = visit.waitingSince ?? visit.createdAt;
        final mins = since == null ? null : DateTime.now().difference(since).inMinutes;
        note = mins == null ? 'Waiting' : 'Waiting ${mins < 1 ? '<1' : mins} min';
      case GateGroup.approved:
        note = visit.expectedArrival != null ? 'Expected ${time.format(visit.expectedArrival!.toLocal())}' : 'Approved';
      case GateGroup.inside:
        note = visit.actualArrival != null ? 'In since ${time.format(visit.actualArrival!.toLocal())}' : 'On site';
      case GateGroup.declined:
        note = (visit.rejectionReason?.isNotEmpty ?? false) ? visit.rejectionReason! : 'Declined by host';
    }
    final org = visit.organization.isNotEmpty ? ' · ${visit.organization}' : '';
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border(left: BorderSide(color: color, width: 3)),
      ),
      child: Semantics(
        label: '${visit.visitorName}, ${_groupMeta[group]!.$1}, $note',
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${visit.visitorName}$org',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF0F172A))),
            const SizedBox(height: 2),
            Text('Host: ${visit.hostEmployeeName.isEmpty ? '—' : visit.hostEmployeeName}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569))),
            Text(note,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color)),
          ],
        ),
      ),
    );
  }
}

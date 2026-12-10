import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/services/notification_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/widgets/secure_image.dart';
import '../../../../models/vms_visit_model.dart';
import '../../../../providers/vms_provider.dart';
import '../widgets/digital_pass_sheet.dart';

// ── Formatting helpers ─────────────────────────────────────────────────────

String humanDuration(Duration d) {
  final m = d.inMinutes;
  if (m < 1) return 'just now';
  if (m < 60) return '${m}m';
  final h = d.inHours;
  if (h < 24) return m % 60 == 0 ? '${h}h' : '${h}h ${m % 60}m';
  return '${d.inDays}d';
}

String dayLabel(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = day.difference(today).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Tomorrow';
  if (diff == -1) return 'Yesterday';
  return DateFormat('EEE, d MMM').format(d);
}

({String label, Color color}) statusStyle(VmsVisitModel v) {
  if (v.isCheckedIn && v.isOverstayed) return (label: 'OVERSTAY', color: AppTheme.error);
  if (v.isCheckedIn) return (label: 'ON-SITE', color: AppTheme.success);
  if (v.isPendingApproval) return (label: 'NEEDS YOU', color: AppTheme.warning);
  if (v.status == 'approved') return (label: 'APPROVED', color: AppTheme.info);
  if (v.isScheduled) return (label: 'EXPECTED', color: AppTheme.primary);
  if (v.isCheckedOut) return (label: 'LEFT', color: const Color(0xFF64748B));
  if (v.isRejected) return (label: 'DECLINED', color: AppTheme.error);
  if (v.isExpired) return (label: 'EXPIRED', color: const Color(0xFF94A3B8));
  if (v.isCancelled) return (label: 'CANCELLED', color: const Color(0xFF94A3B8));
  return (label: v.status.toUpperCase(), color: const Color(0xFF64748B));
}

Future<void> callVisitor(BuildContext context, String phone) async {
  final clean = phone.replaceAll(RegExp(r'[^0-9+]'), '');
  if (clean.isEmpty) return;
  try {
    await launchUrl(Uri.parse('tel:$clean'));
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open the dialer')));
    }
  }
}

/// Full-screen, pinch-to-zoom photo viewer for visitor / gate photos.
Future<void> showPhotoViewer(BuildContext context, String? url, String title) {
  final resolved = AppUi.absoluteUrl(url);
  if (resolved == null) return Future.value();
  return Navigator.of(context).push(PageRouteBuilder(
    opaque: false,
    barrierColor: Colors.black,
    pageBuilder: (ctx, _, __) => Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(title, style: const TextStyle(fontSize: 15)),
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 1,
          maxScale: 5,
          child: SecureImage(
            url: resolved,
            fit: BoxFit.contain,
            fallback: const Center(child: CircularProgressIndicator(color: Colors.white)),
          ),
        ),
      ),
    ),
    transitionsBuilder: (ctx, anim, _, child) => FadeTransition(opacity: anim, child: child),
  ));
}

/// Re-renders its child every [period] so relative times stay current.
class Ticker extends StatefulWidget {
  final Duration period;
  final WidgetBuilder builder;
  const Ticker({super.key, this.period = const Duration(seconds: 30), required this.builder});
  @override
  State<Ticker> createState() => _TickerState();
}

class _TickerState extends State<Ticker> {
  Timer? _t;
  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(widget.period, (_) => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

// ── Approve / decline actions (shared by tile, detail sheet, notifications) ──

Future<bool> approveVisitFlow(BuildContext context, VmsVisitModel visit, {bool directCheckin = false}) async {
  final prov = context.read<VmsProvider>();
  final notif = context.read<NotificationService>();
  final messenger = ScaffoldMessenger.of(context);
  HapticFeedback.mediumImpact();
  final res = await prov.approveVisit(visit.id, directCheckin: directCheckin);
  if (res['success'] == true) {
    unawaited(notif.markVisitRead(visit.id));
    messenger.showSnackBar(SnackBar(
      backgroundColor: AppTheme.success,
      content: Text(res['checkedIn'] == true
          ? '${visit.visitorName} approved and checked in'
          : '${visit.visitorName} approved — the gate has been told'),
    ));
    return true;
  }
  messenger.showSnackBar(SnackBar(
    backgroundColor: AppTheme.error,
    content: Text(res['error']?.toString() ?? 'Could not approve. Try again.'),
  ));
  // Someone else may have acted on it: resync.
  unawaited(prov.fetchMine(isSilent: true));
  unawaited(prov.fetchMyApprovals(isSilent: true));
  return false;
}

Future<bool> declineVisitFlow(BuildContext context, VmsVisitModel visit) async {
  final reason = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _DeclineSheet(visit: visit),
  );
  if (reason == null || !context.mounted) return false;
  final prov = context.read<VmsProvider>();
  final notif = context.read<NotificationService>();
  final messenger = ScaffoldMessenger.of(context);
  HapticFeedback.mediumImpact();
  final res = await prov.rejectVisit(visit.id, reason);
  if (res['success'] == true) {
    unawaited(notif.markVisitRead(visit.id));
    messenger.showSnackBar(SnackBar(content: Text('Declined ${visit.visitorName}. The gate and the visitor have been told.')));
    return true;
  }
  messenger.showSnackBar(SnackBar(
    backgroundColor: AppTheme.error,
    content: Text(res['error']?.toString() ?? 'Could not decline. Try again.'),
  ));
  unawaited(prov.fetchMine(isSilent: true));
  unawaited(prov.fetchMyApprovals(isSilent: true));
  return false;
}

class _DeclineSheet extends StatefulWidget {
  final VmsVisitModel visit;
  const _DeclineSheet({required this.visit});
  @override
  State<_DeclineSheet> createState() => _DeclineSheetState();
}

class _DeclineSheetState extends State<_DeclineSheet> {
  static const _reasons = [
    'Not available right now',
    'I am not expecting this visitor',
    'Please reschedule',
    'Meeting cancelled',
  ];
  String? _picked;
  final _other = TextEditingController();

  @override
  void dispose() {
    _other.dispose();
    super.dispose();
  }

  String? get _reason => _picked == 'Other' ? (_other.text.trim().isEmpty ? null : _other.text.trim()) : _picked;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        decoration: BoxDecoration(
          color: AppUi.surface(context),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: AppUi.sheetPad,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(child: Container(width: 36, height: 4, decoration: BoxDecoration(color: AppUi.border(context), borderRadius: BorderRadius.circular(4)))),
              const SizedBox(height: AppUi.md),
              Text('Decline ${widget.visit.visitorName}?',
                  style: TextStyle(fontSize: AppUi.tHeading, fontWeight: FontWeight.w800, color: AppUi.textPrimary(context))),
              const SizedBox(height: 4),
              Text('The visitor and the security gate will see this reason.',
                  style: TextStyle(fontSize: AppUi.tBody, color: AppUi.textSecondary(context))),
              const SizedBox(height: AppUi.md),
              Wrap(
                spacing: AppUi.sm,
                runSpacing: AppUi.sm,
                children: [
                  for (final r in [..._reasons, 'Other'])
                    ChoiceChip(
                      label: Text(r, style: const TextStyle(fontSize: 12.5)),
                      selected: _picked == r,
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      onSelected: (_) => setState(() => _picked = r),
                    ),
                ],
              ),
              if (_picked == 'Other') ...[
                const SizedBox(height: AppUi.md),
                TextField(
                  controller: _other,
                  autofocus: true,
                  maxLength: 140,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'Reason', border: OutlineInputBorder(), isDense: true),
                ),
              ],
              const SizedBox(height: AppUi.md),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Keep waiting'),
                    ),
                  ),
                  const SizedBox(width: AppUi.sm),
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                        backgroundColor: AppTheme.error,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: _reason == null ? null : () => Navigator.pop(context, _reason),
                      child: const Text('Decline', style: TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Approval card ("Needs you") ────────────────────────────────────────────

class ApprovalTile extends StatefulWidget {
  final VmsVisitModel visit;
  final bool highlighted;
  final VoidCallback onOpen;
  const ApprovalTile({super.key, required this.visit, required this.onOpen, this.highlighted = false});
  @override
  State<ApprovalTile> createState() => _ApprovalTileState();
}

class _ApprovalTileState extends State<ApprovalTile> {
  bool _busy = false;

  Future<void> _run(Future<bool> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    await action();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.visit;
    final since = v.waitingSince;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      margin: const EdgeInsets.only(bottom: AppUi.md),
      decoration: AppUi.card(context, accentBorder: widget.highlighted ? AppTheme.warning : AppTheme.warning.withValues(alpha: 0.35), borderWidth: widget.highlighted ? 2 : 1),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppUi.rLg),
        onTap: widget.onOpen,
        child: Padding(
          padding: AppUi.cardPad,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppUi.avatar(v.gatePhotoUrl ?? v.photoUrl, v.visitorName, radius: 28, color: AppTheme.warning),
                  const SizedBox(width: AppUi.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(v.visitorName,
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppUi.textPrimary(context))),
                        const SizedBox(height: 2),
                        Text(v.organization,
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: AppUi.tBody, color: AppUi.textSecondary(context))),
                        const SizedBox(height: 6),
                        Wrap(spacing: 6, runSpacing: 4, children: [
                          AppUi.pill(v.isWalkin ? 'WALK-IN' : 'SCHEDULED', v.isWalkin ? AppTheme.warning : AppTheme.primary,
                              icon: v.isWalkin ? Icons.directions_walk_rounded : Icons.event_rounded),
                          AppUi.pill(v.ndaSigned ? 'NDA SIGNED' : 'NDA PENDING', v.ndaSigned ? AppTheme.success : const Color(0xFF64748B),
                              icon: v.ndaSigned ? Icons.verified_rounded : Icons.pending_outlined),
                        ]),
                      ],
                    ),
                  ),
                  if (since != null)
                    Ticker(builder: (_) {
                      final waited = DateTime.now().difference(since);
                      final hot = waited.inMinutes >= 10;
                      return Semantics(
                        label: 'Waiting ${humanDuration(waited)}',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text('WAITING', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: AppUi.textSecondary(context), letterSpacing: 0.6)),
                            Text(humanDuration(waited),
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w900,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                  color: hot ? AppTheme.error : AppTheme.warning,
                                )),
                          ],
                        ),
                      );
                    }),
                ],
              ),
              const SizedBox(height: AppUi.sm),
              if (v.purpose.isNotEmpty) _InfoLine(icon: Icons.assignment_outlined, text: v.purpose),
              if (v.visitorMobile.isNotEmpty) _InfoLine(icon: Icons.phone_iphone_rounded, text: v.visitorMobile),
              if ((v.buildingZone ?? '').isNotEmpty) _InfoLine(icon: Icons.location_on_outlined, text: v.buildingZone!),
              if (v.expectedArrival != null && !v.isWalkin)
                _InfoLine(icon: Icons.schedule_rounded, text: 'Booked for ${dayLabel(v.expectedArrival!)}, ${DateFormat('hh:mm a').format(v.expectedArrival!)}'),
              if ((v.vehicleNumber ?? '').isNotEmpty) _InfoLine(icon: Icons.directions_car_rounded, text: v.vehicleNumber!),
              const SizedBox(height: AppUi.md),
              Row(
                children: [
                  if (v.visitorMobile.isNotEmpty)
                    IconButton.outlined(
                      tooltip: 'Call ${v.visitorName}',
                      onPressed: () => callVisitor(context, v.visitorMobile),
                      icon: const Icon(Icons.call_rounded, size: 20),
                    ),
                  const SizedBox(width: AppUi.sm),
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                        foregroundColor: AppTheme.error,
                        side: BorderSide(color: AppTheme.error.withValues(alpha: 0.5)),
                      ),
                      onPressed: _busy ? null : () => _run(() => declineVisitFlow(context, v)),
                      child: const Text('Decline', style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
                  const SizedBox(width: AppUi.sm),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                        backgroundColor: AppTheme.success,
                        foregroundColor: Colors.white,
                        elevation: 0,
                      ),
                      onPressed: _busy ? null : () => _run(() => approveVisitFlow(context, v, directCheckin: v.ndaSigned)),
                      icon: _busy
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.check_rounded, size: 20),
                      label: Text(v.ndaSigned ? 'Approve & let in' : 'Approve',
                          style: const TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  final IconData icon;
  final String text;
  const _InfoLine({required this.icon, required this.text});
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Row(children: [
        Icon(icon, size: 14, color: AppUi.textSecondary(context)),
        const SizedBox(width: 6),
        Expanded(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: AppUi.tBody, color: AppUi.textSecondary(context)))),
      ]),
    );
  }
}

// ── Compact visit row (Today / On-site / Upcoming / History) ───────────────

class VisitRow extends StatelessWidget {
  final VmsVisitModel visit;
  final VoidCallback onOpen;
  final bool highlighted;
  const VisitRow({super.key, required this.visit, required this.onOpen, this.highlighted = false});

  @override
  Widget build(BuildContext context) {
    final v = visit;
    final s = statusStyle(v);
    final time = v.isCheckedIn ? v.actualArrival : (v.isCheckedOut ? v.actualDeparture : v.expectedArrival);
    return Container(
      margin: const EdgeInsets.only(bottom: AppUi.sm),
      decoration: AppUi.card(context, accentBorder: highlighted ? AppTheme.primary : null, borderWidth: highlighted ? 2 : 1),
      child: ListTile(
        onTap: onOpen,
        contentPadding: const EdgeInsets.symmetric(horizontal: AppUi.md, vertical: 4),
        leading: AppUi.avatar(v.photoUrl ?? v.gatePhotoUrl, v.visitorName, radius: 22, color: s.color),
        title: Text(v.visitorName, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: AppUi.tTitle, fontWeight: FontWeight.w700, color: AppUi.textPrimary(context))),
        subtitle: v.isCheckedIn
            ? Ticker(builder: (_) {
                final on = v.actualArrival != null ? DateTime.now().difference(v.actualArrival!) : null;
                return Text(
                  v.isOverstayed
                      ? 'Over time by ${v.overstayMinutes}m · ${v.organization}'
                      : 'On-site ${on != null ? humanDuration(on) : ''} · ${v.organization}',
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: AppUi.tBody, color: v.isOverstayed ? AppTheme.error : AppUi.textSecondary(context)),
                );
              })
            : Text(
                '${time != null ? DateFormat('hh:mm a').format(time) : '—'} · ${v.purpose}',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: AppUi.tBody, color: AppUi.textSecondary(context)),
              ),
        trailing: v.isCheckedIn && v.hostExitApproved
            ? AppUi.pill('EXIT CLEARED', AppTheme.success, icon: Icons.check_circle_rounded)
            : AppUi.pill(s.label, s.color),
      ),
    );
  }
}

// ── In-meeting actions (Extend stay & Conclude meeting) ──────────────────────

Future<bool> showExtendVisitDialog(BuildContext context, VmsVisitModel visit) async {
  final formKey = GlobalKey<FormState>();
  double hours = 1.0;
  final reasonController = TextEditingController(text: 'Meeting extended by host');

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.more_time_rounded, color: Color(0xFF6366F1)),
              SizedBox(width: 8),
              Text('Extend Visit Stay', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            ],
          ),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Extending stay for ${visit.visitorName} (${visit.organization})',
                  style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                ),
                const SizedBox(height: 16),
                const Text('Additional Duration', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [0.5, 1.0, 2.0, 4.0].map((h) {
                    final selected = hours == h;
                    return ChoiceChip(
                      label: Text(h == 0.5 ? '+30m' : '+${h.toInt()}h'),
                      selected: selected,
                      onSelected: (val) {
                        if (val) setState(() => hours = h);
                      },
                      selectedColor: const Color(0xFF6366F1).withValues(alpha: 0.2),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: reasonController,
                  decoration: InputDecoration(
                    labelText: 'Reason for extension',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    isDense: true,
                  ),
                  validator: (val) => val == null || val.trim().isEmpty ? 'Required' : null,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                if (formKey.currentState?.validate() != true) return;
                Navigator.pop(ctx, true);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF6366F1),
                foregroundColor: Colors.white,
              ),
              child: const Text('Extend'),
            ),
          ],
        );
      },
    ),
  );

  if (ok != true || !context.mounted) return false;
  final res = await context.read<VmsProvider>().extendVisit(
    visit.id,
    additionalHours: hours,
    reason: reasonController.text,
  );
  if (!context.mounted) return false;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(res['message'] ?? res['error'] ?? 'Visit extended'),
      backgroundColor: res['success'] == true ? const Color(0xFF10B981) : const Color(0xFFEF4444),
    ),
  );
  return res['success'] == true;
}

Future<bool> showConcludeMeetingDialog(BuildContext context, VmsVisitModel visit) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Row(
        children: [
          Icon(Icons.meeting_room_rounded, color: AppTheme.success, size: 22),
          SizedBox(width: 8),
          Text('Conclude Meeting?', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        ],
      ),
      content: Text(
        'Grant exit clearance for ${visit.visitorName}? The security gate and reception will be authorized to complete checkout.',
        style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Keep Active'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.success,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Authorize Exit'),
        ),
      ],
    ),
  );

  if (ok != true || !context.mounted) return false;
  final res = await context.read<VmsProvider>().approveExit(visit.id);
  if (!context.mounted) return false;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(res['message'] ?? res['error'] ?? 'Exit authorized'),
      backgroundColor: res['success'] == true ? const Color(0xFF10B981) : const Color(0xFFEF4444),
    ),
  );
  return res['success'] == true;
}

// ── Visit detail sheet (timeline + actions) ────────────────────────────────

Future<void> showVisitDetail(BuildContext context, VmsVisitModel visit) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _VisitDetailSheet(visit: visit),
  );
}

class _VisitDetailSheet extends StatelessWidget {
  final VmsVisitModel visit;
  const _VisitDetailSheet({required this.visit});

  @override
  Widget build(BuildContext context) {
    final v = visit;
    final s = statusStyle(v);
    final fmt = DateFormat('d MMM, hh:mm a');
    final events = <({IconData icon, String title, DateTime? at, Color color})>[
      (icon: v.isWalkin ? Icons.directions_walk_rounded : Icons.event_rounded, title: v.isWalkin ? 'Arrived as walk-in' : 'Visit booked', at: v.createdAt, color: AppTheme.primary),
      if (v.expectedArrival != null && !v.isWalkin) (icon: Icons.schedule_rounded, title: 'Expected', at: v.expectedArrival, color: AppTheme.info),
      if (v.gateArrivalTime != null) (icon: Icons.door_front_door_outlined, title: 'Reached the gate', at: v.gateArrivalTime, color: AppTheme.warning),
      if (v.approvedAt != null) (icon: Icons.verified_rounded, title: 'Approved${v.approvedBy != null ? ' by ${v.approvedBy}' : ''}', at: v.approvedAt, color: AppTheme.success),
      if (v.isRejected) (icon: Icons.block_rounded, title: 'Declined${v.rejectedBy != null ? ' by ${v.rejectedBy}' : ''}${v.rejectionReason != null ? ' — ${v.rejectionReason}' : ''}', at: null, color: AppTheme.error),
      if (v.actualArrival != null) (icon: Icons.login_rounded, title: 'Checked in', at: v.actualArrival, color: AppTheme.success),
      if (v.hostExitApprovedAt != null) (icon: Icons.meeting_room_rounded, title: 'Exit authorized${v.hostExitApprovedBy != null ? ' by ${v.hostExitApprovedBy}' : ''}', at: v.hostExitApprovedAt, color: AppTheme.success),
      if (v.actualDeparture != null) (icon: Icons.logout_rounded, title: 'Checked out', at: v.actualDeparture, color: const Color(0xFF64748B)),
    ];

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      maxChildSize: 0.95,
      minChildSize: 0.4,
      builder: (ctx, scroll) => Container(
        decoration: BoxDecoration(color: AppUi.surface(context), borderRadius: const BorderRadius.vertical(top: Radius.circular(20))),
        child: ListView(
          controller: scroll,
          padding: AppUi.sheetPad,
          children: [
            Center(child: Container(width: 36, height: 4, decoration: BoxDecoration(color: AppUi.border(context), borderRadius: BorderRadius.circular(4)))),
            const SizedBox(height: AppUi.lg),
            Row(children: [
              GestureDetector(
                onTap: (v.photoUrl ?? v.gatePhotoUrl) == null
                    ? null
                    : () => showPhotoViewer(context, v.photoUrl ?? v.gatePhotoUrl, v.visitorName),
                child: AppUi.avatar(v.photoUrl ?? v.gatePhotoUrl, v.visitorName, radius: 38, color: s.color),
              ),
              const SizedBox(width: AppUi.md),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(v.visitorName, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AppUi.textPrimary(context))),
                  if (v.organization.isNotEmpty)
                    Text(v.organization, style: TextStyle(fontSize: AppUi.tBody, color: AppUi.textSecondary(context))),
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, runSpacing: 4, children: [
                    AppUi.pill(s.label, s.color),
                    if (v.visitorCategory.isNotEmpty) AppUi.pill(v.visitorCategory.toUpperCase(), const Color(0xFF64748B)),
                    AppUi.pill(v.isWalkin ? 'WALK-IN' : 'PRE-BOOKED', v.isWalkin ? AppTheme.warning : AppTheme.primary),
                  ]),
                ]),
              ),
            ]),
            if (v.isCheckedIn) ...[
              const SizedBox(height: AppUi.md),
              Ticker(builder: (_) => _onSiteBanner(context, v)),
            ],
            if (v.gatePhotoUrl != null && v.photoUrl != null && v.gatePhotoUrl != v.photoUrl) ...[
              const SizedBox(height: AppUi.lg),
              AppUi.sectionLabel(context, 'Identity check'),
              Row(children: [
                Expanded(child: _photoCard(context, v.photoUrl!, 'Registered photo', v.visitorName)),
                const SizedBox(width: AppUi.sm),
                Expanded(child: _photoCard(context, v.gatePhotoUrl!, 'Captured at gate', v.visitorName)),
              ]),
            ] else if (v.gatePhotoUrl != null && v.photoUrl == null) ...[
              const SizedBox(height: AppUi.lg),
              AppUi.sectionLabel(context, 'Gate photo'),
              _photoCard(context, v.gatePhotoUrl!, 'Captured at gate', v.visitorName),
            ],
            const SizedBox(height: AppUi.lg),
            AppUi.sectionLabel(context, 'Visit'),
            _kv(context, 'Purpose', v.purpose.isEmpty ? '—' : v.purpose),
            if ((v.buildingZone ?? '').isNotEmpty) _kv(context, 'Location', v.buildingZone!),
            if (v.expectedArrival != null) _kv(context, 'Expected', fmt.format(v.expectedArrival!)),
            if (v.expectedDeparture != null) _kv(context, 'Until', fmt.format(v.expectedDeparture!)),
            if (v.expectedArrival != null && v.expectedDeparture != null && v.expectedDeparture!.isAfter(v.expectedArrival!))
              _kv(context, 'Planned length', humanDuration(v.expectedDeparture!.difference(v.expectedArrival!))),
            if (v.actualArrival != null && v.actualDeparture != null)
              _kv(context, 'Time on-site', humanDuration(v.actualDeparture!.difference(v.actualArrival!))),
            if (v.hostEmployeeName.isNotEmpty)
              _kv(context, 'Host', [v.hostEmployeeName, if ((v.hostDepartment ?? '').isNotEmpty) v.hostDepartment!].join(' · ')),
            if ((v.lunchPreference ?? '').isNotEmpty && v.lunchPreference != 'none') _kv(context, 'Lunch', v.lunchPreference!),
            const SizedBox(height: AppUi.md),
            AppUi.sectionLabel(context, 'Visitor'),
            if (v.visitorMobile.isNotEmpty) _kv(context, 'Mobile', v.visitorMobile, copy: true),
            if ((v.visitorEmail ?? '').isNotEmpty) _kv(context, 'Email', v.visitorEmail!, copy: true),
            if ((v.idType ?? '').isNotEmpty) _kv(context, 'ID type', v.idType!),
            if ((v.vehicleNumber ?? '').isNotEmpty) _kv(context, 'Vehicle', v.vehicleNumber!),
            if ((v.belongings ?? '').isNotEmpty) _kv(context, 'Declared items', v.belongings!),
            _kv(context, 'NDA', v.ndaSigned ? 'Signed' : 'Not signed yet'),
            if (v.passCode != null) _kv(context, 'Pass code', v.passCode!, copy: true),
            if ((v.approvalNotes ?? '').isNotEmpty) _kv(context, 'Approval note', v.approvalNotes!),
            if ((v.rejectionReason ?? '').isNotEmpty) _kv(context, 'Decline reason', v.rejectionReason!),
            const SizedBox(height: AppUi.lg),
            AppUi.sectionLabel(context, 'Timeline'),
            for (final e in events)
              Padding(
                padding: const EdgeInsets.only(bottom: AppUi.sm),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(color: e.color.withValues(alpha: 0.12), shape: BoxShape.circle),
                    child: Icon(e.icon, size: 14, color: e.color),
                  ),
                  const SizedBox(width: AppUi.md),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(e.title, style: TextStyle(fontSize: AppUi.tBody, fontWeight: FontWeight.w700, color: AppUi.textPrimary(context))),
                      if (e.at != null) Text(fmt.format(e.at!), style: TextStyle(fontSize: 11.5, color: AppUi.textSecondary(context))),
                    ]),
                  ),
                ]),
              ),
            const SizedBox(height: AppUi.lg),
            if (v.isPendingApproval) ...[
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48), foregroundColor: AppTheme.error),
                    onPressed: () async {
                      final ok = await declineVisitFlow(context, v);
                      if (ok && context.mounted) Navigator.pop(context);
                    },
                    child: const Text('Decline'),
                  ),
                ),
                const SizedBox(width: AppUi.sm),
                Expanded(
                  flex: 2,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(48), backgroundColor: AppTheme.success, foregroundColor: Colors.white),
                    onPressed: () async {
                      final ok = await approveVisitFlow(context, v, directCheckin: v.ndaSigned);
                      if (ok && context.mounted) Navigator.pop(context);
                    },
                    child: Text(v.ndaSigned ? 'Approve & let in' : 'Approve', style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ]),
              const SizedBox(height: AppUi.sm),
            ],
            if (v.isCheckedIn) ...[
              if (v.hostExitApproved) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  decoration: BoxDecoration(
                    color: AppTheme.success.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(AppUi.rLg),
                    border: Border.all(color: AppTheme.success.withValues(alpha: 0.35)),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.check_circle_rounded, color: AppTheme.success, size: 20),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Exit clearance granted · Security gate authorized for checkout',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.success,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppUi.sm),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    foregroundColor: const Color(0xFF6366F1),
                    side: const BorderSide(color: Color(0xFF6366F1), width: 1.2),
                  ),
                  onPressed: () async {
                    final ok = await showExtendVisitDialog(context, v);
                    if (ok && context.mounted) Navigator.pop(context);
                  },
                  icon: const Icon(Icons.more_time_rounded, size: 18),
                  label: const Text('Extend Stay (+30m, +1h)'),
                ),
                const SizedBox(height: AppUi.sm),
              ] else ...[
                Row(children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        foregroundColor: const Color(0xFF6366F1),
                        side: const BorderSide(color: Color(0xFF6366F1), width: 1.2),
                      ),
                      onPressed: () async {
                        final ok = await showExtendVisitDialog(context, v);
                        if (ok && context.mounted) Navigator.pop(context);
                      },
                      icon: const Icon(Icons.more_time_rounded, size: 18),
                      label: const Text('Extend stay'),
                    ),
                  ),
                  const SizedBox(width: AppUi.sm),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        backgroundColor: AppTheme.success,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () async {
                        final ok = await showConcludeMeetingDialog(context, v);
                        if (ok && context.mounted) Navigator.pop(context);
                      },
                      icon: const Icon(Icons.meeting_room_rounded, size: 18),
                      label: const Text('End meeting', style: TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ),
                ]),
                const SizedBox(height: AppUi.sm),
              ],
            ],
            Row(children: [
              if (v.visitorMobile.isNotEmpty)
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                    onPressed: () => callVisitor(context, v.visitorMobile),
                    icon: const Icon(Icons.call_rounded, size: 18),
                    label: const Text('Call'),
                  ),
                ),
              if (v.visitorMobile.isNotEmpty && v.passCode != null) const SizedBox(width: AppUi.sm),
              if (v.passCode != null && (v.isScheduled || v.isCheckedIn))
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                    onPressed: () => DigitalPassSheet.show(context, v),
                    icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                    label: const Text('Visitor pass'),
                  ),
                ),
            ]),
            if (v.isScheduled) ...[
              const SizedBox(height: AppUi.sm),
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: AppTheme.error, minimumSize: const Size.fromHeight(44)),
                onPressed: () => _confirmCancel(context, v),
                icon: const Icon(Icons.event_busy_rounded, size: 18),
                label: const Text('Cancel this visit'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _kv(BuildContext context, String k, String val, {bool copy = false}) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 116, child: Text(k, style: TextStyle(fontSize: AppUi.tBody, color: AppUi.textSecondary(context)))),
        Expanded(child: Text(val, style: TextStyle(fontSize: AppUi.tBody, fontWeight: FontWeight.w600, color: AppUi.textPrimary(context)))),
        if (copy) Icon(Icons.copy_rounded, size: 14, color: AppUi.textSecondary(context)),
      ]),
    );
    if (!copy) return row;
    return InkWell(
      onTap: () {
        Clipboard.setData(ClipboardData(text: val));
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$k copied'), duration: const Duration(seconds: 1)));
      },
      child: row,
    );
  }

  Widget _onSiteBanner(BuildContext context, VmsVisitModel v) {
    final on = v.actualArrival != null ? DateTime.now().difference(v.actualArrival!) : null;
    final left = v.expectedDeparture?.difference(DateTime.now());
    final late = v.isOverstayed || (left != null && left.isNegative);
    final c = late ? AppTheme.error : AppTheme.success;
    return Container(
      padding: const EdgeInsets.all(AppUi.md),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppUi.rLg),
        border: Border.all(color: c.withValues(alpha: 0.4)),
      ),
      child: Row(children: [
        Icon(late ? Icons.timer_off_rounded : Icons.timer_rounded, color: c, size: 20),
        const SizedBox(width: AppUi.sm),
        Expanded(
          child: Text(
            [
              if (on != null) 'On-site for ${humanDuration(on)}',
              if (left != null)
                left.isNegative ? 'over by ${humanDuration(-left)}' : '${humanDuration(left)} left',
            ].join(' · '),
            style: TextStyle(fontWeight: FontWeight.w800, color: c, fontSize: AppUi.tTitle),
          ),
        ),
      ]),
    );
  }

  Widget _photoCard(BuildContext context, String url, String label, String name) {
    final resolved = AppUi.absoluteUrl(url);
    final fallback = Container(
      color: AppUi.border(context),
      alignment: Alignment.center,
      child: Icon(Icons.person_rounded, size: 40, color: AppUi.textSecondary(context)),
    );
    return Semantics(
      button: true,
      label: '$label of $name. Tap to enlarge.',
      child: InkWell(
        borderRadius: BorderRadius.circular(AppUi.rLg),
        onTap: () => showPhotoViewer(context, url, '$name · $label'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppUi.rLg),
            child: AspectRatio(
              aspectRatio: 3 / 4,
              child: SecureImage(url: resolved, fallback: fallback),
            ),
          ),
          const SizedBox(height: 4),
          Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppUi.textSecondary(context))),
        ]),
      ),
    );
  }

  Future<void> _confirmCancel(BuildContext context, VmsVisitModel v) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel this visit?'),
        content: Text('${v.visitorName}\'s pass will stop working.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Cancel visit')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final res = await context.read<VmsProvider>().cancelVisit(v.id, reason: 'Cancelled by host');
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(res['success'] == true ? 'Visit cancelled' : (res['error']?.toString() ?? 'Could not cancel')),
    ));
    if (res['success'] == true) Navigator.pop(context);
  }
}

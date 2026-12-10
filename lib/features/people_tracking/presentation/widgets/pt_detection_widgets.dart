import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../models/people_tracking_models.dart';
import '../../../../providers/people_tracking_provider.dart';
import '../pt_ui.dart';

/// Lazily loads the snapshot of one detection (`GET /events/:id/frame`).
class PtEventSnapshot extends StatefulWidget {
  final String eventId;
  final bool hasFrame;
  final double height;
  const PtEventSnapshot({super.key, required this.eventId, required this.hasFrame, this.height = 180});

  @override
  State<PtEventSnapshot> createState() => _PtEventSnapshotState();
}

class _PtEventSnapshotState extends State<PtEventSnapshot> {
  Future<String?>? _future;

  @override
  void initState() {
    super.initState();
    if (widget.eventId.isNotEmpty) {
      _future = context.read<PeopleTrackingProvider>().fetchEventFrame(widget.eventId);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget box(Widget child) => ClipRRect(
          borderRadius: BorderRadius.circular(AppUi.rMd),
          child: Container(height: widget.height, width: double.infinity, color: const Color(0xFF0F172A), child: child),
        );
    const empty = Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.hide_image_outlined, color: Colors.white38, size: 28),
          SizedBox(height: 4),
          Text('No snapshot captured', style: TextStyle(color: Colors.white54, fontSize: 11)),
        ],
      ),
    );
    if (_future == null) return box(empty);
    return FutureBuilder<String?>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return box(const Center(
              child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white54))));
        }
        return box(PtFrameImage(frame: snap.data, fit: BoxFit.contain, placeholder: empty));
      },
    );
  }
}

/// IN / OUT direction chip.
Widget ptDirectionPill(String direction) {
  final isIn = direction == 'IN';
  return AppUi.pill(
    isIn ? 'IN' : 'OUT',
    isIn ? AppTheme.success : const Color(0xFFE11D48),
    icon: isIn ? Icons.login_rounded : Icons.logout_rounded,
  );
}

/// One row in the detections log.
class PtEventTile extends StatelessWidget {
  final PtEvent event;
  final VoidCallback onTap;
  const PtEventTile({super.key, required this.event, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final e = event;
    final accent = e.isEscalation ? AppTheme.error : (e.isVisitor ? AppTheme.warning : kPtAccent);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppUi.rLg),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: AppUi.md, vertical: 10),
          decoration: AppUi.card(context, accentBorder: e.isEscalation ? AppTheme.error.withValues(alpha: 0.5) : null),
          child: Row(
            children: [
              AppUi.avatar(null, e.name, radius: 18, color: accent),
              const SizedBox(width: AppUi.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(e.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: AppUi.tTitle, fontWeight: FontWeight.w800)),
                        ),
                        if (e.isVisitor) ...[const SizedBox(width: 6), AppUi.pill('VISITOR', AppTheme.warning)],
                        if (e.isEscalation) ...[const SizedBox(width: 6), AppUi.pill('ALERT', AppTheme.error, icon: Icons.shield_rounded)],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${e.cameraName}${e.location.isNotEmpty ? ' · ${e.location}' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: AppUi.tCaption, color: AppUi.textSecondary(context)),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppUi.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  ptDirectionPill(e.direction),
                  const SizedBox(height: 4),
                  Text(PtFmt.time(e.timestamp),
                      style: kPtMono.copyWith(fontSize: 11, fontWeight: FontWeight.w700, color: AppUi.textSecondary(context))),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Detail sheet for a single detection.
Future<void> showPtEventSheet(BuildContext context, PtEvent e) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppUi.surface(context),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppUi.rXl))),
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => ListView(
        controller: scroll,
        padding: AppUi.sheetPad,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(e.name, style: const TextStyle(fontSize: AppUi.tHeading, fontWeight: FontWeight.w800)),
              ),
              ptDirectionPill(e.direction),
            ],
          ),
          Text(
            '${e.isVisitor ? 'Visitor' : 'Employee'}${e.employeeId.isNotEmpty && !e.employeeId.startsWith('EMP-UNKNOWN') ? ' · ${e.employeeId}' : ''} · ${e.department}',
            style: TextStyle(fontSize: AppUi.tBody, color: AppUi.textSecondary(ctx)),
          ),
          const SizedBox(height: AppUi.md),
          PtEventSnapshot(eventId: e.id, hasFrame: e.hasFrame, height: 220),
          const SizedBox(height: AppUi.md),
          if (e.isEscalation)
            Container(
              margin: const EdgeInsets.only(bottom: AppUi.md),
              padding: AppUi.cardPad,
              decoration: BoxDecoration(
                color: AppTheme.errorLight,
                borderRadius: BorderRadius.circular(AppUi.rMd),
                border: Border.all(color: AppTheme.error.withValues(alpha: 0.35)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.gpp_maybe_rounded, color: AppTheme.error, size: 18),
                  const SizedBox(width: AppUi.sm),
                  Expanded(
                    child: Text(e.escalationReason ?? 'Security escalation raised for this sighting.',
                        style: const TextStyle(fontSize: AppUi.tBody, color: Color(0xFF991B1B), fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ),
          _kv(ctx, 'Time (IST)', PtFmt.dateTime(e.timestamp), mono: true),
          _kv(ctx, 'Camera', e.cameraName),
          if (e.location.isNotEmpty) _kv(ctx, 'Location', e.location),
          _kv(ctx, 'Match confidence', e.confidence > 0 ? '${e.confidence.toStringAsFixed(1)}%' : '—', mono: true),
          if (e.isVisitor) _kv(ctx, 'Visit pass', e.hasValidVisit ? 'Valid' : 'No active pass'),
          if (e.visitHostName != null) _kv(ctx, 'Host', e.visitHostName!),
          if (e.visitPurpose != null) _kv(ctx, 'Purpose', e.visitPurpose!),
        ],
      ),
    ),
  );
}

Widget _kv(BuildContext c, String k, String v, {bool mono = false}) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 130,
          child: Text(k, style: TextStyle(fontSize: AppUi.tBody, color: AppUi.textSecondary(c), fontWeight: FontWeight.w600)),
        ),
        Expanded(
          child: Text(
            v,
            style: (mono ? kPtMono : const TextStyle()).copyWith(fontSize: AppUi.tBody, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );
}

/// Movement timeline for one person on the selected day.
Future<void> showPtSubjectSheet(BuildContext context, PtPresenceRow row) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppUi.surface(context),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppUi.rXl))),
    builder: (ctx) => _PtSubjectSheet(row: row),
  );
}

class _PtSubjectSheet extends StatefulWidget {
  final PtPresenceRow row;
  const _PtSubjectSheet({required this.row});

  @override
  State<_PtSubjectSheet> createState() => _PtSubjectSheetState();
}

class _PtSubjectSheetState extends State<_PtSubjectSheet> {
  String? _expanded;

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    final s = r.subject;
    final sightings = s.sightings.reversed.toList(); // newest first
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => ListView(
        controller: scroll,
        padding: AppUi.sheetPad,
        children: [
          Row(
            children: [
              AppUi.avatar(s.registeredPhoto, s.name, radius: 24, color: s.isVisitor ? AppTheme.warning : kPtAccent),
              const SizedBox(width: AppUi.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.name, style: const TextStyle(fontSize: AppUi.tHeading, fontWeight: FontWeight.w800)),
                    Text(
                      '${s.isVisitor ? 'Visitor' : 'Employee'}${s.employeeId.isNotEmpty && s.employeeId != 'EMP-N/A' ? ' · ${s.employeeId}' : ''} · ${s.department}',
                      style: TextStyle(fontSize: AppUi.tCaption, color: AppUi.textSecondary(ctx)),
                    ),
                  ],
                ),
              ),
              AppUi.pill(r.isInside ? 'INSIDE' : 'EXITED', r.isInside ? AppTheme.success : const Color(0xFF64748B)),
            ],
          ),
          const SizedBox(height: AppUi.md),
          Row(
            children: [
              Expanded(child: _stat(ctx, 'First in', PtFmt.time(r.firstIn ?? r.firstSeen))),
              const SizedBox(width: AppUi.sm),
              Expanded(child: _stat(ctx, 'Last out', r.lastOut == null ? (r.isInside ? 'Inside' : '—') : PtFmt.time(r.lastOut))),
              const SizedBox(width: AppUi.sm),
              Expanded(
                child: _stat(ctx, r.isActiveSession ? 'On site (live)' : 'On site', PtFmt.duration(r.timeOnSite)),
              ),
            ],
          ),
          const SizedBox(height: AppUi.sm),
          Row(
            children: [
              Expanded(child: _stat(ctx, 'IN scans', '${r.inCount}')),
              const SizedBox(width: AppUi.sm),
              Expanded(child: _stat(ctx, 'OUT scans', '${r.outCount}')),
              const SizedBox(width: AppUi.sm),
              Expanded(child: _stat(ctx, 'Passes', '${r.passes}')),
            ],
          ),
          if (r.flag != PtPresenceFlag.balanced) ...[
            const SizedBox(height: AppUi.md),
            _flagBanner(r),
          ],
          const SizedBox(height: AppUi.lg),
          AppUi.sectionLabel(ctx, 'Movement timeline · ${sightings.length} sightings'),
          for (var i = 0; i < sightings.length; i++) _timelineRow(ctx, sightings[i], isLast: i == sightings.length - 1),
        ],
      ),
    );
  }

  Widget _stat(BuildContext c, String label, String value) => Container(
        padding: const EdgeInsets.symmetric(horizontal: AppUi.sm, vertical: AppUi.sm),
        decoration: AppUi.card(c),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 10, color: AppUi.textSecondary(c), fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(value, style: kPtMono.copyWith(fontSize: 13, fontWeight: FontWeight.w800)),
          ],
        ),
      );

  Widget _flagBanner(PtPresenceRow r) {
    final (String text, Color color) = switch (r.flag) {
      PtPresenceFlag.escalation => ('Visitor seen on camera without an active visit pass.', AppTheme.error),
      PtPresenceFlag.exitOnly => ('Exit recorded with no entry scan. Check the entry camera coverage.', AppTheme.warning),
      PtPresenceFlag.noExitRecorded => ('Entered but no exit was recorded on this day.', AppTheme.warning),
      PtPresenceFlag.balanced => ('', AppTheme.success),
    };
    return Container(
      padding: AppUi.cardPad,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppUi.rMd),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, color: color, size: 18),
          const SizedBox(width: AppUi.sm),
          Expanded(child: Text(text, style: TextStyle(fontSize: AppUi.tBody, color: color, fontWeight: FontWeight.w700))),
        ],
      ),
    );
  }

  Widget _timelineRow(BuildContext c, PtSighting s, {required bool isLast}) {
    final isIn = s.direction == 'IN';
    final color = isIn ? AppTheme.success : const Color(0xFFE11D48);
    final expanded = _expanded == s.eventId && s.eventId.isNotEmpty;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 22,
            child: Column(
              children: [
                const SizedBox(height: 14),
                Container(width: 10, height: 10, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                if (!isLast) Expanded(child: Container(width: 2, color: AppUi.border(c))),
              ],
            ),
          ),
          const SizedBox(width: AppUi.sm),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(AppUi.rMd),
              onTap: s.hasFrame ? () => setState(() => _expanded = expanded ? null : s.eventId) : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(PtFmt.timeSec(s.timestamp), style: kPtMono.copyWith(fontSize: 12.5, fontWeight: FontWeight.w800)),
                        const SizedBox(width: AppUi.sm),
                        ptDirectionPill(s.direction),
                        const Spacer(),
                        if (s.hasFrame)
                          Icon(expanded ? Icons.expand_less_rounded : Icons.photo_camera_outlined,
                              size: 16, color: AppUi.textSecondary(c)),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${s.cameraName}${s.location.isNotEmpty ? ' · ${s.location}' : ''}'
                      '${s.confidence > 0 ? ' · ${s.confidence.toStringAsFixed(0)}%' : ''}',
                      style: TextStyle(fontSize: AppUi.tCaption, color: AppUi.textSecondary(c)),
                    ),
                    if (expanded) ...[
                      const SizedBox(height: AppUi.sm),
                      PtEventSnapshot(eventId: s.eventId, hasFrame: s.hasFrame, height: 160),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

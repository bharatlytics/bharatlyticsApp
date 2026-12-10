import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../providers/people_tracking_provider.dart';
import '../pt_ui.dart';
import '../widgets/pt_common.dart';
import '../widgets/pt_detection_widgets.dart';

/// Module home: live headcount, camera health, hourly footfall and activity.
class PtOverviewSection extends StatelessWidget {
  const PtOverviewSection({super.key});

  @override
  Widget build(BuildContext context) {
    final pt = context.watch<PeopleTrackingProvider>();
    final cs = pt.cameraStats;
    final s = pt.summary;
    final recent = pt.events.take(8).toList();
    final dayLabel = PtFmt.dayLabel(pt.reportDate, pt.todayIst);

    return RefreshIndicator(
      onRefresh: () => pt.refreshAll(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(AppUi.md, AppUi.md, AppUi.md, AppUi.xxl),
        children: [
          if (cs.hasEscalation) _escalation(context, pt),
          if (pt.reportError != null) PtErrorBanner(message: pt.reportError!, onRetry: () => pt.fetchReport()),

          AppUi.sectionLabel(context, 'Headcount · $dayLabel'),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: AppUi.sm,
            crossAxisSpacing: AppUi.sm,
            childAspectRatio: 1.7,
            children: [
              PtKpiTile(
                label: pt.isReportToday ? 'On premises now' : 'Inside at day end',
                value: '${s.inside}',
                icon: Icons.sensor_occupied_rounded,
                color: AppTheme.success,
                caption: '${s.exited} exited',
                onTap: () => pt.setActiveSection('presence'),
              ),
              PtKpiTile(
                label: 'People seen',
                value: '${s.totalPeople}',
                icon: Icons.groups_rounded,
                color: kPtAccent,
                caption: '${s.employees} employees · ${s.visitors} visitors',
                onTap: () => pt.setActiveSection('presence'),
              ),
              PtKpiTile(
                label: 'IN / OUT scans',
                value: '${s.totalIn} / ${s.totalOut}',
                icon: Icons.compare_arrows_rounded,
                color: AppTheme.primary,
                caption: 'Avg on site ${PtFmt.duration(s.avgTimeOnSite)}',
                onTap: () => pt.setActiveSection('events'),
              ),
              PtKpiTile(
                label: 'Security flags',
                value: '${s.escalations + s.anomalies}',
                icon: Icons.gpp_maybe_rounded,
                color: (s.escalations > 0) ? AppTheme.error : AppTheme.warning,
                caption: '${s.escalations} visitor alerts · ${s.anomalies} anomalies',
                onTap: () => pt.setActiveSection('presence'),
              ),
            ],
          ),
          const SizedBox(height: AppUi.lg),

          AppUi.sectionLabel(context, 'Camera health'),
          Container(
            padding: AppUi.cardPad,
            decoration: AppUi.card(context),
            child: Row(
              children: [
                _health(context, 'Total', cs.total, const Color(0xFF64748B)),
                _health(context, 'Live', cs.online, AppTheme.success),
                _health(context, 'Offline', cs.offline, AppTheme.error),
                _health(context, 'Auth fail', cs.authFailureCount, AppTheme.warning),
                TextButton(
                  onPressed: () => pt.setActiveSection('cameras'),
                  child: const Text('Open wall'),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppUi.lg),

          AppUi.sectionLabel(context, 'Hourly footfall (IST)'),
          Container(
            padding: AppUi.cardPad,
            decoration: AppUi.card(context),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    ptLegend(context, AppTheme.success, 'IN'),
                    const SizedBox(width: AppUi.sm),
                    ptLegend(context, const Color(0xFFE11D48), 'OUT'),
                  ],
                ),
                if (pt.reportLoading && pt.presence.isEmpty)
                  const SizedBox(height: 150, child: Center(child: CircularProgressIndicator()))
                else
                  PtHourlyChart(summary: s),
              ],
            ),
          ),
          const SizedBox(height: AppUi.lg),

          Row(
            children: [
              Expanded(child: AppUi.sectionLabel(context, 'Latest detections')),
              if (recent.isNotEmpty)
                TextButton(onPressed: () => pt.setActiveSection('events'), child: const Text('View all')),
            ],
          ),
          if (pt.eventsLoading && recent.isEmpty)
            const Padding(padding: EdgeInsets.all(AppUi.lg), child: Center(child: CircularProgressIndicator()))
          else if (recent.isEmpty)
            Container(
              padding: AppUi.cardPad,
              decoration: AppUi.card(context),
              child: Text('No face-recognition detections for ${dayLabel.toLowerCase()}.',
                  style: TextStyle(fontSize: AppUi.tBody, color: AppUi.textSecondary(context))),
            )
          else
            ...recent.map((e) => Padding(
                  padding: const EdgeInsets.only(bottom: AppUi.sm),
                  child: PtEventTile(event: e, onTap: () => showPtEventSheet(context, e)),
                )),
        ],
      ),
    );
  }

  Widget _health(BuildContext c, String label, int v, Color color) => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$v', style: kPtMono.copyWith(fontSize: 18, fontWeight: FontWeight.w900, color: color)),
            Text(label, style: TextStyle(fontSize: 10, color: AppUi.textMuted(c), fontWeight: FontWeight.w700)),
          ],
        ),
      );

  Widget _escalation(BuildContext context, PeopleTrackingProvider pt) {
    final cs = pt.cameraStats;
    final critical = cs.escalationSeverity == 'CRITICAL';
    final color = critical ? AppTheme.error : AppTheme.warning;
    return Container(
      margin: const EdgeInsets.only(bottom: AppUi.md),
      padding: AppUi.cardPad,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppUi.rLg),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(critical ? Icons.gpp_bad_rounded : Icons.warning_amber_rounded, color: color, size: 20),
              const SizedBox(width: AppUi.sm),
              Expanded(
                child: Text(
                  critical ? 'CRITICAL: ALL CCTV FEEDS DOWN' : 'CCTV STREAM OUTAGE · ${cs.offline} of ${cs.total} offline',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: color),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppUi.sm),
          ...cs.offlineCameras.take(3).map((o) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '• ${o.name}${o.location.isNotEmpty ? ' (${o.location})' : ''} — ${o.reason}'
                  '${o.downtimeSec > 0 ? ' · ${PtFmt.seconds(o.downtimeSec)}' : ''}',
                  style: TextStyle(fontSize: AppUi.tCaption, color: AppUi.textSecondary(context)),
                ),
              )),
          if (cs.offlineCameras.length > 3)
            Text('+${cs.offlineCameras.length - 3} more',
                style: TextStyle(fontSize: AppUi.tCaption, color: AppUi.textMuted(context))),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () {
                pt.setCameraFilter('offline');
                pt.setActiveSection('cameras');
              },
              icon: const Icon(Icons.videocam_off_rounded, size: 16),
              label: const Text('Review offline feeds'),
            ),
          ),
        ],
      ),
    );
  }
}

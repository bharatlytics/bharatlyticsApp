import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../models/people_tracking_models.dart';
import '../../../../providers/people_tracking_provider.dart';
import '../pt_ui.dart';
import '../widgets/pt_common.dart';
import '../widgets/pt_detection_widgets.dart';

/// Daily In/Out report: first in, last out and time on site per person.
class PtPresenceSection extends StatefulWidget {
  const PtPresenceSection({super.key});

  @override
  State<PtPresenceSection> createState() => _PtPresenceSectionState();
}

class _PtPresenceSectionState extends State<PtPresenceSection> {
  String _filter = 'all';
  String _query = '';

  bool _matches(PtPresenceRow r) {
    switch (_filter) {
      case 'inside':
        if (!r.isInside) return false;
        break;
      case 'exited':
        if (r.isInside) return false;
        break;
      case 'employees':
        if (r.subject.isVisitor) return false;
        break;
      case 'visitors':
        if (!r.subject.isVisitor) return false;
        break;
      case 'flags':
        if (r.flag == PtPresenceFlag.balanced) return false;
        break;
    }
    if (_query.isEmpty) return true;
    final q = _query.toLowerCase();
    return r.subject.name.toLowerCase().contains(q) ||
        r.subject.employeeId.toLowerCase().contains(q) ||
        r.subject.department.toLowerCase().contains(q);
  }

  @override
  Widget build(BuildContext context) {
    final pt = context.watch<PeopleTrackingProvider>();
    final s = pt.summary;
    final rows = pt.presence.where(_matches).toList();

    return RefreshIndicator(
      onRefresh: () => pt.fetchReport(),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(AppUi.md, AppUi.md, AppUi.md, 0),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                const PtDateBar(),
                const SizedBox(height: AppUi.md),
                if (pt.reportError != null) PtErrorBanner(message: pt.reportError!, onRetry: () => pt.fetchReport()),
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: AppUi.sm,
                  crossAxisSpacing: AppUi.sm,
                  childAspectRatio: 1.7,
                  children: [
                    PtKpiTile(
                      label: pt.isReportToday ? 'On premises now' : 'Still inside at day end',
                      value: '${s.inside}',
                      icon: Icons.login_rounded,
                      color: AppTheme.success,
                      caption: 'Latest scan was IN',
                      onTap: () => setState(() => _filter = 'inside'),
                    ),
                    PtKpiTile(
                      label: 'Exited',
                      value: '${s.exited}',
                      icon: Icons.logout_rounded,
                      color: const Color(0xFFE11D48),
                      caption: 'Latest scan was OUT',
                      onTap: () => setState(() => _filter = 'exited'),
                    ),
                    PtKpiTile(
                      label: 'People seen',
                      value: '${s.totalPeople}',
                      icon: Icons.groups_rounded,
                      color: kPtAccent,
                      caption: '${s.employees} employees · ${s.visitors} visitors',
                      onTap: () => setState(() => _filter = 'all'),
                    ),
                    PtKpiTile(
                      label: 'Avg time on site',
                      value: PtFmt.duration(s.avgTimeOnSite),
                      icon: Icons.timelapse_rounded,
                      color: AppTheme.primary,
                      caption: '${s.totalIn} IN · ${s.totalOut} OUT scans',
                    ),
                  ],
                ),
                const SizedBox(height: AppUi.md),
                Container(
                  padding: AppUi.cardPad,
                  decoration: AppUi.card(context),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Text('Hourly footfall', style: TextStyle(fontSize: AppUi.tTitle, fontWeight: FontWeight.w800)),
                          const Spacer(),
                          ptLegend(context, AppTheme.success, 'IN'),
                          const SizedBox(width: AppUi.sm),
                          ptLegend(context, const Color(0xFFE11D48), 'OUT'),
                        ],
                      ),
                      const SizedBox(height: AppUi.sm),
                      if (pt.reportLoading && pt.presence.isEmpty)
                        const SizedBox(height: 150, child: Center(child: CircularProgressIndicator()))
                      else
                        PtHourlyChart(summary: s),
                    ],
                  ),
                ),
                const SizedBox(height: AppUi.md),
                TextField(
                  onChanged: (v) => setState(() => _query = v.trim()),
                  decoration: InputDecoration(
                    hintText: 'Search name, ID or department',
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    isDense: true,
                    filled: true,
                    fillColor: AppUi.surface(context),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(AppUi.rLg)),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppUi.rLg),
                      borderSide: BorderSide(color: AppUi.border(context)),
                    ),
                  ),
                ),
                const SizedBox(height: AppUi.sm),
                PtFilterChips(
                  options: {
                    'all': 'All (${s.totalPeople})',
                    'inside': 'Inside (${s.inside})',
                    'exited': 'Exited (${s.exited})',
                    'employees': 'Employees (${s.employees})',
                    'visitors': 'Visitors (${s.visitors})',
                    'flags': 'Flags (${s.anomalies + s.escalations})',
                  },
                  selected: _filter,
                  onSelected: (v) => setState(() => _filter = v),
                ),
                const SizedBox(height: AppUi.sm),
              ]),
            ),
          ),
          if (pt.reportLoading && pt.presence.isEmpty)
            const SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator()))
          else if (rows.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: AppUi.emptyState(
                icon: Icons.person_search_outlined,
                color: kPtAccent,
                title: pt.presence.isEmpty ? 'No movement recorded' : 'Nobody matches',
                subtitle: pt.presence.isEmpty
                    ? 'No face-recognition scans for ${PtFmt.dayLabel(pt.reportDate, pt.todayIst).toLowerCase()}.'
                    : 'Try another filter or search.',
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(AppUi.md, 0, AppUi.md, AppUi.xxl),
              sliver: SliverList.separated(
                itemCount: rows.length,
                separatorBuilder: (_, __) => const SizedBox(height: AppUi.sm),
                itemBuilder: (ctx, i) => _PresenceTile(row: rows[i]),
              ),
            ),
        ],
      ),
    );
  }
}

class _PresenceTile extends StatelessWidget {
  final PtPresenceRow row;
  const _PresenceTile({required this.row});

  @override
  Widget build(BuildContext context) {
    final r = row;
    final s = r.subject;
    final statusColor = r.isInside ? AppTheme.success : const Color(0xFF64748B);
    final flagged = r.flag != PtPresenceFlag.balanced;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppUi.rLg),
        onTap: () => showPtSubjectSheet(context, r),
        child: Container(
          padding: const EdgeInsets.all(AppUi.md),
          decoration: AppUi.card(
            context,
            accentBorder: r.flag == PtPresenceFlag.escalation ? AppTheme.error.withValues(alpha: 0.5) : null,
          ),
          child: Column(
            children: [
              Row(
                children: [
                  AppUi.avatar(s.registeredPhoto, s.name, radius: 18, color: s.isVisitor ? AppTheme.warning : kPtAccent),
                  const SizedBox(width: AppUi.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(s.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: AppUi.tTitle, fontWeight: FontWeight.w800)),
                            ),
                            if (s.isVisitor) ...[const SizedBox(width: 6), AppUi.pill('VISITOR', AppTheme.warning)],
                          ],
                        ),
                        Text(
                          s.department,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: AppUi.tCaption, color: AppUi.textSecondary(context)),
                        ),
                      ],
                    ),
                  ),
                  AppUi.pill(r.isInside ? 'INSIDE' : 'EXITED', statusColor,
                      icon: r.isInside ? Icons.circle : Icons.logout_rounded),
                ],
              ),
              const SizedBox(height: AppUi.sm),
              Row(
                children: [
                  _cell(context, 'First in', PtFmt.time(r.firstIn ?? r.firstSeen)),
                  _cell(context, 'Last out', r.lastOut == null ? '—' : PtFmt.time(r.lastOut)),
                  _cell(context, r.isActiveSession ? 'On site · live' : 'On site', PtFmt.duration(r.timeOnSite)),
                  _cell(context, 'Scans', '${r.inCount}↓ ${r.outCount}↑'),
                ],
              ),
              if (flagged) ...[
                const SizedBox(height: AppUi.sm),
                Align(
                  alignment: Alignment.centerLeft,
                  child: AppUi.pill(
                    switch (r.flag) {
                      PtPresenceFlag.escalation => 'NO VISIT PASS',
                      PtPresenceFlag.exitOnly => 'EXIT WITHOUT ENTRY',
                      PtPresenceFlag.noExitRecorded => 'NO EXIT RECORDED',
                      PtPresenceFlag.balanced => '',
                    },
                    r.flag == PtPresenceFlag.escalation ? AppTheme.error : AppTheme.warning,
                    icon: Icons.flag_rounded,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _cell(BuildContext c, String label, String value) => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 9.5, color: AppUi.textMuted(c), fontWeight: FontWeight.w700)),
            const SizedBox(height: 1),
            Text(value, style: kPtMono.copyWith(fontSize: 12, fontWeight: FontWeight.w800)),
          ],
        ),
      );
}

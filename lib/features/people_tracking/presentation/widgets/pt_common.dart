import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../models/people_tracking_models.dart';
import '../../../../providers/people_tracking_provider.dart';
import '../pt_ui.dart';

/// Day selector (IST) shared by the In/Out report and the detections log.
class PtDateBar extends StatelessWidget {
  const PtDateBar({super.key});

  @override
  Widget build(BuildContext context) {
    final pt = context.watch<PeopleTrackingProvider>();
    final day = pt.reportDate;
    final today = pt.todayIst;
    final canGoNext = day.isBefore(today);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: AppUi.card(context),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Previous day',
            icon: const Icon(Icons.chevron_left_rounded),
            onPressed: () => pt.setReportDate(day.subtract(const Duration(days: 1))),
          ),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(AppUi.rSm),
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: day,
                  firstDate: today.subtract(const Duration(days: 365)),
                  lastDate: today,
                );
                if (picked != null) pt.setReportDate(picked);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppUi.sm),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.calendar_today_rounded, size: 14, color: kPtAccent),
                    const SizedBox(width: 6),
                    Text(PtFmt.dayLabel(day, today),
                        style: const TextStyle(fontSize: AppUi.tTitle, fontWeight: FontWeight.w800)),
                    const SizedBox(width: 6),
                    Text('IST', style: TextStyle(fontSize: 10, color: AppUi.textMuted(context), fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Next day',
            icon: const Icon(Icons.chevron_right_rounded),
            onPressed: canGoNext ? () => pt.setReportDate(day.add(const Duration(days: 1))) : null,
          ),
        ],
      ),
    );
  }
}

/// Horizontal single-select filter chips.
class PtFilterChips extends StatelessWidget {
  final Map<String, String> options; // value → label
  final String selected;
  final ValueChanged<String> onSelected;
  const PtFilterChips({super.key, required this.options, required this.selected, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 36,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: options.entries.map((e) {
          final sel = e.key == selected;
          return Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              label: Text(e.value),
              selected: sel,
              onSelected: (_) => onSelected(e.key),
              labelStyle: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: sel ? Colors.white : AppUi.textSecondary(context),
              ),
              selectedColor: kPtAccent,
              backgroundColor: AppUi.surface(context),
              side: BorderSide(color: sel ? kPtAccent : AppUi.border(context)),
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
            ),
          );
        }).toList(),
      ),
    );
  }
}

/// Hourly IN / OUT bar chart (IST hours).
class PtHourlyChart extends StatelessWidget {
  final PtPresenceSummary summary;
  const PtHourlyChart({super.key, required this.summary});

  @override
  Widget build(BuildContext context) {
    final ins = summary.hourlyIn;
    final outs = summary.hourlyOut;
    if (ins.length != 24 || outs.length != 24) return const SizedBox.shrink();

    // Trim to the active window so the bars stay readable on a phone.
    var first = 0, last = 23;
    while (first < 23 && ins[first] == 0 && outs[first] == 0) {
      first++;
    }
    while (last > first && ins[last] == 0 && outs[last] == 0) {
      last--;
    }
    if (ins[first] == 0 && outs[first] == 0) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppUi.lg),
        child: Center(
          child: Text('No movement recorded for this day.',
              style: TextStyle(fontSize: AppUi.tBody, color: AppUi.textSecondary(context))),
        ),
      );
    }
    first = (first - 1).clamp(0, 23);
    last = (last + 1).clamp(0, 23);
    final maxY = [for (var h = first; h <= last; h++) ins[h] > outs[h] ? ins[h] : outs[h]]
        .reduce((a, b) => a > b ? a : b)
        .toDouble();
    final span = last - first + 1;
    final barW = span > 14 ? 3.5 : 6.0;

    return SizedBox(
      height: 150,
      child: BarChart(
        BarChartData(
          maxY: maxY <= 0 ? 1 : maxY * 1.15,
          alignment: BarChartAlignment.spaceAround,
          gridData: const FlGridData(show: false),
          borderData: FlBorderData(show: false),
          barTouchData: BarTouchData(enabled: false),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 26,
                getTitlesWidget: (v, meta) {
                  if (v != meta.max && v != 0 && v != (meta.max / 2).roundToDouble()) return const SizedBox.shrink();
                  return Text(v.toInt().toString(), style: TextStyle(fontSize: 9, color: AppUi.textMuted(context)));
                },
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 18,
                getTitlesWidget: (v, meta) {
                  final h = v.toInt();
                  final step = span > 12 ? 3 : (span > 6 ? 2 : 1);
                  if ((h - first) % step != 0) return const SizedBox.shrink();
                  final label = h == 0 ? '12a' : (h < 12 ? '${h}a' : (h == 12 ? '12p' : '${h - 12}p'));
                  return Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(label, style: TextStyle(fontSize: 9, color: AppUi.textMuted(context))),
                  );
                },
              ),
            ),
          ),
          barGroups: [
            for (var h = first; h <= last; h++)
              BarChartGroupData(
                x: h,
                barsSpace: 2,
                barRods: [
                  BarChartRodData(toY: ins[h].toDouble(), color: AppTheme.success, width: barW, borderRadius: BorderRadius.circular(2)),
                  BarChartRodData(toY: outs[h].toDouble(), color: const Color(0xFFE11D48), width: barW, borderRadius: BorderRadius.circular(2)),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Legend dot + label.
Widget ptLegend(BuildContext c, Color color, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(fontSize: 10.5, color: AppUi.textSecondary(c), fontWeight: FontWeight.w700)),
      ],
    );

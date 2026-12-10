import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../models/people_tracking_models.dart';
import '../../../../providers/people_tracking_provider.dart';
import '../pt_ui.dart';

/// Zone-wise in/out and occupancy (server-computed, rolling 24h).
class PtZonesSection extends StatelessWidget {
  const PtZonesSection({super.key});

  @override
  Widget build(BuildContext context) {
    final pt = context.watch<PeopleTrackingProvider>();
    final zones = pt.zones;

    return RefreshIndicator(
      onRefresh: () => pt.fetchZones(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(AppUi.md, AppUi.md, AppUi.md, AppUi.xxl),
        children: [
          if (pt.zonesError != null) PtErrorBanner(message: pt.zonesError!, onRetry: () => pt.fetchZones()),
          Text('Rolling last 24 hours · zones are configured on the web platform',
              style: TextStyle(fontSize: 10.5, color: AppUi.textMuted(context), fontWeight: FontWeight.w600)),
          const SizedBox(height: AppUi.sm),
          if (pt.zonesLoading && zones.isEmpty)
            const Padding(padding: EdgeInsets.all(AppUi.xxl), child: Center(child: CircularProgressIndicator()))
          else if (zones.isEmpty)
            SizedBox(
              height: 360,
              child: AppUi.emptyState(
                icon: Icons.layers_clear_outlined,
                color: kPtAccent,
                title: 'No zones defined',
                subtitle: 'Create areas and place cameras in People Tracking → Zones on the web platform.',
              ),
            )
          else
            ...zones.map((z) => Padding(padding: const EdgeInsets.only(bottom: AppUi.sm), child: _ZoneCard(zone: z))),
        ],
      ),
    );
  }
}

class _ZoneCard extends StatelessWidget {
  final PtZone zone;
  const _ZoneCard({required this.zone});

  Color get _typeColor {
    switch (zone.type) {
      case 'restricted':
      case 'hazardous':
        return AppTheme.error;
      case 'entry_exit':
      case 'perimeter':
        return kPtAccent;
      case 'staff':
        return AppTheme.primary;
      default:
        return const Color(0xFF64748B);
    }
  }

  @override
  Widget build(BuildContext context) {
    final z = zone;
    final load = z.loadPct;
    final loadColor = load > 85 ? AppTheme.error : (load > 70 ? AppTheme.warning : AppTheme.success);
    return Container(
      padding: AppUi.cardPad,
      decoration: AppUi.card(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(z.name, style: const TextStyle(fontSize: AppUi.tTitle, fontWeight: FontWeight.w800)),
              ),
              AppUi.pill(z.type.replaceAll('_', ' ').toUpperCase(), _typeColor),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            'Level ${z.level} · ${z.cameraCount} camera${z.cameraCount == 1 ? '' : 's'} placed',
            style: TextStyle(fontSize: AppUi.tCaption, color: AppUi.textSecondary(context)),
          ),
          const SizedBox(height: AppUi.md),
          Row(
            children: [
              _metric(context, 'IN', '${z.inCount}', AppTheme.success),
              _metric(context, 'OUT', '${z.outCount}', const Color(0xFFE11D48)),
              _metric(context, 'Inside', '${z.currentOccupancy}', kPtAccent),
              _metric(context, 'Capacity', z.maxOccupancy > 0 ? '${z.maxOccupancy}' : '—', const Color(0xFF64748B)),
            ],
          ),
          if (z.maxOccupancy > 0) ...[
            const SizedBox(height: AppUi.sm),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: load / 100,
                minHeight: 6,
                backgroundColor: AppUi.border(context),
                valueColor: AlwaysStoppedAnimation(loadColor),
              ),
            ),
            const SizedBox(height: 2),
            Text('${load.toStringAsFixed(0)}% of capacity',
                style: kPtMono.copyWith(fontSize: 10, color: loadColor, fontWeight: FontWeight.w700)),
          ],
        ],
      ),
    );
  }

  Widget _metric(BuildContext c, String label, String value, Color color) => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 9.5, color: AppUi.textMuted(c), fontWeight: FontWeight.w800)),
            Text(value, style: kPtMono.copyWith(fontSize: 16, fontWeight: FontWeight.w900, color: color)),
          ],
        ),
      );
}

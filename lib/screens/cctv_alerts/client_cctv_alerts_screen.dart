import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/cctv_alert_provider.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/status_pill.dart';

class ClientCctvAlertsScreen extends StatelessWidget {
  const ClientCctvAlertsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cctv = context.watch<CctvAlertProvider>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Smart CCTV & Safety Alerts'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () => cctv.fetchAlerts(),
          ),
        ],
      ),
      body: Column(
        children: [
          // Severity filter tabs
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                _buildSeverityChip(context, 'All Alerts', 'all', cctv.selectedSeverity),
                const SizedBox(width: 8),
                _buildSeverityChip(context, 'Critical Only (${cctv.criticalCount})', 'critical', cctv.selectedSeverity),
                const SizedBox(width: 8),
                _buildSeverityChip(context, 'Warnings', 'warning', cctv.selectedSeverity),
              ],
            ),
          ),
          Expanded(
            child: cctv.isLoading
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: cctv.alerts.length,
                    itemBuilder: (context, index) {
                      final a = cctv.alerts[index];
                      return GlassCard(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    a.title,
                                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                                  ),
                                ),
                                StatusPill(
                                  label: a.severity.toUpperCase(),
                                  status: a.severity,
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${a.cameraName} • ${a.location}',
                              style: const TextStyle(fontSize: 12, color: AppTheme.textSecondaryLight),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Time: ${DateFormat("hh:mm a, MMM d").format(a.timestamp)}',
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                ),
                                if (a.confidence != null)
                                  Text(
                                    'Confidence: ${(a.confidence! * 100).toInt()}%',
                                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.primary),
                                  ),
                              ],
                            ),
                            if (!a.isAcknowledged) ...[
                              const SizedBox(height: 10),
                              ElevatedButton(
                                onPressed: () => cctv.acknowledgeAlert(a.id, 'Plant Security Lead'),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTheme.primary,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                  elevation: 0,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                ),
                                child: const Text('Acknowledge & Triage', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                              ),
                            ] else ...[
                              const SizedBox(height: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF0FDF4),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  '✅ Acknowledged by ${a.acknowledgedBy ?? "Guard"}',
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF15803D), fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildSeverityChip(BuildContext context, String label, String key, String activeKey) {
    final isActive = key == activeKey;
    return GestureDetector(
      onTap: () => context.read<CctvAlertProvider>().setSeverityFilter(key),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isActive ? AppTheme.slateDark : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: isActive ? AppTheme.slateDark : const Color(0xFFE2E8F0)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: isActive ? Colors.white : const Color(0xFF64748B),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/vms_provider.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/status_pill.dart';

class ClientVmsScreen extends StatelessWidget {
  const ClientVmsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final vms = context.watch<VmsProvider>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Visitor Management & Passes'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () => vms.fetchVisitors(),
          ),
        ],
      ),
      body: Column(
        children: [
          // Filter Tabs
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                _buildFilterChip(context, 'All Visitors', 'all', vms.activeFilter),
                const SizedBox(width: 8),
                _buildFilterChip(context, 'Checked In (${vms.totalCheckedIn})', 'checked_in', vms.activeFilter),
                const SizedBox(width: 8),
                _buildFilterChip(context, 'Pre-Registered (${vms.totalPreRegistered})', 'pre_registered', vms.activeFilter),
                const SizedBox(width: 8),
                _buildFilterChip(context, 'Overstay (${vms.totalOverstay})', 'overstay', vms.activeFilter),
              ],
            ),
          ),
          Expanded(
            child: vms.isLoading
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: vms.visitors.length,
                    itemBuilder: (context, index) {
                      final v = vms.visitors[index];
                      return GlassCard(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  v.fullName,
                                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                                ),
                                StatusPill(label: v.status.toUpperCase(), status: v.status),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${v.companyName} • Host: ${v.hostName}',
                              style: const TextStyle(fontSize: 12, color: AppTheme.textSecondaryLight),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Purpose: ${v.purpose}',
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w500),
                            ),
                            if (v.status == 'checked_in') ...[
                              const SizedBox(height: 8),
                              ElevatedButton(
                                onPressed: () => vms.checkOutVisitor(v.id),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFFFEF2F2),
                                  foregroundColor: AppTheme.error,
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                ),
                                child: const Text('Check Out Visitor', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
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

  Widget _buildFilterChip(BuildContext context, String label, String key, String activeKey) {
    final isActive = key == activeKey;
    return GestureDetector(
      onTap: () => context.read<VmsProvider>().setFilter(key),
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

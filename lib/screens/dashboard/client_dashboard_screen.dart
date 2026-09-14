import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../models/facility_overview_model.dart';
import '../../providers/attendance_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/cctv_alert_provider.dart';
import '../../providers/vms_provider.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/metric_card.dart';
import '../../widgets/status_pill.dart';
import '../vms/client_vms_screen.dart';

class ClientDashboardScreen extends StatefulWidget {
  const ClientDashboardScreen({super.key});

  @override
  State<ClientDashboardScreen> createState() => _ClientDashboardScreenState();
}

class _ClientDashboardScreenState extends State<ClientDashboardScreen> {
  final FacilityOverviewModel _overview = FacilityOverviewModel.sample();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<VmsProvider>().fetchVisitors();
      context.read<CctvAlertProvider>().fetchAlerts();
      context.read<AttendanceProvider>().fetchAttendance();
    });
  }

  void _showQuickScanModal() {
    final codeController = TextEditingController();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Gate Pass Quick Check-In',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Scan QR badge or enter Visitor Pass Code for fast gate entry/exit verification.',
                style: TextStyle(fontSize: 13, color: AppTheme.textSecondaryLight),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: codeController,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: 'Pass Code / QR Token',
                  prefixIcon: const Icon(Icons.qr_code_scanner, color: AppTheme.primary),
                  hintText: 'e.g. QR_98231 or PASS-108',
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.arrow_forward, color: AppTheme.primary),
                    onPressed: () async {
                      final val = codeController.text.trim();
                      if (val.isNotEmpty) {
                        Navigator.pop(ctx);
                        final success = await context.read<VmsProvider>().checkInVisitor(val);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(success ? 'Visitor successfully checked in!' : 'Pass code not found or already checked in.'),
                              backgroundColor: success ? AppTheme.success : AppTheme.error,
                            ),
                          );
                        }
                      }
                    },
                  ),
                ),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: () async {
                  final val = codeController.text.trim();
                  Navigator.pop(ctx);
                  if (val.isNotEmpty) {
                    await context.read<VmsProvider>().checkInVisitor(val);
                  }
                },
                icon: const Icon(Icons.check_circle_outline, size: 18),
                label: const Text('Verify & Check In Visitor'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final vms = context.watch<VmsProvider>();
    final cctv = context.watch<CctvAlertProvider>();
    final attendance = context.watch<AttendanceProvider>();

    final user = auth.user;
    final nowFormatted = DateFormat('EEEE, MMM d').format(DateTime.now());

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              user?.companyName ?? 'Huber+Suhner Operations',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            Text(
              _overview.facilityName,
              style: const TextStyle(fontSize: 11, color: AppTheme.textSecondaryLight, fontWeight: FontWeight.w500),
            ),
          ],
        ),
        actions: [
          Container(
            margin: const EdgeInsets.only(right: 12),
            child: const StatusPill(label: 'Plant Live', status: 'operational'),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await Future.wait([
            vms.fetchVisitors(),
            cctv.fetchAlerts(),
            attendance.fetchAttendance(),
          ]);
        },
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          children: [
            // Welcome & Date Header
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Hello, ${user?.name ?? "Ops Lead"} 👋',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppTheme.slateDark),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      nowFormatted,
                      style: const TextStyle(fontSize: 12, color: AppTheme.textSecondaryLight, fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
                ElevatedButton.icon(
                  onPressed: _showQuickScanModal,
                  icon: const Icon(Icons.qr_code_scanner, size: 16),
                  label: const Text('Gate Pass Scan', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.slateDark,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Overstay Alert Warning Banner if any
            if (vms.totalOverstay > 0) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFECACA)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.warning_amber_rounded, color: AppTheme.error, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '⚠️ ${vms.totalOverstay} Visitor Overstay Warning',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: AppTheme.error),
                          ),
                          const SizedBox(height: 2),
                          const Text(
                            'Visitors exceeded scheduled pass duration at Workshop / Server Bay.',
                            style: TextStyle(fontSize: 11, color: Color(0xFF991B1B)),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        vms.setFilter('overstay');
                        Navigator.push(context, MaterialPageRoute(builder: (_) => const ClientVmsScreen()));
                      },
                      child: const Text('Review', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.error)),
                    ),
                  ],
                ),
              ),
            ],

            // 4 Executive Client KPI Cards
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: 1.5,
              children: [
                MetricCard(
                  title: 'Active Visitors',
                  value: '${vms.totalCheckedIn > 0 ? vms.totalCheckedIn : _overview.activeVisitors}',
                  subtitle: '${vms.totalPreRegistered} expected today',
                  icon: Icons.people_outline,
                  iconColor: const Color(0xFF0EA5E9),
                ),
                MetricCard(
                  title: 'Staff On-Premise',
                  value: '${_overview.totalEmployeesPresent}',
                  subtitle: 'Turnstile verified',
                  icon: Icons.badge_outlined,
                  iconColor: const Color(0xFF10B981),
                ),
                MetricCard(
                  title: 'Safety AI Alerts',
                  value: '${cctv.totalUnacknowledged}',
                  subtitle: cctv.criticalCount > 0 ? '${cctv.criticalCount} Critical action req.' : 'Normal perimeter',
                  icon: Icons.crisis_alert_outlined,
                  iconColor: cctv.totalUnacknowledged > 0 ? AppTheme.error : AppTheme.primary,
                  accentColor: cctv.totalUnacknowledged > 0 ? AppTheme.error : null,
                ),
                MetricCard(
                  title: 'Optical Stream Health',
                  value: '${_overview.cameraHealthPct.toInt()}%',
                  subtitle: '${_overview.totalCamerasOnline}/${_overview.totalCameras} cameras streaming',
                  icon: Icons.videocam_outlined,
                  iconColor: const Color(0xFF8B5CF6),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Employee Self-Service Attendance Punch Banner
            GlassCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: attendance.isClockedIn ? const Color(0xFFECFDF5) : const Color(0xFFEEF2FF),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      attendance.isClockedIn ? Icons.timer_outlined : Icons.touch_app_outlined,
                      color: attendance.isClockedIn ? AppTheme.success : AppTheme.primary,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          attendance.isClockedIn ? 'Clocked In (Active Shift)' : 'Mobile Attendance Check-In',
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          attendance.isClockedIn
                              ? 'Logged at ${DateFormat("hh:mm a").format(attendance.todayAttendance!.clockIn!)} • Main Gate'
                              : 'Geofenced GPS location verified',
                          style: const TextStyle(fontSize: 11, color: AppTheme.textSecondaryLight),
                        ),
                      ],
                    ),
                  ),
                  ElevatedButton(
                    onPressed: () {
                      if (attendance.isClockedIn) {
                        attendance.clockOut();
                      } else {
                        attendance.clockIn(locationName: 'Plant 1 — Main Gate Turnstile');
                      }
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: attendance.isClockedIn ? const Color(0xFFFEF2F2) : AppTheme.primary,
                      foregroundColor: attendance.isClockedIn ? AppTheme.error : Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    child: Text(
                      attendance.isClockedIn ? 'Clock Out' : 'Clock In',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Live CCTV AI Detections Feed
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Live Safety & Optical AI Feed',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppTheme.slateDark),
                ),
                TextButton(
                  onPressed: () {},
                  child: const Text('View All', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            const SizedBox(height: 8),

            ...cctv.alerts.take(2).map((alert) => GlassCard(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: alert.severity == 'critical' ? const Color(0xFFFEF2F2) : const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: alert.severity == 'critical' ? const Color(0xFFFECACA) : const Color(0xFFFDE68A)),
                    ),
                    child: Icon(
                      alert.eventType == 'intrusion' ? Icons.security_outlined : (alert.eventType == 'no_helmet' ? Icons.hard_hat : Icons.videocam_outlined),
                      color: alert.severity == 'critical' ? AppTheme.error : AppTheme.warning,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              alert.title,
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                            ),
                            Text(
                              DateFormat('hh:mm a').format(alert.timestamp),
                              style: const TextStyle(fontSize: 11, color: AppTheme.textSecondaryLight),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${alert.cameraName} • ${alert.location}',
                          style: const TextStyle(fontSize: 11, color: AppTheme.textSecondaryLight),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            )),
          ],
        ),
      ),
    );
  }
}

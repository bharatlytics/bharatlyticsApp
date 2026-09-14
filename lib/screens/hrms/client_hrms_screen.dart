import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/attendance_provider.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/status_pill.dart';

class ClientHrmsScreen extends StatelessWidget {
  const ClientHrmsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final att = context.watch<AttendanceProvider>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Field Attendance & Check-In'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Today's Status Banner Card
          GlassCard(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Today\'s Shift Status',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                    ),
                    StatusPill(
                      label: att.isClockedIn ? 'CLOCKED IN' : 'NOT CLOCKED IN',
                      status: att.isClockedIn ? 'online' : 'offline',
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (att.todayAttendance?.clockIn != null) ...[
                  Text(
                    'Clock-In Time: ${DateFormat("hh:mm a").format(att.todayAttendance!.clockIn!)}',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Location: ${att.todayAttendance?.clockInLocation ?? "Plant 1 — Main Gate"}',
                    style: const TextStyle(fontSize: 12, color: AppTheme.textSecondaryLight),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Total Hours: ${(att.todayAttendance?.workingHours ?? 0.0).toStringAsFixed(1)} hrs',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.primary),
                  ),
                ] else ...[
                  const Text(
                    'You have not clocked in for today yet.',
                    style: TextStyle(fontSize: 13, color: AppTheme.textSecondaryLight),
                  ),
                ],
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () {
                      if (att.isClockedIn) {
                        att.clockOut();
                      } else {
                        att.clockIn(locationName: 'Plant 1 — Turnstile GPS verified');
                      }
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: att.isClockedIn ? AppTheme.error : AppTheme.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    child: Text(
                      att.isClockedIn ? 'Clock Out Shift' : 'Clock In with Geofence Verification',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

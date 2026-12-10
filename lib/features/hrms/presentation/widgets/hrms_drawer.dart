import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../../providers/auth_provider.dart';
import '../../../../providers/attendance_provider.dart';
import '../../../../providers/employee_provider.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/services/offline_employee_service.dart';
import '../../../employees/presentation/screens/employee_list_screen.dart';
import '../screens/live_face_attendance_screen.dart';
import 'payslip_detail_sheet.dart';

class HrmsDrawer extends StatelessWidget {
  final int currentTabIndex;
  final ValueChanged<int>? onTabSelected;
  final VoidCallback? onApplyLeave;
  final VoidCallback? onExitToPortal;

  const HrmsDrawer({
    super.key,
    this.currentTabIndex = 0,
    this.onTabSelected,
    this.onApplyLeave,
    this.onExitToPortal,
  });

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final attProvider = context.watch<AttendanceProvider>();
    final empProvider = context.watch<EmployeeProvider>();
    final user = auth.user;

    final companyName = user?.companyName ?? 'Enterprise';
    final totalTeam = attProvider.musterRoll.length;
    final totalEmployees = empProvider.employees.length;

    return Drawer(
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            // 1. Compact Enterprise HRMS Header — Matching VMS Drawer 1:1
            Container(
              width: double.infinity,
              padding: EdgeInsets.only(
                top: MediaQuery.of(context).padding.top + 16,
                bottom: 14,
                left: 18,
                right: 18,
              ),
              decoration: const BoxDecoration(
                color: Color(0xFF1E1B4B),
                borderRadius: BorderRadius.only(topRight: Radius.circular(24)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF4F46E5), Color(0xFF6366F1)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(11),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.25),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: const Icon(Icons.access_time_filled_rounded, color: Colors.white, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Smart HRMS & Hub',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          companyName,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.7),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // 2. Navigation Menu Items — Matching VMS Drawer styling
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                children: [
                  // Fast-Track Self Portal (Tab 0)
                  _buildDrawerItem(
                    context: context,
                    icon: Icons.person_pin_circle_rounded,
                    title: 'Self Attendance & Punches',
                    subtitle: 'Personal muster roll, logs & shift hours',
                    isSelected: currentTabIndex == 0,
                    accentColor: const Color(0xFF4338CA),
                    onTap: () {
                      Navigator.pop(context);
                      onTabSelected?.call(0);
                    },
                  ),

                  // Team Muster Roll (Tab 1)
                  _buildDrawerItem(
                    context: context,
                    icon: Icons.groups_rounded,
                    title: 'Team Muster Roll',
                    subtitle: 'Supervise direct reports & team presence',
                    isSelected: currentTabIndex == 1,
                    count: totalTeam > 0 ? totalTeam : null,
                    accentColor: const Color(0xFF6366F1),
                    onTap: () {
                      Navigator.pop(context);
                      onTabSelected?.call(1);
                    },
                  ),

                  // Employee Master Directory
                  _buildDrawerItem(
                    context: context,
                    icon: Icons.badge_rounded,
                    title: 'Employee Directory',
                    subtitle: 'Full profiles, designations & roster',
                    isSelected: false,
                    count: totalEmployees > 0 ? totalEmployees : null,
                    accentColor: const Color(0xFF2563EB),
                    onTap: () {
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const EmployeeListScreen(),
                        ),
                      );
                    },
                  ),

                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Divider(color: Color(0xFFF1F5F9), thickness: 1.2),
                  ),

                  // Action: Mark Live Face Attendance
                  _buildDrawerItem(
                    context: context,
                    icon: Icons.camera_front_rounded,
                    title: 'Mark Live Face Attendance',
                    subtitle: 'Camera biometric AI punch',
                    isSelected: false,
                    accentColor: const Color(0xFF0EA5E9),
                    onTap: () {
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const LiveFaceAttendanceScreen(initialDirection: 'AUTO'),
                        ),
                      );
                    },
                  ),

                  // Action: Apply Leave & Time-Off
                  _buildDrawerItem(
                    context: context,
                    icon: Icons.calendar_month_rounded,
                    title: 'Apply Leave & Time-Off',
                    subtitle: 'Request CL, SL, EL & regularizations',
                    isSelected: false,
                    accentColor: const Color(0xFFF59E0B),
                    onTap: () {
                      Navigator.pop(context);
                      onApplyLeave?.call();
                    },
                  ),

                  // Action: My Payslip & Statutory Payroll
                  _buildDrawerItem(
                    context: context,
                    icon: Icons.receipt_long_rounded,
                    title: 'My Payslip & Payroll',
                    subtitle: 'Net take-home, EPF, ESI & TDS breakdown',
                    isSelected: false,
                    accentColor: const Color(0xFF10B981),
                    onTap: () {
                      Navigator.pop(context);
                      PayslipDetailSheet.show(context);
                    },
                  ),

                  // Action: Sync Edge Biometrics
                  _buildDrawerItem(
                    context: context,
                    icon: Icons.sync_rounded,
                    title: 'Sync Edge Biometrics',
                    subtitle: 'Refresh offline face templates cache',
                    isSelected: false,
                    accentColor: const Color(0xFF475569),
                    onTap: () async {
                      Navigator.pop(context);
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Syncing offline biometric embeddings from server...'),
                          duration: Duration(seconds: 2),
                        ),
                      );
                      await OfflineEmployeeService().syncOfflineRoster(ApiClient());
                      await attProvider.fetchHrmsOverview();
                      await attProvider.fetchMusterRoll();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Biometric embeddings & muster roll synchronized!'),
                            backgroundColor: Color(0xFF059669),
                          ),
                        );
                      }
                    },
                  ),
                ],
              ),
            ),

            // 3. Bottom Action: Return to Platform Hub — Matching VMS Drawer 1:1
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: const BoxDecoration(
                color: Color(0xFFF8FAFC),
                border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
              ),
              child: Column(
                children: [
                  Material(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () {
                        Navigator.pop(context); // close drawer
                        if (onExitToPortal != null) {
                          onExitToPortal!();
                        } else {
                          Navigator.pop(context); // pop HRMS back to App Portal
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFCBD5E1)),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.grid_view_rounded, size: 20, color: Color(0xFF4338CA)),
                            SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Exit to Platform Hub',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                  Text(
                                    'Return to all organization apps',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(Icons.chevron_right_rounded, size: 18, color: Color(0xFF94A3B8)),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Bharatlytics HRMS v1.0.0 · Production Grade',
                    style: TextStyle(fontSize: 9.5, color: Color(0xFF94A3B8), fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDrawerItem({
    required BuildContext context,
    required IconData icon,
    required String title,
    required String subtitle,
    required bool isSelected,
    required VoidCallback onTap,
    int? count,
    int? badgeCount,
    Color? accentColor,
  }) {
    final effectiveColor = isSelected ? const Color(0xFF4338CA) : (accentColor ?? const Color(0xFF475569));

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: isSelected ? const Color(0xFFEEF2FF) : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: isSelected ? const Color(0xFF4338CA) : effectiveColor.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    icon,
                    size: 20,
                    color: isSelected ? Colors.white : effectiveColor,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: isSelected ? FontWeight.w900 : FontWeight.w700,
                          color: isSelected ? const Color(0xFF1E1B4B) : const Color(0xFF1E293B),
                        ),
                      ),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 10,
                          color: isSelected ? const Color(0xFF6366F1) : const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                if (badgeCount != null && badgeCount > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE11D48),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      badgeCount > 99 ? '99+' : '$badgeCount',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  )
                else if (count != null && count > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '$count',
                      style: const TextStyle(
                        color: Color(0xFF64748B),
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

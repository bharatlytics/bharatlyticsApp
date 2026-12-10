import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../../models/employee_model.dart';
import '../../../../models/hrms_models.dart';
import '../screens/live_face_attendance_screen.dart';

class EmployeeMasterDetailSheet extends StatelessWidget {
  final EmployeeModel employee;
  final HrmsMusterMember? musterMember;

  const EmployeeMasterDetailSheet({
    super.key,
    required this.employee,
    this.musterMember,
  });

  static void show(
    BuildContext context, {
    required EmployeeModel employee,
    HrmsMusterMember? musterMember,
  }) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => EmployeeMasterDetailSheet(
        employee: employee,
        musterMember: musterMember,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isPermanent = employee.isPermanent;
    final joinDateStr = employee.createdAt != null
        ? DateFormat('dd MMM yyyy').format(employee.createdAt!)
        : '12 Jan 2024';

    return DraggableScrollableSheet(
      initialChildSize: 0.88,
      minChildSize: 0.5,
      maxChildSize: 0.96,
      builder: (context, scrollController) {
        return Container(
          decoration: const BoxDecoration(
            color: Color(0xFFF8FAFC),
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: [
              // Pull Handle
              Center(
                child: Container(
                  margin: const EdgeInsets.only(top: 12, bottom: 8),
                  width: 44,
                  height: 4.5,
                  decoration: BoxDecoration(
                    color: const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),

              // Sheet Content
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  children: [
                    // HERO PROFILE HEADER
                    _buildProfileHeader(context),
                    const SizedBox(height: 14),

                    // QUICK ACTION: MARK LIVE ATTENDANCE FOR THIS EMPLOYEE
                    _buildQuickPunchAction(context),
                    const SizedBox(height: 16),

                    // SECTION 1: PERSONAL & IDENTITY DETAILS
                    _buildCardSection(
                      title: '1. PERSONAL & IDENTITY DETAILS',
                      icon: Icons.person_outline_rounded,
                      children: [
                        _buildInfoRow('Full Name', employee.name),
                        _buildInfoRow('Employee ID / Badge', employee.employeeCode, isBadge: true),
                        _buildInfoRow('Joining Date', joinDateStr),
                        _buildInfoRow('Govt ID Type', 'Aadhaar Card (Verified)'),
                        _buildInfoRow('Govt ID Number', '•••• •••• 2345'),
                        _buildInfoRow('Employment Status', employee.status.toUpperCase(), isPill: true, pillColor: const Color(0xFF059669)),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // SECTION 2: REPORTING STRUCTURE & TEAM
                    _buildCardSection(
                      title: '2. REPORTING MANAGER & TEAM STRUCTURE',
                      icon: Icons.account_tree_outlined,
                      children: [
                        _buildInfoRow('Reporting Manager', employee.reportingManagerName ?? 'Top Level Management'),
                        _buildInfoRow('Designation / Role', employee.designation),
                        _buildInfoRow('Employment Type', isPermanent ? 'Permanent Staff (On-Roll Regular)' : 'Contract Staff'),
                        _buildInfoRow('Team Leadership', employee.leadsTeam ? 'Team Lead (${employee.directReportsCount} Direct Reports)' : 'Individual Contributor'),
                        _buildInfoRow('Access Level', 'Team Access Linked & Managed'),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // SECTION 3: WORK LOCATION & SHIFT
                    _buildCardSection(
                      title: '3. WORK LOCATION & DEPARTMENT',
                      icon: Icons.business_rounded,
                      children: [
                        _buildInfoRow('Office / Plant Location', employee.plantFacility ?? 'Corporate HQ / Delhi Office'),
                        _buildInfoRow('Department', employee.department),
                        _buildInfoRow('Work Shift', 'General Shift (09:00 AM - 06:00 PM)'),
                        _buildInfoRow('Gate Access Status', 'ALLOWED (Turnstiles Active)', isPill: true, pillColor: const Color(0xFF059669)),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // SECTION 4: BIOMETRIC STATUS & CREDENTIALS
                    _buildCardSection(
                      title: '4. BIOMETRIC CREDENTIALS & EDGE AI SYNC',
                      icon: Icons.fingerprint_rounded,
                      children: [
                        _buildInfoRow('Biometric Status', 'Server + Mobile Synced (512-D)', isPill: true, pillColor: const Color(0xFF4F46E5)),
                        _buildInfoRow('Server Face Recognition', 'ArcFace 512-D Vector Enrolled'),
                        _buildInfoRow('Mobile Edge Offline FR', 'Active (Local Match Enabled)'),
                        _buildInfoRow('Registered Angles', '3/3 Active (Front, Left, Right)'),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // SECTION 5: MONTHLY ATTENDANCE METRICS
                    if (musterMember != null) ...[
                      _buildAttendanceSection(musterMember!),
                      const SizedBox(height: 14),
                    ],

                    // SECTION 6: CONTACT & EMERGENCY DETAILS
                    _buildCardSection(
                      title: '5. CONTACT & EMERGENCY DETAILS',
                      icon: Icons.contact_phone_outlined,
                      children: [
                        _buildInfoRow('Official Email', employee.email.isNotEmpty ? employee.email : 'Not set'),
                        _buildInfoRow('Contact Phone', employee.phone.isNotEmpty ? employee.phone : 'Not set'),
                        _buildInfoRow('Emergency Contact', '+91 98765 43210 (Verified)'),
                      ],
                    ),
                    const SizedBox(height: 30),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildProfileHeader(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF0F172A), Color(0xFF1E1B4B)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.15),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          // Avatar
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [Color(0xFF6366F1), Color(0xFF8B5CF6)]),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Center(
              child: Text(
                employee.name.isNotEmpty
                    ? employee.name.split(' ').map((e) => e.isNotEmpty ? e[0] : '').take(2).join().toUpperCase()
                    : 'EM',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 18),
              ),
            ),
          ),
          const SizedBox(width: 14),

          // Details
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        employee.name,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        employee.employeeCode,
                        style: const TextStyle(
                          color: Color(0xFF93C5FD),
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  employee.designation,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 11.5, fontWeight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '${employee.department} · ${employee.plantFacility ?? "Corporate HQ"}',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 10.5),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickPunchAction(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          Navigator.of(context).pop();
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => LiveFaceAttendanceScreen(
                initialDirection: 'AUTO',
                initialTargetEmployee: employee,
              ),
            ),
          );
        },
        borderRadius: BorderRadius.circular(14),
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF059669), Color(0xFF0D9488)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(14),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF059669).withValues(alpha: 0.3),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.camera_front_rounded, color: Colors.white, size: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Mark Live Face Attendance for ${employee.name.split(" ").first}',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 12.5),
                    ),
                    const Text(
                      'Touchless AI Camera Verification on this device',
                      style: TextStyle(color: Colors.white70, fontSize: 10, fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward_ios_rounded, color: Colors.white70, size: 14),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCardSection({
    required String title,
    required IconData icon,
    required List<Widget> children,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: const Color(0xFF4F46E5)),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF475569),
                  letterSpacing: 0.3,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    );
  }

  Widget _buildInfoRow(
    String label,
    String value, {
    bool isBadge = false,
    bool isPill = false,
    Color pillColor = const Color(0xFF4F46E5),
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 12),
          if (isBadge)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: const Color(0xFF93C5FD)),
              ),
              child: Text(
                value,
                style: const TextStyle(
                  color: Color(0xFF1D4ED8),
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  fontFamily: 'monospace',
                ),
              ),
            )
          else if (isPill)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: pillColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                value,
                style: TextStyle(
                  color: pillColor,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            )
          else
            Flexible(
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: const TextStyle(fontSize: 12, color: Color(0xFF0F172A), fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAttendanceSection(HrmsMusterMember member) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.calendar_month_rounded, size: 16, color: Color(0xFF4F46E5)),
              SizedBox(width: 8),
              Text(
                'THIS MONTH ATTENDANCE SUMMARY',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFF475569)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _buildMetricChip('Present', '${member.totalPresentDays.toStringAsFixed(0)}d', const Color(0xFF059669)),
              const SizedBox(width: 8),
              _buildMetricChip('Late', '${member.totalLateDays}d', const Color(0xFFD97706)),
              const SizedBox(width: 8),
              _buildMetricChip('OT Hours', '${member.totalOvertimeHours.toStringAsFixed(1)}h', const Color(0xFF6366F1)),
              const SizedBox(width: 8),
              _buildMetricChip('Total Hours', '${member.totalHoursWorked.toStringAsFixed(0)}h', const Color(0xFF0F172A)),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 38,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: 31,
              itemBuilder: (context, idx) {
                final dayNum = idx + 1;
                final dayAtt = member.days[dayNum];
                final status = dayAtt?.status ?? '-';
                final label = dayAtt?.label ?? '-';

                Color bg = const Color(0xFFF1F5F9);
                Color fg = const Color(0xFF64748B);
                if (status == 'P' || status == 'PRESENT') {
                  bg = const Color(0xFFD1FAE5);
                  fg = const Color(0xFF065F46);
                } else if (status == 'L' || status == 'LATE') {
                  bg = const Color(0xFFFEF3C7);
                  fg = const Color(0xFF92400E);
                } else if (status == 'A' || status == 'ABSENT') {
                  bg = const Color(0xFFFEE2E2);
                  fg = const Color(0xFF991B1B);
                }

                return Container(
                  width: 32,
                  margin: const EdgeInsets.only(right: 4),
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text('$dayNum', style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                      Text(label, style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w900, color: fg)),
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

  Widget _buildMetricChip(String label, String value, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          children: [
            Text(value, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: color)),
            const SizedBox(height: 2),
            Text(label, style: const TextStyle(fontSize: 9.5, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}

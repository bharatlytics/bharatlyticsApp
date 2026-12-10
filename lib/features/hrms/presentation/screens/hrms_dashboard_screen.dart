import 'dart:math';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../../../../models/hrms_models.dart';
import '../../../../models/employee_model.dart';
import '../../../../providers/auth_provider.dart';
import '../../../../providers/attendance_provider.dart';
import '../../../../providers/employee_provider.dart';
import '../widgets/hrms_drawer.dart';
import '../widgets/employee_master_detail_sheet.dart';
import '../widgets/payslip_detail_sheet.dart';
import '../widgets/leave_approvals_section.dart';
import 'live_face_attendance_screen.dart';

class HrmsDashboardScreen extends StatefulWidget {
  const HrmsDashboardScreen({super.key});

  @override
  State<HrmsDashboardScreen> createState() => _HrmsDashboardScreenState();
}

class _HrmsDashboardScreenState extends State<HrmsDashboardScreen> with SingleTickerProviderStateMixin {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  late TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  String _teamPresenceFilter = 'ALL'; // 'ALL', 'PRESENT', 'LATE', 'ABSENT'

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(_onTabChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final attProvider = context.read<AttendanceProvider>();
      // Only fetch lightweight self-service fast-track overview on startup
      attProvider.fetchHrmsOverview();
      attProvider.fetchLeaveRequests();
    });
  }

  void _onTabChanged() {
    if (_tabController.index == 1) {
      final attProvider = context.read<AttendanceProvider>();
      if (attProvider.musterRoll.isEmpty && !attProvider.isLoadingMuster) {
        attProvider.fetchMusterRoll();
      }
    }
  }

  @override
  void dispose() {
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _showApplyLeaveSheet() {
    final attProvider = context.read<AttendanceProvider>();
    String selectedType = 'CL';
    DateTime startDate = DateTime.now();
    DateTime endDate = DateTime.now();
    bool isHalfDay = false;
    final reasonController = TextEditingController();
    final emergencyController = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            final daysCount = isHalfDay ? 0.5 : max(1, endDate.difference(startDate).inDays + 1);

            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(modalCtx).viewInsets.bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: const Color(0xFFE2E8F0),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Apply Leave & Time-Off',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF6FF),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFF93C5FD)),
                          ),
                          child: Text(
                            '$daysCount ${daysCount == 1 ? "Day" : "Days"}',
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF1D4ED8)),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Leave Type Selector
                    const Text('LEAVE TYPE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
                    const SizedBox(height: 8),
                    Row(
                      children: ['CL', 'SL', 'EL', 'CO'].map((type) {
                        final isSel = selectedType == type;
                        final quota = attProvider.selfProfile?.leaveQuotas[type] ?? 0;
                        return Expanded(
                          child: GestureDetector(
                            onTap: () => setModalState(() => selectedType = type),
                            child: Container(
                              margin: const EdgeInsets.symmetric(horizontal: 4),
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              decoration: BoxDecoration(
                                color: isSel ? const Color(0xFF4F46E5) : const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: isSel ? const Color(0xFF4338CA) : const Color(0xFFE2E8F0)),
                              ),
                              child: Column(
                                children: [
                                  Text(
                                    type,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w900,
                                      fontSize: 13,
                                      color: isSel ? Colors.white : const Color(0xFF1E293B),
                                    ),
                                  ),
                                  Text(
                                    '$quota left',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: isSel ? Colors.white.withValues(alpha: 0.85) : const Color(0xFF64748B),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),

                    // Dates
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('START DATE', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
                              const SizedBox(height: 6),
                              InkWell(
                                onTap: () async {
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate: startDate,
                                    firstDate: DateTime.now().subtract(const Duration(days: 30)),
                                    lastDate: DateTime.now().add(const Duration(days: 180)),
                                  );
                                  if (picked != null) {
                                    setModalState(() {
                                      startDate = picked;
                                      if (endDate.isBefore(startDate)) endDate = startDate;
                                    });
                                  }
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                  decoration: BoxDecoration(
                                    border: Border.all(color: const Color(0xFFCBD5E1)),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(DateFormat('dd MMM yyyy').format(startDate), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                                      const Icon(Icons.calendar_today_rounded, size: 14, color: Color(0xFF64748B)),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('END DATE', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
                              const SizedBox(height: 6),
                              InkWell(
                                onTap: () async {
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate: endDate,
                                    firstDate: startDate,
                                    lastDate: DateTime.now().add(const Duration(days: 180)),
                                  );
                                  if (picked != null) {
                                    setModalState(() => endDate = picked);
                                  }
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                  decoration: BoxDecoration(
                                    border: Border.all(color: const Color(0xFFCBD5E1)),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(DateFormat('dd MMM yyyy').format(endDate), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                                      const Icon(Icons.calendar_today_rounded, size: 14, color: Color(0xFF64748B)),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Half day switch
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Half-Day Leave', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                      value: isHalfDay,
                      onChanged: (val) => setModalState(() => isHalfDay = val ?? false),
                    ),

                    // Reason input
                    TextField(
                      controller: reasonController,
                      maxLines: 2,
                      decoration: InputDecoration(
                        labelText: 'Reason for Leave *',
                        labelStyle: const TextStyle(fontSize: 12),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        contentPadding: const EdgeInsets.all(12),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Emergency Contact
                    TextField(
                      controller: emergencyController,
                      decoration: InputDecoration(
                        labelText: 'Emergency Contact Phone (Optional)',
                        labelStyle: const TextStyle(fontSize: 12),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        contentPadding: const EdgeInsets.all(12),
                      ),
                    ),
                    const SizedBox(height: 20),

                    ElevatedButton(
                      onPressed: () async {
                        if (reasonController.text.trim().isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Please enter a reason for the leave application')),
                          );
                          return;
                        }

                        Navigator.of(modalCtx).pop();

                        final res = await attProvider.applyLeave(
                          leaveType: selectedType,
                          startDate: DateFormat('yyyy-MM-dd').format(startDate),
                          endDate: DateFormat('yyyy-MM-dd').format(endDate),
                          isHalfDay: isHalfDay,
                          reason: reasonController.text.trim(),
                          emergencyContact: emergencyController.text.trim(),
                        );

                        if (!mounted) return;

                        if (res['success'] == true) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Leave Application submitted to reporting manager!'),
                              backgroundColor: Color(0xFF059669),
                            ),
                          );
                        } else {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(res['error'] ?? 'Application failed'), backgroundColor: const Color(0xFFDC2626)),
                          );
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF4F46E5),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      child: const Text('Submit Leave Application', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showDayDetailsSheet(HrmsDayAttendance dayInfo) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Day ${dayInfo.day} · ${dayInfo.date}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                  ),
                  _buildStatusPill(dayInfo.status, dayInfo.label),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _buildTimeCol('FIRST IN', dayInfo.firstIn != null ? DateFormat('hh:mm a').format(dayInfo.firstIn!) : '—'),
                    _buildTimeCol('LAST OUT', dayInfo.lastOut != null ? DateFormat('hh:mm a').format(dayInfo.lastOut!) : '—'),
                    _buildTimeCol('HOURS', '${dayInfo.totalHours.toStringAsFixed(1)}h'),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              const Text('RECORDED PUNCHES', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
              const SizedBox(height: 8),
              if (dayInfo.punches.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Text('No individual sensor/camera punches logged for this date.', style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8))),
                )
              else
                ...dayInfo.punches.map((p) => Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Icon(
                            p.direction == 'IN' ? Icons.login_rounded : Icons.logout_rounded,
                            size: 16,
                            color: p.direction == 'IN' ? const Color(0xFF059669) : const Color(0xFFDC2626),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Punch ${p.direction} (${p.source})',
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                          ),
                        ],
                      ),
                      Text(DateFormat('hh:mm:ss a').format(p.time), style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontFamily: 'monospace')),
                    ],
                  ),
                )),
            ],
          ),
        );
      },
    );
  }

  static Widget _buildTimeCol(String label, String value) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
        const SizedBox(height: 4),
        Text(value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))),
      ],
    );
  }

  static Widget _buildStatusPill(String status, String label) {
    Color bg = const Color(0xFFF1F5F9);
    Color fg = const Color(0xFF64748B);

    if (status == 'PRESENT') {
      bg = const Color(0xFFECFDF5);
      fg = const Color(0xFF059669);
    } else if (status == 'LATE' || status == 'HALF_DAY') {
      bg = const Color(0xFFFFFBEB);
      fg = const Color(0xFFD97706);
    } else if (status == 'LEAVE' || status == 'ON_LEAVE') {
      bg = const Color(0xFFEEF2FF);
      fg = const Color(0xFF6366F1);
    } else if (status == 'ABSENT') {
      bg = const Color(0xFFFEF2F2);
      fg = const Color(0xFFDC2626);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: fg)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final attProvider = context.watch<AttendanceProvider>();
    HrmsSelfProfile? self = attProvider.selfProfile;
    final user = auth.user;

    // Instant optimistic fallback: if network hasn't returned selfProfile yet,
    // construct an instant profile from authenticated user so the screen renders in 0ms
    if (self == null && user != null) {
      self = HrmsSelfProfile(
        employeeId: user.cleanEmployeeCode ?? user.linkedEmployeeCode ?? user.linkedEmployeeId ?? user.id,
        employeeName: user.name,
        designation: (user.designation != null && user.designation!.isNotEmpty) ? user.designation! : user.primaryDisplayRole,
        department: (user.department != null && user.department!.isNotEmpty) ? user.department! : 'Operations',
        workLocation: user.companyName ?? 'Main Facility',
        photoUrl: user.avatarUrl,
        isClockedIn: false,
        todayStatus: 'PENDING',
      );
    }

    final displayName = self?.employeeName ?? user?.name ?? 'Enterprise Staff';

    // Sanitize employee ID badge: NEVER show a raw 24-character hexadecimal MongoDB ObjectId
    String? sanitizeBadge(String? id) {
      if (id == null) return null;
      final trimmed = id.trim();
      if (trimmed.isEmpty || trimmed.toLowerCase() == 'null' || trimmed.toLowerCase() == 'undefined') return null;
      if (RegExp(r'^[0-9a-fA-F]{24}$').hasMatch(trimmed)) return null;
      return trimmed;
    }

    final rawEmpId = self?.employeeId ?? user?.cleanEmployeeCode;
    final displayId = sanitizeBadge(rawEmpId) ?? (user?.role.toUpperCase() == 'ADMIN' ? 'ADMIN' : 'EMP-HQ');

    // Clean designation and department to never show a lone dot " · "
    final desig = (self?.designation ?? user?.designation ?? user?.primaryDisplayRole ?? '').trim();
    final dept = (self?.department ?? user?.department ?? '').trim();
    final List<String> roleTokens = [];
    if (desig.isNotEmpty) roleTokens.add(desig);
    if (dept.isNotEmpty) roleTokens.add(dept);
    final subtitle = roleTokens.isNotEmpty
        ? roleTokens.join(' · ')
        : (user?.role == 'admin' ? 'Enterprise Administrator · Operations' : 'Enterprise Staff · Corporate HQ');
    final location = (self?.workLocation ?? user?.companyName ?? 'Corporate HQ').trim();

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: const Color(0xFFF8FAFC),
      drawer: HrmsDrawer(
        currentTabIndex: _tabController.index,
        onTabSelected: (index) {
          _tabController.animateTo(index);
          setState(() {});
        },
        onApplyLeave: () => _showApplyLeaveSheet(),
      ),
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.menu_rounded, color: Color(0xFF0F172A)),
          onPressed: () => _scaffoldKey.currentState?.openDrawer(),
        ),
        backgroundColor: Colors.white,
        elevation: 0,
        titleSpacing: 0,
        iconTheme: const IconThemeData(color: Color(0xFF0F172A)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: const Color(0xFFEEF2FF),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.access_time_filled_rounded, color: Color(0xFF4F46E5), size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Smart HRMS & Attendance Hub',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    auth.user?.companyName ?? 'Enterprise Portal',
                    style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: Color(0xFF64748B)),
            onPressed: () {
              attProvider.fetchHrmsOverview();
              attProvider.fetchMusterRoll();
              attProvider.fetchRegularizations();
              attProvider.fetchLeaveRequests();
            },
          ),
          const SizedBox(width: 8),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: Container(
            height: 44,
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(12),
            ),
            child: TabBar(
              controller: _tabController,
              indicatorSize: TabBarIndicatorSize.tab,
              dividerColor: Colors.transparent,
              indicator: BoxDecoration(
                color: const Color(0xFF4F46E5),
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(color: const Color(0xFF4F46E5).withValues(alpha: 0.25), blurRadius: 4, offset: const Offset(0, 1)),
                ],
              ),
              labelColor: Colors.white,
              unselectedLabelColor: const Color(0xFF64748B),
              labelStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5),
              unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 11.5),
              tabs: const [
                Tab(
                  height: 38,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.person_rounded, size: 15),
                      SizedBox(width: 6),
                      Text('My Fast-Track Portal'),
                    ],
                  ),
                ),
                Tab(
                  height: 38,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.groups_rounded, size: 15),
                      SizedBox(width: 6),
                      Text('Team Hierarchy & Ops'),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      body: Column(
        children: [
          if (attProvider.isLoadingOverview && attProvider.selfProfile == null)
            const LinearProgressIndicator(
              minHeight: 2.5,
              backgroundColor: Color(0xFFEEF2FF),
              valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF4F46E5)),
            ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildFastTrackPortalTab(self, displayName, displayId, subtitle, location, attProvider),
                _buildTeamHierarchyTab(attProvider),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────────
  // TAB 1: MY FAST-TRACK PORTAL (SELF-SERVICE ATTENDANCE & LEAVES)
  // ─────────────────────────────────────────────────────────────────────────────

  Widget _buildFastTrackPortalTab(
    HrmsSelfProfile? self,
    String displayName,
    String displayId,
    String subtitle,
    String location,
    AttendanceProvider attProvider,
  ) {
    final isClockedIn = attProvider.isClockedIn;
    final monthDays = self?.dailyStrip ?? [];

    return RefreshIndicator(
      onRefresh: () => attProvider.fetchHrmsOverview(),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // HERO CARD: User identity & Live Face Attendance
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF0F172A), Color(0xFF1E1B4B)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(color: const Color(0xFF0F172A).withValues(alpha: 0.15), blurRadius: 16, offset: const Offset(0, 6)),
                ],
              ),
              child: Column(
                children: [
                  GestureDetector(
                    onTap: () {
                      final empProv = context.read<EmployeeProvider>();
                      final authUser = context.read<AuthProvider>().user;
                      EmployeeModel? myEmp;
                      final empId = self?.employeeId ?? authUser?.cleanEmployeeCode ?? '';
                      for (final e in empProv.employees) {
                        if ((empId.isNotEmpty && (e.employeeCode.toLowerCase() == empId.toLowerCase() || e.id == empId)) ||
                            e.name.toLowerCase().trim() == displayName.toLowerCase().trim()) {
                          myEmp = e;
                          break;
                        }
                      }
                      final resolved = myEmp ?? EmployeeModel(
                        id: empId,
                        name: displayName,
                        employeeCode: empId.isNotEmpty ? empId : 'EMP-HQ',
                        designation: subtitle,
                        department: self?.department ?? 'Operations',
                        email: authUser?.email ?? '',
                        phone: '',
                        plantFacility: location,
                        reportingManagerName: 'Top Level Management',
                      );
                      EmployeeMasterDetailSheet.show(context, employee: resolved);
                    },
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            // Avatar
                            Container(
                              width: 52,
                              height: 52,
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(colors: [Color(0xFF06B6D4), Color(0xFF3B82F6)]),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Center(
                                child: Text(
                                  displayName.isNotEmpty ? displayName.substring(0, min(2, displayName.length)).toUpperCase() : 'ME',
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 18),
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          displayName,
                                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                        decoration: BoxDecoration(
                                          color: Colors.white.withValues(alpha: 0.15),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          displayId,
                                          style: const TextStyle(color: Color(0xFF93C5FD), fontSize: 10, fontWeight: FontWeight.w800, fontFamily: 'monospace'),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    subtitle,
                                    style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 11.5, fontWeight: FontWeight.w600),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    location,
                                    style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 10.5),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.arrow_forward_ios_rounded, color: Colors.white38, size: 14),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.badge_outlined, size: 12, color: Color(0xFF93C5FD)),
                              SizedBox(width: 5),
                              Text(
                                'Tap to view My Master Profile & Biometrics →',
                                style: TextStyle(fontSize: 10, color: Color(0xFF93C5FD), fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Shift & Clocked in status pill
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: isClockedIn ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
                                boxShadow: [
                                  BoxShadow(
                                    color: (isClockedIn ? const Color(0xFF10B981) : const Color(0xFFF59E0B)).withValues(alpha: 0.8),
                                    blurRadius: 6,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              isClockedIn
                                  ? 'CLOCKED IN · ${self?.todayFirstIn != null ? DateFormat('hh:mm a').format(self!.todayFirstIn!) : "Active"}'
                                  : 'NOT CLOCKED IN · Shift Standby',
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 11),
                            ),
                          ],
                        ),
                        Text(
                          DateFormat('hh:mm:ss a').format(DateTime.now()),
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 11, fontFamily: 'monospace'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // LIVE FACE RECOGNITION PUNCH (Exclusive punch option)
                  Row(
                    children: [
                      Expanded(
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: () async {
                              final res = await Navigator.of(context).push<bool>(
                                MaterialPageRoute(
                                  builder: (_) => const LiveFaceAttendanceScreen(initialDirection: 'AUTO'),
                                ),
                              );
                              if (res == true) {
                                attProvider.fetchHrmsOverview(silent: true);
                              }
                            },
                            borderRadius: BorderRadius.circular(14),
                            child: Ink(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [Color(0xFF059669), Color(0xFF0D9488)],
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                ),
                                borderRadius: BorderRadius.circular(14),
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFF059669).withValues(alpha: 0.35),
                                    blurRadius: 10,
                                    offset: const Offset(0, 3),
                                  ),
                                ],
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(alpha: 0.2),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(Icons.camera_front_rounded, color: Colors.white, size: 20),
                                  ),
                                  const SizedBox(width: 12),
                                  const Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          'Mark Live Face Attendance',
                                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 13),
                                        ),
                                        SizedBox(height: 1),
                                        Text(
                                          'Touchless Biometric • Live AI Camera',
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
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Apply Leave Action Button
                      Tooltip(
                        message: 'Apply for Leave',
                        child: InkWell(
                          onTap: _showApplyLeaveSheet,
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFF4F46E5),
                              borderRadius: BorderRadius.circular(14),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF4F46E5).withValues(alpha: 0.35),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: const Icon(Icons.edit_calendar_rounded, color: Colors.white, size: 20),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      // My Payslip Action Button
                      Tooltip(
                        message: 'Salary Slip & Statutory Payroll',
                        child: InkWell(
                          onTap: () => PayslipDetailSheet.show(context),
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFF10B981),
                              borderRadius: BorderRadius.circular(14),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF10B981).withValues(alpha: 0.35),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: const Icon(Icons.receipt_long_rounded, color: Colors.white, size: 20),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 4 KPI STAT CARDS GRID
            Row(
              children: [
                Expanded(
                  child: _buildKpiCard(
                    title: 'Present Days',
                    value: '${self?.monthPresentDays.toStringAsFixed(0) ?? "0"} Days',
                    subtext: DateFormat('MMMM yyyy').format(DateTime.now()),
                    icon: Icons.check_circle_outline_rounded,
                    color: const Color(0xFF059669),
                    bg: const Color(0xFFECFDF5),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildKpiCard(
                    title: 'Late Arrivals',
                    value: '${self?.monthLateDays ?? 0} Days',
                    subtext: 'Past grace window',
                    icon: Icons.warning_amber_rounded,
                    color: const Color(0xFFD97706),
                    bg: const Color(0xFFFFFBEB),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _buildKpiCard(
                    title: 'Leave Available',
                    value: '${self?.totalLeaveDaysAvailable ?? 44}d Left',
                    subtext: 'CL: ${self?.leaveQuotas["CL"] ?? 12} · SL: ${self?.leaveQuotas["SL"] ?? 10}',
                    icon: Icons.calendar_month_rounded,
                    color: const Color(0xFF2563EB),
                    bg: const Color(0xFFEFF6FF),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildKpiCard(
                    title: 'Hours Worked',
                    value: '${self?.monthTotalHours.toStringAsFixed(1) ?? "0.0"}h',
                    subtext: '${self?.monthOvertimeHours.toStringAsFixed(1) ?? "0.0"}h OT credit',
                    icon: Icons.access_time_rounded,
                    color: const Color(0xFF7C3AED),
                    bg: const Color(0xFFF5F3FF),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),

            // MY MONTHLY ATTENDANCE MATRIX
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.calendar_today_rounded, size: 16, color: Color(0xFF4F46E5)),
                          const SizedBox(width: 8),
                          Text(
                            'My Monthly Attendance Matrix · ${DateFormat("MMMM yyyy").format(DateTime.now())}',
                            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: Color(0xFF0F172A)),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // Status Legend
                  const Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      _LegendPill(label: 'P Present', color: Color(0xFF059669)),
                      _LegendPill(label: 'L Late', color: Color(0xFFD97706)),
                      _LegendPill(label: 'LV Leave', color: Color(0xFF6366F1)),
                      _LegendPill(label: 'WO Off', color: Color(0xFF64748B)),
                      _LegendPill(label: 'A Absent', color: Color(0xFFDC2626)),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // Horizontal Scrollable Day Strip
                  SizedBox(
                    height: 68,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      itemCount: monthDays.length,
                      itemBuilder: (context, idx) {
                        final d = monthDays[idx];
                        final isToday = d.day == DateTime.now().day;

                        Color pillBg = const Color(0xFFF8FAFC);
                        Color pillFg = const Color(0xFF64748B);

                        if (d.status == 'PRESENT') {
                          pillBg = const Color(0xFFECFDF5);
                          pillFg = const Color(0xFF059669);
                        } else if (d.status == 'LATE') {
                          pillBg = const Color(0xFFFFFBEB);
                          pillFg = const Color(0xFFD97706);
                        } else if (d.status == 'LEAVE') {
                          pillBg = const Color(0xFFEEF2FF);
                          pillFg = const Color(0xFF6366F1);
                        } else if (d.status == 'ABSENT') {
                          pillBg = const Color(0xFFFEF2F2);
                          pillFg = const Color(0xFFDC2626);
                        }

                        return GestureDetector(
                          onTap: () => _showDayDetailsSheet(d),
                          child: Container(
                            width: 44,
                            margin: const EdgeInsets.only(right: 6),
                            decoration: BoxDecoration(
                              color: pillBg,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: isToday ? const Color(0xFF06B6D4) : const Color(0xFFE2E8F0),
                                width: isToday ? 2 : 1,
                              ),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  '${d.day}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: isToday ? FontWeight.w900 : FontWeight.w700,
                                    color: const Color(0xFF1E293B),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: pillFg.withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    d.label,
                                    style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w900, color: pillFg),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // LEAVE QUOTAS & TIME-OFF SUITE
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Leave Quotas & Time-Off Suite',
                        style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5, color: Color(0xFF0F172A)),
                      ),
                      TextButton.icon(
                        onPressed: _showApplyLeaveSheet,
                        icon: const Icon(Icons.add, size: 14),
                        label: const Text('Apply Leave', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5)),
                        style: TextButton.styleFrom(foregroundColor: const Color(0xFF4F46E5)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // Quota Badges
                  Row(
                    children: [
                      Expanded(child: _buildQuotaBox('Casual Leave', 'CL', '${self?.leaveQuotas["CL"] ?? 12}d')),
                      const SizedBox(width: 8),
                      Expanded(child: _buildQuotaBox('Sick Leave', 'SL', '${self?.leaveQuotas["SL"] ?? 10}d')),
                      const SizedBox(width: 8),
                      Expanded(child: _buildQuotaBox('Earned Leave', 'EL', '${self?.leaveQuotas["EL"] ?? 18}d')),
                      const SizedBox(width: 8),
                      Expanded(child: _buildQuotaBox('Comp-Off', 'CO', '${self?.leaveQuotas["CO"] ?? 4}d')),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // Recent Applications
                  if (self?.leaveRequests.isNotEmpty == true) ...[
                    const Text('RECENT LEAVE APPLICATIONS', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
                    const SizedBox(height: 8),
                    ...self!.leaveRequests.take(3).map((lr) {
                      Color stBg = const Color(0xFFEFF6FF);
                      Color stFg = const Color(0xFF2563EB);
                      if (lr.status == 'APPROVED') {
                        stBg = const Color(0xFFECFDF5);
                        stFg = const Color(0xFF059669);
                      } else if (lr.status == 'REJECTED') {
                        stBg = const Color(0xFFFEF2F2);
                        stFg = const Color(0xFFDC2626);
                      }

                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('${lr.leaveType} · ${lr.startDate} to ${lr.endDate}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                                const SizedBox(height: 2),
                                Text(lr.reason, style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                              ],
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(color: stBg, borderRadius: BorderRadius.circular(6)),
                              child: Text(lr.status, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 10, color: stFg)),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 20),

            // TODAY'S LIVE GATE & FR PUNCHES
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text("Today's Gate & FR Punches", style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5, color: Color(0xFF0F172A))),
                  const SizedBox(height: 12),
                  if (self?.todayPunches.isEmpty ?? true)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 14),
                      child: Center(
                        child: Text(
                          'No CCTV FR or mobile face punches recorded yet today.\nTap "Mark Live Face Attendance" above to verify.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                        ),
                      ),
                    )
                  else
                    ...self!.todayPunches.map((p) => Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    p.direction == 'IN' ? Icons.login_rounded : Icons.logout_rounded,
                                    size: 18,
                                    color: p.direction == 'IN' ? const Color(0xFF059669) : const Color(0xFFDC2626),
                                  ),
                                  const SizedBox(width: 10),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('${p.direction} Punch (${p.source})', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                                      Text(p.cameraName ?? 'Main Security Turnstile', style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
                                    ],
                                  ),
                                ],
                              ),
                              Text(DateFormat('hh:mm:ss a').format(p.time), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, fontFamily: 'monospace')),
                            ],
                          ),
                        )),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────────
  // TAB 2: TEAM HIERARCHY & OPERATIONS (MUSTER ROLL & REPUTED WORKFORCE)
  // ─────────────────────────────────────────────────────────────────────────────

  Widget _buildTeamHierarchyTab(AttendanceProvider attProvider) {
    final todayDay = DateTime.now().day;
    final allTeam = attProvider.filteredMusterRoll;

    int presentCount = 0;
    int lateCount = 0;
    int absentCount = 0;
    for (final m in allTeam) {
      final d = m.days[todayDay];
      if (d != null) {
        if (d.status == 'PRESENT' || d.label == 'P' || d.status == 'HD') presentCount++;
        if (d.isLate || d.status == 'LATE' || d.label == 'L') lateCount++;
        if (d.status == 'ABSENT' || d.label == 'A') absentCount++;
      }
    }

    final team = allTeam.where((m) {
      if (_teamPresenceFilter == 'ALL') return true;
      final d = m.days[todayDay];
      if (_teamPresenceFilter == 'PRESENT') return d?.status == 'PRESENT' || d?.label == 'P' || d?.status == 'HD';
      if (_teamPresenceFilter == 'LATE') return (d?.isLate == true) || d?.status == 'LATE' || d?.label == 'L';
      if (_teamPresenceFilter == 'ABSENT') return d?.status == 'ABSENT' || d?.label == 'A';
      return true;
    }).toList();

    return RefreshIndicator(
      onRefresh: () => Future.wait([
        attProvider.fetchMusterRoll(),
        attProvider.fetchLeaveRequests(),
      ]),
      child: Column(
        children: [
          // Filter & Search Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            color: Colors.white,
            child: Column(
              children: [
                TextField(
                  controller: _searchController,
                  onChanged: (q) => attProvider.setTeamSearchQuery(q),
                  decoration: InputDecoration(
                    hintText: 'Search team by name, badge ID, department…',
                    hintStyle: const TextStyle(fontSize: 12),
                    prefixIcon: const Icon(Icons.search_rounded, size: 20, color: Color(0xFF64748B)),
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                  ),
                ),
                const SizedBox(height: 10),

                // Department Pills
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: ['All', 'Operations', 'Engineering', 'Manufacturing', 'HR', 'Finance', 'Supply Chain'].map((dept) {
                      final isSel = attProvider.selectedDepartment == dept;
                      return GestureDetector(
                        onTap: () => attProvider.setSelectedDepartment(dept),
                        child: Container(
                          margin: const EdgeInsets.only(right: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: isSel ? const Color(0xFF4F46E5) : const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            dept,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: isSel ? Colors.white : const Color(0xFF475569),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),

                const SizedBox(height: 8),

                // Presence Status Filter Chips (Quick shift triage)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _buildPresenceChip(label: 'All Staff', count: allTeam.length, value: 'ALL', color: const Color(0xFF475569)),
                      const SizedBox(width: 6),
                      _buildPresenceChip(label: 'Present Today', count: presentCount, value: 'PRESENT', color: const Color(0xFF059669)),
                      const SizedBox(width: 6),
                      _buildPresenceChip(label: 'Late Arrival', count: lateCount, value: 'LATE', color: const Color(0xFFD97706)),
                      const SizedBox(width: 6),
                      _buildPresenceChip(label: 'Absent', count: absentCount, value: 'ABSENT', color: const Color(0xFFDC2626)),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Manager / HR leave approvals (hidden when nothing is pending)
          const LeaveApprovalsSection(),

          // Team Roster Header & Count
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'REPORTING TEAM HIERARCHY (${team.length})',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFF64748B), letterSpacing: 0.5),
                ),
                Text(
                  DateFormat('MMMM yyyy').format(DateTime(attProvider.selectedYear, attProvider.selectedMonth)),
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFF4F46E5)),
                ),
              ],
            ),
          ),

          // Team Members List
          Expanded(
            child: attProvider.isLoadingMuster && team.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(32.0),
                      child: CircularProgressIndicator(),
                    ),
                  )
                : team.isEmpty
                    ? const Center(
                        child: Text('No team members found in reporting hierarchy', style: TextStyle(color: Color(0xFF94A3B8))),
                      )
                    : ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    itemCount: team.length,
                    itemBuilder: (context, idx) {
                      final member = team[idx];
                      return _buildTeamMemberCard(member);
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildPresenceChip({
    required String label,
    required int count,
    required String value,
    required Color color,
  }) {
    final isSel = _teamPresenceFilter == value;
    return GestureDetector(
      onTap: () => setState(() => _teamPresenceFilter = value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
        decoration: BoxDecoration(
          color: isSel ? color.withValues(alpha: 0.12) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSel ? color : const Color(0xFFE2E8F0),
            width: isSel ? 1.4 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              '$label ($count)',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: isSel ? FontWeight.w900 : FontWeight.w700,
                color: isSel ? color : const Color(0xFF64748B),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openEmployeeMasterSheet(HrmsMusterMember member) {
    final empProv = context.read<EmployeeProvider>();
    EmployeeModel? matched;
    for (final e in empProv.employees) {
      if ((member.employeeId.isNotEmpty && (e.employeeCode.toLowerCase() == member.employeeId.toLowerCase() || e.id == member.employeeId)) ||
          e.name.toLowerCase().trim() == member.employeeName.toLowerCase().trim()) {
        matched = e;
        break;
      }
    }

    final resolved = matched ?? EmployeeModel(
      id: member.employeeId,
      name: member.employeeName,
      employeeCode: member.employeeId,
      designation: member.designation,
      department: member.department,
      email: '',
      phone: '',
      plantFacility: 'Corporate HQ',
      reportingManagerName: member.reportingManagerName ?? 'Top Level Management',
    );

    EmployeeMasterDetailSheet.show(
      context,
      employee: resolved,
      musterMember: member,
    );
  }

  Widget _buildTeamMemberCard(HrmsMusterMember member) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(color: const Color(0xFF0F172A).withValues(alpha: 0.03), blurRadius: 8, offset: const Offset(0, 2)),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _openEmployeeMasterSheet(member),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Member Header
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(colors: [Color(0xFF6366F1), Color(0xFF8B5CF6)]),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Center(
                        child: Text(
                          member.employeeName.isNotEmpty ? member.employeeName.substring(0, min(2, member.employeeName.length)).toUpperCase() : 'ST',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  member.employeeName,
                                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: Color(0xFF0F172A)),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                decoration: BoxDecoration(color: const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(4)),
                                child: Text(
                                  member.employeeId,
                                  style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF475569), fontFamily: 'monospace'),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${member.designation} · ${member.department}',
                            style: const TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8), size: 20),
                  ],
                ),
                const SizedBox(height: 10),

                // Monthly Summary metrics
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(8)),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _buildStatPill('Present', '${member.totalPresentDays.toStringAsFixed(0)}d', const Color(0xFF059669)),
                      _buildStatPill('Late', '${member.totalLateDays}d', const Color(0xFFD97706)),
                      _buildStatPill('OT', '${member.totalOvertimeHours.toStringAsFixed(1)}h', const Color(0xFF7C3AED)),
                      _buildStatPill('Total', '${member.totalHoursWorked.toStringAsFixed(0)}h', const Color(0xFF1E293B)),
                    ],
                  ),
                ),
                const SizedBox(height: 10),

                // Day-by-day strip for this team member
                SizedBox(
                  height: 48,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: 31,
                    itemBuilder: (context, dIdx) {
                      final dayNum = dIdx + 1;
                      final dayAtt = member.days[dayNum];
                      final status = dayAtt?.status ?? '-';
                      final label = dayAtt?.label ?? '-';

                      Color b = const Color(0xFFF8FAFC);
                      Color f = const Color(0xFF94A3B8);

                      if (status == 'P' || status == 'PRESENT') {
                        b = const Color(0xFFECFDF5);
                        f = const Color(0xFF059669);
                      } else if (status == 'L' || status == 'LATE') {
                        b = const Color(0xFFFFFBEB);
                        f = const Color(0xFFD97706);
                      } else if (status == 'LV' || status == 'LEAVE') {
                        b = const Color(0xFFEEF2FF);
                        f = const Color(0xFF6366F1);
                      } else if (status == 'A' || status == 'ABSENT') {
                        b = const Color(0xFFFEF2F2);
                        f = const Color(0xFFDC2626);
                      }

                      return Container(
                        width: 32,
                        margin: const EdgeInsets.only(right: 4),
                        decoration: BoxDecoration(
                          color: b,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text('$dayNum', style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                            Text(label, style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w900, color: f)),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 10),

                // Action link: View Full Master Profile & 512-D Status
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEEF2FF),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFC7D2FE)),
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.badge_outlined, size: 14, color: Color(0xFF4F46E5)),
                          SizedBox(width: 6),
                          Text(
                            'View Full Master Profile & 512-D Status',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF4338CA)),
                          ),
                        ],
                      ),
                      Icon(Icons.arrow_forward_ios_rounded, size: 11, color: Color(0xFF4338CA)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static Widget _buildStatPill(String label, String val, Color color) {
    return Row(
      children: [
        Text('$label: ', style: const TextStyle(fontSize: 10, color: Color(0xFF64748B))),
        Text(val, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: color)),
      ],
    );
  }

  static Widget _buildKpiCard({
    required String title,
    required String value,
    required String subtext,
    required IconData icon,
    required Color color,
    required Color bg,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(title, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                child: Icon(icon, size: 14, color: color),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: color)),
          const SizedBox(height: 2),
          Text(subtext, style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8))),
        ],
      ),
    );
  }

  static Widget _buildQuotaBox(String title, String code, String count) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: [
          Text(code, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFF4F46E5))),
          const SizedBox(height: 2),
          Text(count, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))),
          const SizedBox(height: 2),
          Text(title.split(' ')[0], style: const TextStyle(fontSize: 9, color: Color(0xFF64748B))),
        ],
      ),
    );
  }
}

class _LegendPill extends StatelessWidget {
  final String label;
  final Color color;

  const _LegendPill({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 10, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
      ],
    );
  }
}

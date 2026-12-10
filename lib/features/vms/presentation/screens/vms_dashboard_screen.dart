import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../providers/auth_provider.dart';
import '../../../../providers/vms_provider.dart';
import '../widgets/approval_card.dart';
import '../widgets/new_visit_sheet.dart';
import '../widgets/visitor_details_sheet.dart';
import '../widgets/visitor_form_sheet.dart';
import '../widgets/vms_drawer.dart';
import 'gate_scan_screen.dart';
import '../widgets/visit_card.dart';

class VmsDashboardScreen extends StatefulWidget {
  const VmsDashboardScreen({super.key});

  @override
  State<VmsDashboardScreen> createState() => _VmsDashboardScreenState();
}

class _VmsDashboardScreenState extends State<VmsDashboardScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _visitorSearchController = TextEditingController();
  String _visitorCategoryFilter = 'all';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final prov = Provider.of<VmsProvider>(context, listen: false);
      final auth = Provider.of<AuthProvider>(context, listen: false);
      prov.updateRbac(auth.rbac);
      prov.refreshAll();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _visitorSearchController.dispose();
    super.dispose();
  }

  String _getSectionTitle(String section, {bool canViewAll = true}) {
    switch (section) {
      case 'visits':
        return 'Visits & Passes';
      case 'approvals':
        return 'Pending Approvals';
      case 'visitors':
        return canViewAll ? 'Visitor Directory' : 'My Visitors';
      case 'overview':
        return 'Overview & Analytics';
      default:
        return 'Visitor Management';
    }
  }

  Future<void> _makeCall(BuildContext context, String rawPhone) async {
    final cleanPhone = rawPhone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (cleanPhone.isEmpty) return;
    final uri = Uri.parse('tel:$cleanPhone');
    var launched = false;
    try {
      if (await canLaunchUrl(uri)) {
        launched = await launchUrl(uri);
      }
    } catch (e) {
      debugPrint('[VmsDashboard] Dialer launch failed: $e');
    }
    if (!launched && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open the dialer for $cleanPhone')),
      );
    }
  }



  Widget _buildVisitorCategoryChip(String label, String value) {
    final isSelected = _visitorCategoryFilter == value;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(label, style: const TextStyle(fontSize: 11)),
        selected: isSelected,
        onSelected: (val) {
          if (val) setState(() => _visitorCategoryFilter = value);
        },
        selectedColor: const Color(0xFF4338CA).withValues(alpha: 0.18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  static String _monthName(int m) {
    const months = ['', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return m >= 1 && m <= 12 ? months[m] : '';
  }

  Widget _buildDateChip(String label, String value, String activeFilter, VoidCallback onTap, {IconData? icon}) {
    final isSelected = activeFilter == value;
    return Padding(
      padding: const EdgeInsets.only(right: 5.0),
      child: ActionChip(
        avatar: icon != null
            ? Icon(
                icon,
                size: 13,
                color: isSelected ? const Color(0xFF4338CA) : const Color(0xFF64748B),
              )
            : null,
        label: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            color: isSelected ? const Color(0xFF4338CA) : null,
          ),
        ),
        onPressed: onTap,
        backgroundColor: isSelected ? const Color(0xFF4338CA).withValues(alpha: 0.14) : null,
        side: BorderSide(
          color: isSelected ? const Color(0xFF4338CA) : Colors.grey.withValues(alpha: 0.25),
          width: isSelected ? 1.2 : 0.8,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  Widget _buildDateFilterBar(BuildContext context, VmsProvider vmsProv, bool isDark) {
    final active = vmsProv.activeDateFilter;
    final customDate = vmsProv.selectedCustomDate;
    String customLabel = 'Pick Date';
    if (customDate != null) {
      customLabel = '${customDate.day} ${_monthName(customDate.month)}';
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _buildDateChip('All Dates', 'all', active, () => vmsProv.setDateFilter('all'), icon: Icons.all_inclusive_rounded),
            _buildDateChip('Today', 'today', active, () => vmsProv.setDateFilter('today'), icon: Icons.today_rounded),
            _buildDateChip('Yesterday', 'yesterday', active, () => vmsProv.setDateFilter('yesterday'), icon: Icons.history_rounded),
            _buildDateChip('7 Days', 'past_7_days', active, () => vmsProv.setDateFilter('past_7_days'), icon: Icons.date_range_rounded),
            _buildDateChip('30 Days', 'past_month', active, () => vmsProv.setDateFilter('past_month'), icon: Icons.calendar_month_rounded),
            _buildDateChip(
              customLabel,
              'custom',
              active,
              () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: customDate ?? DateTime.now(),
                  firstDate: DateTime(2023),
                  lastDate: DateTime.now().add(const Duration(days: 365)),
                );
                if (picked != null) {
                  vmsProv.setDateFilter('custom', customDate: picked);
                }
              },
              icon: Icons.edit_calendar_rounded,
            ),
          ],
        ),
      ),
    );
  }

  PopupMenuItem<String> _buildDateMenuItem(String title, String value, IconData icon, bool isSelected) {
    return PopupMenuItem<String>(
      value: value,
      child: Row(
        children: [
          Icon(
            icon,
            size: 16,
            color: isSelected ? const Color(0xFF4338CA) : const Color(0xFF64748B),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected ? const Color(0xFF4338CA) : null,
              ),
            ),
          ),
          if (isSelected)
            const Icon(Icons.check_rounded, size: 16, color: Color(0xFF4338CA)),
        ],
      ),
    );
  }

  Widget _buildDateFilterMenu(BuildContext context, VmsProvider vmsProv, bool isDark) {
    final active = vmsProv.activeDateFilter;
    final customDate = vmsProv.selectedCustomDate;
    String label = 'All Dates';
    IconData icon = Icons.calendar_today_rounded;
    if (active == 'today') {
      label = 'Today';
    } else if (active == 'yesterday') {
      label = 'Yesterday';
    } else if (active == 'past_7_days') {
      label = '7 Days';
    } else if (active == 'past_month') {
      label = '30 Days';
    } else if (active == 'custom' && customDate != null) {
      label = '${customDate.day} ${_monthName(customDate.month)}';
    }

    final isFiltered = active != 'all';

    return PopupMenuButton<String>(
      tooltip: 'Filter by Date',
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      color: isDark ? const Color(0xFF1E293B) : Colors.white,
      onSelected: (val) async {
        if (val == 'custom') {
          final picked = await showDatePicker(
            context: context,
            initialDate: customDate ?? DateTime.now(),
            firstDate: DateTime(2023),
            lastDate: DateTime.now().add(const Duration(days: 365)),
          );
          if (picked != null) {
            vmsProv.setDateFilter('custom', customDate: picked);
          }
        } else {
          vmsProv.setDateFilter(val);
        }
      },
      itemBuilder: (ctx) => [
        _buildDateMenuItem('All Dates', 'all', Icons.all_inclusive_rounded, active == 'all'),
        _buildDateMenuItem('Today', 'today', Icons.today_rounded, active == 'today'),
        _buildDateMenuItem('Yesterday', 'yesterday', Icons.history_rounded, active == 'yesterday'),
        _buildDateMenuItem('Last 7 Days', 'past_7_days', Icons.date_range_rounded, active == 'past_7_days'),
        _buildDateMenuItem('Last 30 Days', 'past_month', Icons.calendar_month_rounded, active == 'past_month'),
        const PopupMenuDivider(),
        _buildDateMenuItem(
          active == 'custom' && customDate != null
              ? 'Custom: ${customDate.day} ${_monthName(customDate.month)}'
              : 'Custom Date...',
          'custom',
          Icons.edit_calendar_rounded,
          active == 'custom',
        ),
      ],
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: isFiltered
              ? const Color(0xFF4338CA).withValues(alpha: 0.12)
              : (isDark ? const Color(0xFF1E293B) : Colors.white),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isFiltered
                ? const Color(0xFF4338CA)
                : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
            width: isFiltered ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 14,
              color: isFiltered ? const Color(0xFF4338CA) : const Color(0xFF64748B),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isFiltered ? FontWeight.w700 : FontWeight.w600,
                color: isFiltered
                    ? const Color(0xFF4338CA)
                    : (isDark ? const Color(0xFFE2E8F0) : const Color(0xFF334155)),
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.arrow_drop_down_rounded,
              size: 18,
              color: isFiltered ? const Color(0xFF4338CA) : const Color(0xFF94A3B8),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusFilterPill(
    String label,
    String count,
    String value,
    String activeFilter,
    ValueChanged<String> onSelected,
    bool isDark,
  ) {
    final isSelected = activeFilter == value;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => onSelected(value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            color: isSelected
                ? const Color(0xFF4338CA)
                : (isDark ? const Color(0xFF1E293B) : Colors.white),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isSelected
                  ? const Color(0xFF4338CA)
                  : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
            ),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: const Color(0xFF4338CA).withValues(alpha: 0.25),
                      blurRadius: 4,
                      offset: const Offset(0, 1.5),
                    )
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                  color: isSelected
                      ? Colors.white
                      : (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569)),
              ),
            ),
            const SizedBox(width: 5),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: isSelected
                    ? Colors.white.withValues(alpha: 0.25)
                    : (isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9)),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                count,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: isSelected
                      ? Colors.white
                      : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                ),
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
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final vmsProv = Provider.of<VmsProvider>(context);
    final authProv = Provider.of<AuthProvider>(context);
    final rbac = authProv.rbac;
    final activeSection = vmsProv.activeSection;
    final pendingCount = vmsProv.totalPendingApprovals;

    return Scaffold(
      key: _scaffoldKey,
      drawer: VmsDrawer(
        onExitToPortal: () => Navigator.pop(context),
      ),
      backgroundColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
      appBar: AppBar(
        leading: Stack(
          alignment: Alignment.center,
          children: [
            IconButton(
              icon: const Icon(Icons.menu_rounded, size: 24),
              tooltip: 'VMS Menu',
              onPressed: () => _scaffoldKey.currentState?.openDrawer(),
            ),
            if (pendingCount > 0)
              Positioned(
                top: 12,
                right: 12,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: Color(0xFFE11D48),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _getSectionTitle(activeSection, canViewAll: rbac.canViewAllVisits),
              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w900),
            ),
            Text(
              authProv.user?.companyName ?? 'Enterprise',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
                color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
              ),
            ),
          ],
        ),
        actions: [
          if (activeSection == 'approvals')
            IconButton(
              icon: const Icon(Icons.refresh_rounded, size: 20),
              tooltip: 'Refresh Queue',
              onPressed: () => vmsProv.fetchMyApprovals(),
            ),

          // Gate Pass QR Scanner (Restricted to Security, Reception, & Admins)
          if (rbac.canScanGatePass)
            IconButton(
              icon: const Icon(Icons.qr_code_scanner_rounded, size: 21),
              tooltip: 'Scan Gate Pass',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const GateScanScreen()),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          // Non-blocking sync progress bar
          if (vmsProv.isSyncing)
            const LinearProgressIndicator(
              minHeight: 2.5,
              backgroundColor: Colors.transparent,
              color: Color(0xFF4338CA),
            ),

          // Active Section Body
          Expanded(
            child: _buildSectionContent(context, vmsProv, activeSection, isDark),
          ),
        ],
      ),
      floatingActionButton: activeSection == 'visits' && rbac.canCreateVisitor
          ? FloatingActionButton.extended(
              onPressed: () => NewVisitSheet.show(context),
              backgroundColor: const Color(0xFF4338CA),
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add, size: 18),
              label: const Text(
                'New Visit',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
            )
          : (activeSection == 'visitors' && rbac.canCreateVisitor
              ? FloatingActionButton.extended(
                  onPressed: () => VisitorFormSheet.show(context),
                  backgroundColor: const Color(0xFF4338CA),
                  foregroundColor: Colors.white,
                  icon: const Icon(Icons.person_add_rounded, size: 18),
                  label: const Text(
                    'Add Visitor',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                )
              : null),
    );
  }

  Widget _buildSectionContent(BuildContext context, VmsProvider vmsProv, String activeSection, bool isDark) {
    switch (activeSection) {
      case 'approvals':
        return _buildApprovalsTab(context, vmsProv, isDark);
      case 'visitors':
        return _buildVisitorsSection(context, vmsProv, isDark);
      case 'overview':
        return _buildOverviewTab(context, vmsProv, isDark);
      case 'visits':
      default:
        return _buildVisitsTab(context, vmsProv, isDark);
    }
  }

  Widget _buildVisitsTab(BuildContext context, VmsProvider vmsProv, bool isDark) {
    return RefreshIndicator(
      onRefresh: () => vmsProv.refreshAll(),
      color: const Color(0xFF4338CA),
      child: Column(
        children: [
          // Row 1: Search Input + Date Filter Dropdown
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 38,
                    child: TextField(
                      controller: _searchController,
                      onChanged: (val) => vmsProv.setSearchQuery(val),
                      style: const TextStyle(fontSize: 12.5),
                      decoration: InputDecoration(
                        hintText: 'Search visitor, company, pass...',
                        hintStyle: TextStyle(
                          fontSize: 12,
                          color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF94A3B8),
                        ),
                        prefixIcon: const Icon(Icons.search_rounded, size: 18),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 16),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                onPressed: () {
                                  _searchController.clear();
                                  vmsProv.setSearchQuery('');
                                },
                              )
                            : null,
                        filled: true,
                        fillColor: isDark ? const Color(0xFF1E293B) : Colors.white,
                        contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(
                            color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(
                            color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _buildDateFilterMenu(context, vmsProv, isDark),
              ],
            ),
          ),

          // Row 2: Status Filter Pills with Live Badges
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
            child: Row(
              children: [
                _buildStatusFilterPill('All', '${vmsProv.totalVisits}', 'all', vmsProv.activeStatusFilter, (v) => vmsProv.setStatusFilter(v), isDark),
                _buildStatusFilterPill('Scheduled', '${vmsProv.totalScheduled}', 'scheduled', vmsProv.activeStatusFilter, (v) => vmsProv.setStatusFilter(v), isDark),
                _buildStatusFilterPill('On-Site', '${vmsProv.totalCheckedIn}', 'checked_in', vmsProv.activeStatusFilter, (v) => vmsProv.setStatusFilter(v), isDark),
                _buildStatusFilterPill('Departed', '${vmsProv.totalCheckedOut}', 'checked_out', vmsProv.activeStatusFilter, (v) => vmsProv.setStatusFilter(v), isDark),
              ],
            ),
          ),

          const SizedBox(height: 2),

          // Visits List or Error / Empty State
          Expanded(
            child: vmsProv.errorMessage != null && vmsProv.rawVisits.isEmpty && !vmsProv.isLoading
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24.0),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEF4444).withValues(alpha: 0.12),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.cloud_off_rounded, size: 40, color: Color(0xFFEF4444)),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Unable to Connect to VMS Services',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            vmsProv.errorMessage!,
                            style: const TextStyle(fontSize: 12, color: Colors.grey),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton.icon(
                            onPressed: () => vmsProv.refreshAll(),
                            icon: const Icon(Icons.refresh, size: 16),
                            label: const Text('Retry Connection'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF4338CA),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : vmsProv.isLoading && vmsProv.rawVisits.isEmpty
                    ? const Center(
                        child: CircularProgressIndicator(color: Color(0xFF4338CA)),
                      )
                    : vmsProv.visits.isEmpty
                        ? Center(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(18),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF4338CA).withValues(alpha: 0.1),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.badge_outlined,
                                      size: 42,
                                      color: Color(0xFF4338CA),
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  Text(
                                    vmsProv.searchQuery.isNotEmpty
                                        ? 'No visitors found matching "${vmsProv.searchQuery}"'
                                        : 'No visits in this view',
                                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    vmsProv.searchQuery.isNotEmpty
                                        ? 'Try adjusting your search terms or status filters'
                                        : 'Pre-register expected guests or invite visitors to generate digital gate passes.',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.only(bottom: 84, top: 4),
                            itemCount: vmsProv.visits.length,
                            itemBuilder: (ctx, i) {
                              final visit = vmsProv.visits[i];
                              return VisitCard(visit: visit);
                            },
                          ),
          ),
        ],
      ),
    );
  }

  Widget _buildApprovalsTab(BuildContext context, VmsProvider vmsProv, bool isDark) {
    return RefreshIndicator(
      onRefresh: () => vmsProv.fetchMyApprovals(),
      color: const Color(0xFF4338CA),
      child: Column(
        children: [
          // Date Filter Row
          _buildDateFilterBar(context, vmsProv, isDark),

          Expanded(
            child: vmsProv.isApprovalsLoading && vmsProv.approvals.isEmpty
                ? const Center(child: CircularProgressIndicator(color: Color(0xFF4338CA)))
                : vmsProv.approvals.isEmpty
                    ? Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(18),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF10B981).withValues(alpha: 0.1),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(Icons.check_circle_outline, size: 48, color: Color(0xFF10B981)),
                              ),
                              const SizedBox(height: 14),
                              const Text(
                                'Approvals Queue is Clear',
                                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                vmsProv.activeDateFilter != 'all'
                                    ? 'No pending gate approval requests found for the selected date filter.'
                                    : 'You have no pending gate approval requests awaiting your host response.',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: 84, top: 4),
                        itemCount: vmsProv.approvals.length,
                        itemBuilder: (ctx, i) {
                          final item = vmsProv.approvals[i];
                          return ApprovalCard(visit: item);
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildVisitorsSection(BuildContext context, VmsProvider vmsProv, bool isDark) {
    final rbac = context.watch<AuthProvider>().rbac;
    final visitors = vmsProv.registeredVisitors;
    final query = _visitorSearchController.text.trim().toLowerCase();

    final filtered = visitors.where((v) {
      final name = (v['visitorName'] ?? v['name'] ?? '').toString().toLowerCase();
      final phone = (v['phone'] ?? v['visitorMobile'] ?? '').toString().toLowerCase();
      final org = (v['organization'] ?? v['companyName'] ?? '').toString().toLowerCase();
      final cat = (v['visitorCategory'] ?? '').toString().toLowerCase();

      if (query.isNotEmpty && !name.contains(query) && !phone.contains(query) && !org.contains(query)) {
        return false;
      }

      if (_visitorCategoryFilter != 'all' && !cat.contains(_visitorCategoryFilter.toLowerCase())) {
        return false;
      }

      return true;
    }).toList();

    return RefreshIndicator(
      onRefresh: () => vmsProv.fetchVisitors(),
      color: const Color(0xFF4338CA),
      child: Column(
        children: [
          // Search Field
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: SizedBox(
              height: 38,
              child: TextField(
                controller: _visitorSearchController,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(fontSize: 12.5),
                decoration: InputDecoration(
                  hintText: rbac.canViewAllVisits
                      ? 'Search visitors by name, mobile, company...'
                      : 'Search your contacts by name, mobile...',
                  hintStyle: TextStyle(fontSize: 12, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF94A3B8)),
                  prefixIcon: const Icon(Icons.search, size: 18),
                  suffixIcon: _visitorSearchController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 16),
                          onPressed: () {
                            _visitorSearchController.clear();
                            setState(() {});
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: isDark ? const Color(0xFF1E293B) : Colors.white,
                  contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                  ),
                ),
              ),
            ),
          ),

          // Categories Horizontal Chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
            child: Row(
              children: [
                if (context.watch<AuthProvider>().rbac.canViewAllVisits) ...[
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: const Text('My Visitors', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                      selected: vmsProv.visitorScopeFilter == 'my',
                      onSelected: (val) {
                        if (val) vmsProv.setVisitorScopeFilter('my');
                      },
                      selectedColor: const Color(0xFF4338CA).withValues(alpha: 0.18),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text('All (${vmsProv.allRegisteredVisitors.length})', style: const TextStyle(fontSize: 11)),
                      selected: vmsProv.visitorScopeFilter == 'all',
                      onSelected: (val) {
                        if (val) vmsProv.setVisitorScopeFilter('all');
                      },
                      selectedColor: const Color(0xFF4338CA).withValues(alpha: 0.18),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  const SizedBox(
                    height: 18,
                    child: VerticalDivider(color: Color(0xFFCBD5E1), thickness: 1),
                  ),
                  const SizedBox(width: 4),
                ],
                _buildVisitorCategoryChip('All Categories', 'all'),
                _buildVisitorCategoryChip('Client / Business', 'client'),
                _buildVisitorCategoryChip('Vendor / Contractor', 'vendor'),
                _buildVisitorCategoryChip('Interview', 'interview'),
                _buildVisitorCategoryChip('VIP', 'vip'),
                _buildVisitorCategoryChip('Maintenance', 'maintenance'),
              ],
            ),
          ),

          // Section Header Bar
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  rbac.canViewAllVisits
                      ? '${filtered.length} REGISTERED ${filtered.length == 1 ? 'VISITOR' : 'VISITORS'}'
                      : '${filtered.length} SAVED ${filtered.length == 1 ? 'CONTACT' : 'CONTACTS'}',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF475569),
                    letterSpacing: 0.6,
                  ),
                ),
              ],
            ),
          ),

          // Visitors List
          Expanded(
            child: vmsProv.isVisitorsLoading && visitors.isEmpty
                ? const Center(child: CircularProgressIndicator(color: Color(0xFF4338CA)))
                : filtered.isEmpty
                    ? Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(18),
                                decoration: const BoxDecoration(
                                  color: Color(0xFFEEF2FF),
                                  shape: BoxShape.circle,
                                					),
                                child: const Icon(Icons.people_outline_rounded, size: 44, color: Color(0xFF4338CA)),
                              ),
                              const SizedBox(height: 14),
                              Text(
                                query.isNotEmpty
                                    ? 'No contacts match "$query"'
                                    : (rbac.canViewAllVisits ? 'Visitor Directory is Empty' : 'No Saved Contacts Yet'),
                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                query.isNotEmpty
                                    ? 'Try checking for typos or searching by phone number'
                                    : (rbac.canViewAllVisits
                                        ? 'Register visitor profiles for quick pass issuance, pre-clearance, and seamless check-in.'
                                        : 'Visitors you invite or pre-register will appear here for fast re-invitations.'),
                                style: TextStyle(fontSize: 12, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 16),
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF4338CA),
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                                icon: const Icon(Icons.person_add_rounded, size: 16),
                                label: const Text('Register New Visitor', style: TextStyle(fontWeight: FontWeight.w700)),
                                onPressed: () => VisitorFormSheet.show(context),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.only(left: 10, right: 10, bottom: 84),
                        itemCount: filtered.length,
                        itemBuilder: (ctx, i) {
                          final v = filtered[i];
                          final name = (v['visitorName'] ?? v['name'] ?? 'Visitor').toString();
                          final phone = (v['phone'] ?? v['visitorMobile'] ?? '').toString();
                          final org = (v['organization'] ?? v['companyName'] ?? '').toString();
                          final category = (v['visitorCategory'] ?? 'Guest').toString();

                          return Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            decoration: BoxDecoration(
                              color: isDark ? const Color(0xFF1E293B) : Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: isDark ? 0.15 : 0.02),
                                  blurRadius: 4,
                                  offset: const Offset(0, 1),
                                ),
                              ],
                            ),
                            child: Material(
                              color: Colors.transparent,
                              borderRadius: BorderRadius.circular(12),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () => VisitorDetailsSheet.show(context, v),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                  child: Row(
                                    children: [
                                      AppUi.avatar(
                                        (v['photoUrl'] ?? v['photo'] ?? v['avatar'] ?? v['visitorPhoto'] ?? v['faceImage'] ?? v['imageUrl'])?.toString(),
                                        name,
                                        radius: 20,
                                        color: const Color(0xFF4338CA),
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
                                                    name,
                                                    style: const TextStyle(
                                                      fontSize: 13.5,
                                                      fontWeight: FontWeight.w800,
                                                      color: Color(0xFF0F172A),
                                                    ),
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFF1F5F9),
                                                    borderRadius: BorderRadius.circular(6),
                                                  ),
                                                  child: Text(
                                                    category,
                                                    style: const TextStyle(
                                                      fontSize: 8.5,
                                                      fontWeight: FontWeight.w700,
                                                      color: Color(0xFF475569),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              org.isNotEmpty ? '$org · $phone' : (phone.isNotEmpty ? phone : 'No phone'),
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                        ),
                                      ),
                                      // Action Buttons: Call & Schedule
                                      if (phone.isNotEmpty)
                                        IconButton(
                                          icon: const Icon(Icons.phone_rounded, size: 18, color: Color(0xFF10B981)),
                                          tooltip: 'Call',
                                          onPressed: () => _makeCall(context, phone),
                                        ),
                                      IconButton(
                                        icon: const Icon(Icons.calendar_month_rounded, size: 18, color: Color(0xFF4338CA)),
                                        tooltip: 'Schedule Visit',
                                        onPressed: () => NewVisitSheet.show(context, existingVisitor: v),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildOverviewTab(BuildContext context, VmsProvider vmsProv, bool isDark) {
    if (vmsProv.isAnalyticsLoading && vmsProv.analyticsData == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(color: Color(0xFF4338CA)),
              const SizedBox(height: 16),
              Text(
                'Aggregating Facility Analytics…',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final analytics = vmsProv.analyticsData;
    final summary = analytics?['summary'] as Map<String, dynamic>?;
    final hourlyTraffic = (analytics?['hourlyTraffic'] as List?)?.cast<Map<String, dynamic>>() ?? [];
    final purposeList = (analytics?['purposeAnalytics'] as List?)?.cast<Map<String, dynamic>>() ?? [];
    final topOrgs = (analytics?['topOrganizations'] as List?)?.cast<Map<String, dynamic>>() ?? [];

    final totalFootfall = summary?['totalVisits'] ?? (vmsProv.totalVisits > 0 ? vmsProv.totalVisits : vmsProv.stats['total'] ?? 0);
    final activeOnSite = vmsProv.totalCheckedIn;
    final scheduledAhead = vmsProv.totalScheduled;
    final completedDeparted = summary?['checkedOutCount'] ?? vmsProv.stats['checkedOut'] ?? 0;
    final clearanceSecs = summary?['avgGateClearanceSecs']?.toString() ?? '38s';
    final hostResponseMins = summary?['avgHostResponseMins']?.toString() ?? '1.8m';
    final dwellMins = summary?['avgDurationMinutes']?.toString() ?? '45';

    return RefreshIndicator(
      onRefresh: () => vmsProv.fetchAnalytics(),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Section Header with live status and refresh
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'FACILITY STATUS & SLA INTELLIGENCE',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.9,
                          color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(
                              color: Color(0xFF10B981),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            'Face Reader Turnstiles Active',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh analytics',
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                  onPressed: () => vmsProv.fetchAnalytics(),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // Primary 4-grid metrics
            GridView.count(
              crossAxisCount: 2,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              childAspectRatio: 1.6,
              children: [
                _buildOverviewGridTile(
                  'Total Footfall',
                  '$totalFootfall',
                  Icons.groups_rounded,
                  const Color(0xFF4338CA),
                  isDark,
                ),
                _buildOverviewGridTile(
                  'Active On-Site',
                  '$activeOnSite',
                  Icons.business_rounded,
                  const Color(0xFF10B981),
                  isDark,
                ),
                _buildOverviewGridTile(
                  'Scheduled Ahead',
                  '$scheduledAhead',
                  Icons.calendar_month_rounded,
                  const Color(0xFF6366F1),
                  isDark,
                ),
                _buildOverviewGridTile(
                  'Completed & Departed',
                  '$completedDeparted',
                  Icons.check_circle_outline_rounded,
                  const Color(0xFF0EA5E9),
                  isDark,
                ),
              ],
            ),

            const SizedBox(height: 10),

            // Secondary SLA metrics row
            Row(
              children: [
                Expanded(
                  child: _buildCompactMetric(
                    'Avg Clearance',
                    clearanceSecs.endsWith('s') ? clearanceSecs : '${clearanceSecs}s',
                    Icons.speed_rounded,
                    const Color(0xFF0EA5E9),
                    isDark,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildCompactMetric(
                    'Host Response',
                    hostResponseMins.endsWith('m') ? hostResponseMins : '${hostResponseMins}m',
                    Icons.timer_outlined,
                    const Color(0xFFF59E0B),
                    isDark,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildCompactMetric(
                    'Avg Stay',
                    '${dwellMins}m',
                    Icons.hourglass_bottom_rounded,
                    const Color(0xFF8B5CF6),
                    isDark,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 18),

            // Peak Gate Traffic / Influx Hours
            _buildSectionCard(
              isDark: isDark,
              icon: Icons.access_time_filled_rounded,
              iconColor: const Color(0xFF0EA5E9),
              title: 'Gate Traffic & Peak Influx Hours',
              child: hourlyTraffic.isNotEmpty
                  ? Column(
                      children: hourlyTraffic.take(5).map((h) {
                        final hourStr = (h['hour'] ?? h['time'] ?? 'Peak').toString();
                        final count = int.tryParse(h['count']?.toString() ?? '0') ?? 0;
                        final maxVal = hourlyTraffic.fold<int>(1, (prev, el) {
                          final c = int.tryParse(el['count']?.toString() ?? '0') ?? 0;
                          return c > prev ? c : prev;
                        });
                        final ratio = (count / maxVal).clamp(0.08, 1.0);

                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 52,
                                child: Text(
                                  hourStr,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: LinearProgressIndicator(
                                    value: ratio,
                                    minHeight: 12,
                                    backgroundColor: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
                                    valueColor: const AlwaysStoppedAnimation(Color(0xFF0EA5E9)),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                '$count visits',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    )
                  : Row(
                      children: [
                        const Icon(Icons.info_outline, size: 16, color: Color(0xFF64748B)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Influx data synchronizes continuously with gate face readers.',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                            ),
                          ),
                        ),
                      ],
                    ),
            ),

            const SizedBox(height: 14),

            // Top Visiting Organizations
            if (topOrgs.isNotEmpty) ...[
              _buildSectionCard(
                isDark: isDark,
                icon: Icons.domain_rounded,
                iconColor: const Color(0xFF4338CA),
                title: 'Top Visiting Organizations',
                child: Column(
                  children: topOrgs.take(4).map((org) {
                    final orgName = (org['organization'] ?? org['name'] ?? 'Guest Company').toString();
                    final c = org['count'] ?? org['visits'] ?? 1;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          const Icon(Icons.business_outlined, size: 15, color: Color(0xFF64748B)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              orgName,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: isDark ? Colors.white : const Color(0xFF0F172A),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF4338CA).withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '$c visits',
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF4338CA),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 14),
            ],

            // Purpose Distribution
            if (purposeList.isNotEmpty) ...[
              _buildSectionCard(
                isDark: isDark,
                icon: Icons.pie_chart_rounded,
                iconColor: const Color(0xFF10B981),
                title: 'Visit Purpose Breakdown',
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: purposeList.take(6).map((p) {
                    final catName = (p['category'] ?? p['purpose'] ?? 'General').toString();
                    final count = p['count'] ?? 0;
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '$catName · $count',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white : const Color(0xFF334155),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 14),
            ],

            // Biometric Face Reader Security Enclave Card
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1E293B) : Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.face_retouching_natural_rounded, color: Color(0xFF10B981), size: 19),
                      SizedBox(width: 8),
                      Text(
                        'Biometric Face Reader Policy',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '• Facility entrance turnstiles authenticate exclusively via Biometric Face Readers.\n'
                    '• Visitors must complete digital self-registration with their face photo prior to pass activation.\n'
                    '• Visits cannot be issued without verified biometric facial enrollment on file.\n'
                    '• Departure formalities at the turnstile immediately invalidate active credentials.',
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.45,
                      color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionCard({
    required bool isDark,
    required IconData icon,
    required Color iconColor,
    required String title,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: iconColor, size: 16),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }

  Widget _buildCompactMetric(
    String label,
    String value,
    IconData icon,
    Color color,
    bool isDark,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 13, color: color),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOverviewGridTile(
    String title,
    String value,
    IconData icon,
    Color color,
    bool isDark,
  ) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 16),
              const Spacer(),
              Text(
                value,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            title,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
            ),
          ),
        ],
      ),
    );
  }
}

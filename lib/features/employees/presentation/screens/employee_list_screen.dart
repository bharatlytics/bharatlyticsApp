import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/widgets/secure_image.dart';
import '../../../../models/employee_model.dart';
import '../../../../providers/auth_provider.dart';
import '../../../../providers/employee_provider.dart';
import '../widgets/employee_biometric_capture_sheet.dart';
import '../widgets/employee_form_sheet.dart';

class EmployeeListScreen extends StatefulWidget {
  const EmployeeListScreen({super.key});

  @override
  State<EmployeeListScreen> createState() => _EmployeeListScreenState();
}

class _EmployeeListScreenState extends State<EmployeeListScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  Timer? _debounceTimer;
  bool _showSearchSuggestions = false;
  List<EmployeeModel> _suggestions = [];

  @override
  void initState() {
    super.initState();
    _searchFocus.addListener(_onFocusChange);
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _searchController.dispose();
    _searchFocus.removeListener(_onFocusChange);
    _searchFocus.dispose();
    super.dispose();
  }

  void _onFocusChange() {
    if (!_searchFocus.hasFocus && _searchController.text.isEmpty) {
      setState(() => _showSearchSuggestions = false);
    }
  }

  void _onSearchChanged(String query) {
    _debounceTimer?.cancel();
    if (query.trim().isEmpty) {
      setState(() {
        _suggestions = [];
        _showSearchSuggestions = false;
      });
      context.read<EmployeeProvider>().setSearchQuery('');
      return;
    }

    // Show instant suggestions from local list (no debounce for suggestions)
    final provider = context.read<EmployeeProvider>();
    final q = query.trim().toLowerCase();
    final allEmployees = provider.allEmployees;
    final matches = allEmployees.where((emp) {
      return emp.name.toLowerCase().contains(q) ||
          emp.employeeCode.toLowerCase().contains(q) ||
          emp.email.toLowerCase().contains(q) ||
          emp.phone.contains(q) ||
          emp.designation.toLowerCase().contains(q) ||
          emp.reportingStructure.toLowerCase().contains(q);
    }).take(5).toList();

    setState(() {
      _suggestions = matches;
      _showSearchSuggestions = matches.isNotEmpty && _searchFocus.hasFocus;
    });

    // Debounce the actual filter for the full list
    _debounceTimer = Timer(const Duration(milliseconds: 150), () {
      if (mounted) provider.setSearchQuery(query);
    });
  }

  void _selectSuggestion(EmployeeModel emp) {
    _searchController.text = emp.name;
    _searchFocus.unfocus();
    setState(() => _showSearchSuggestions = false);
    context.read<EmployeeProvider>().setSearchQuery(emp.name);
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = context.watch<AuthProvider>();
    final empProvider = context.watch<EmployeeProvider>();
    final stats = empProvider.stats;
    final employees = empProvider.employees;
    final companyName = authProvider.user?.companyName ?? 'Enterprise';

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SafeArea(
        child: Column(
          children: [
            // ─── Top Header Bar ───
            Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(4, 6, 12, 0),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
                    onPressed: () => Navigator.of(context).pop(),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Flexible(
                              child: Text(
                                'Workforce Directory',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFF4338CA),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '${stats.totalWorkforce}',
                                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Colors.white),
                              ),
                            ),
                          ],
                        ),
                        Text(
                          '$companyName · Employee Master',
                          style: const TextStyle(fontSize: 10, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: 32,
                    child: ElevatedButton.icon(
                      onPressed: () => EmployeeFormSheet.show(context),
                      icon: const Icon(Icons.add_rounded, size: 15),
                      label: const Text('Add', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF4338CA),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // ─── Search Bar with Autocomplete ───
            Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
              child: Column(
                children: [
                  Container(
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: TextField(
                      controller: _searchController,
                      focusNode: _searchFocus,
                      onChanged: _onSearchChanged,
                      style: const TextStyle(fontSize: 13.5, color: Color(0xFF0F172A)),
                      decoration: InputDecoration(
                        hintText: 'Search name, badge #, phone, email...',
                        hintStyle: const TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
                        prefixIcon: const Icon(Icons.search_rounded, size: 18, color: Color(0xFF64748B)),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? GestureDetector(
                                onTap: () {
                                  _searchController.clear();
                                  _onSearchChanged('');
                                },
                                child: const Icon(Icons.clear_rounded, size: 16, color: Color(0xFF94A3B8)),
                              )
                            : null,
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(vertical: 10),
                        isDense: true,
                      ),
                    ),
                  ),

                  // Autocomplete Suggestions Dropdown
                  if (_showSearchSuggestions && _suggestions.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(top: 4),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.06),
                            blurRadius: 8,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: _suggestions.map((emp) {
                          final q = _searchController.text.toLowerCase();
                          // Determine which field matched to show as subtitle hint
                          String matchHint = '';
                          if (emp.employeeCode.toLowerCase().contains(q)) {
                            matchHint = 'Badge #${emp.employeeCode}';
                          } else if (emp.phone.contains(q)) {
                            matchHint = emp.phone;
                          } else if (emp.email.toLowerCase().contains(q)) {
                            matchHint = emp.email;
                          } else {
                            matchHint = emp.designation;
                          }

                          return InkWell(
                            onTap: () => _selectSuggestion(emp),
                            borderRadius: BorderRadius.circular(8),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              child: Row(
                                children: [
                                  CircleAvatar(
                                    radius: 14,
                                    backgroundColor: const Color(0xFFEEF2FF),
                                    child: Text(
                                      _getInitials(emp.name),
                                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF4338CA)),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          emp.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                                        ),
                                        Text(
                                          matchHint,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const Icon(Icons.north_west_rounded, size: 13, color: Color(0xFF94A3B8)),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                ],
              ),
            ),

            // ─── Compact Metrics Row + Dept Chips ───
            Container(
              color: Colors.white,
              padding: const EdgeInsets.only(left: 14, right: 14, bottom: 10),
              child: Column(
                children: [
                  // Inline Metrics
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    child: Row(
                      children: [
                        _metricChip(
                          Icons.people_alt_outlined,
                          '${stats.totalWorkforce} Total',
                          const Color(0xFF4338CA),
                          isSelected: !empProvider.filterBiometricsPending && empProvider.selectedDepartment == 'All',
                          onTap: () {
                            if (empProvider.filterBiometricsPending) {
                              empProvider.setFilterBiometricsPending(false);
                            }
                            empProvider.setDepartment('All');
                          },
                        ),
                        const SizedBox(width: 6),
                        _metricChip(
                          Icons.face_retouching_off_rounded,
                          '${empProvider.pendingBiometricsCount} Bio Pending',
                          const Color(0xFFD97706),
                          isSelected: empProvider.filterBiometricsPending,
                          onTap: () => empProvider.toggleFilterBiometricsPending(),
                        ),
                        const SizedBox(width: 6),
                        _metricChip(Icons.check_circle_outline_rounded, '${stats.activeStaff} Active', const Color(0xFF059669)),
                        const SizedBox(width: 6),
                        _metricChip(Icons.badge_outlined, '${stats.permanentCount} Perm', const Color(0xFF0284C7)),
                        const SizedBox(width: 6),
                        _metricChip(Icons.link_rounded, '${stats.linkedUserCount} Linked', const Color(0xFF7C3AED)),
                        if (stats.inactiveStaff > 0) ...[
                          const SizedBox(width: 6),
                          _metricChip(Icons.warning_amber_rounded, '${stats.inactiveStaff} Off', const Color(0xFFE11D48)),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),

                  // Dept & Biometrics Filter Chips
                  SizedBox(
                    height: 30,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(),
                      itemCount: empProvider.availableDepartments.length + 1,
                      separatorBuilder: (_, __) => const SizedBox(width: 6),
                      itemBuilder: (_, i) {
                        // First chip is quick toggle for "Bio Pending"
                        if (i == 1) {
                          final isBioSelected = empProvider.filterBiometricsPending;
                          return GestureDetector(
                            onTap: () => empProvider.toggleFilterBiometricsPending(),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: isBioSelected ? const Color(0xFFD97706) : Colors.white,
                                borderRadius: BorderRadius.circular(15),
                                border: Border.all(
                                  color: isBioSelected ? const Color(0xFFD97706) : const Color(0xFFFDE68A),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.face_retouching_off_rounded,
                                    size: 12,
                                    color: isBioSelected ? Colors.white : const Color(0xFFD97706),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    'Bio Pending (${empProvider.pendingBiometricsCount})',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: isBioSelected ? FontWeight.w800 : FontWeight.w600,
                                      color: isBioSelected ? Colors.white : const Color(0xFF92400E),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }

                        final deptIdx = i > 1 ? i - 1 : i;
                        final dept = empProvider.availableDepartments[deptIdx];
                        final isSelected = !empProvider.filterBiometricsPending && empProvider.selectedDepartment == dept;
                        return GestureDetector(
                          onTap: () {
                            if (empProvider.filterBiometricsPending) {
                              empProvider.setFilterBiometricsPending(false);
                            }
                            empProvider.setDepartment(dept);
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: isSelected ? const Color(0xFF4338CA) : Colors.white,
                              borderRadius: BorderRadius.circular(15),
                              border: Border.all(
                                color: isSelected ? const Color(0xFF4338CA) : const Color(0xFFE2E8F0),
                              ),
                            ),
                            child: Text(
                              dept,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                                color: isSelected ? Colors.white : const Color(0xFF475569),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),

            const Divider(height: 1, color: Color(0xFFE2E8F0)),

            // ─── Employee List ───
            Expanded(
              child: employees.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            empProvider.filterBiometricsPending ? Icons.verified_user_rounded : Icons.person_search_rounded,
                            size: 48,
                            color: const Color(0xFFCBD5E1),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            empProvider.filterBiometricsPending
                                ? 'All employees have face biometrics enrolled!'
                                : 'No matching employees',
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
                          ),
                          const SizedBox(height: 12),
                          TextButton(
                            onPressed: () {
                              _searchController.clear();
                              empProvider.setSearchQuery('');
                              empProvider.setDepartment('All');
                              empProvider.setFilterBiometricsPending(false);
                            },
                            child: const Text('Reset Filters', style: TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF4338CA))),
                          ),
                        ],
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: () => empProvider.fetchEmployees(),
                      color: const Color(0xFF4338CA),
                      child: ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 80),
                        itemCount: employees.length,
                        itemBuilder: (context, index) {
                          return RepaintBoundary(
                            key: ValueKey(employees[index].id),
                            child: _EmployeeTile(
                              employee: employees[index],
                              allEmployees: empProvider.allEmployees,
                              onEdit: () => EmployeeFormSheet.show(context, employee: employees[index]),
                              onDelete: () => _confirmDelete(context, employees[index]),
                              onEnrollBiometrics: () => EmployeeBiometricCaptureSheet.show(context, employees[index]),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _metricChip(
    IconData icon,
    String label,
    Color color, {
    bool isSelected = false,
    VoidCallback? onTap,
  }) {
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: isSelected ? color : color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: isSelected ? Border.all(color: color, width: 1.2) : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: isSelected ? Colors.white : color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: isSelected ? Colors.white : color,
            ),
          ),
        ],
      ),
    );
    if (onTap != null) {
      return GestureDetector(onTap: onTap, child: chip);
    }
    return chip;
  }

  String _getInitials(String name) {
    if (name.trim().isEmpty || name == 'Staff Member') return 'EM';
    final parts = name.trim().split(' ').where((p) => p.isNotEmpty).toList();
    if (parts.length >= 2) return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    return parts[0][0].toUpperCase();
  }

  void _confirmDelete(BuildContext context, EmployeeModel employee) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.delete_outline_rounded, color: Color(0xFFE11D48), size: 22),
            SizedBox(width: 8),
            Text('Remove Employee', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          ],
        ),
        content: Text(
          'Remove ${employee.name} (#${employee.employeeCode}) from the directory?',
          style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFE11D48),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () async {
              Navigator.of(ctx).pop();
              final provider = context.read<EmployeeProvider>();
              final messenger = ScaffoldMessenger.of(context);
              final ok = await provider.deleteEmployee(employee.id);
              messenger.showSnackBar(SnackBar(
                content: Text(ok
                    ? '${employee.name} removed from the directory.'
                    : (provider.errorMessage ?? 'Could not remove ${employee.name}.')),
                backgroundColor: ok ? const Color(0xFF059669) : const Color(0xFFDC2626),
                behavior: SnackBarBehavior.floating,
              ));
            },
            child: const Text('Remove', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}

/// ─── Ultra-Dense Modern Employee Tile ──────────────────────────────────────
/// Clean, contacts-app style row with zero wasted space and aligned actions.
class _EmployeeTile extends StatelessWidget {
  final EmployeeModel employee;
  final List<EmployeeModel> allEmployees;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onEnrollBiometrics;

  const _EmployeeTile({
    required this.employee,
    required this.allEmployees,
    required this.onEdit,
    required this.onDelete,
    required this.onEnrollBiometrics,
  });

  String _getInitials(String name) {
    if (name.trim().isEmpty || name == 'Staff Member') return 'EM';
    final parts = name.trim().split(' ').where((p) => p.isNotEmpty).toList();
    if (parts.length >= 2) return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    return parts[0].isNotEmpty ? parts[0][0].toUpperCase() : 'E';
  }

  List<Color> _getAvatarGradient(String name) {
    const gradients = [
      [Color(0xFF4338CA), Color(0xFF6366F1)],
      [Color(0xFF0284C7), Color(0xFF0EA5E9)],
      [Color(0xFF0F766E), Color(0xFF14B8A6)],
      [Color(0xFF7C3AED), Color(0xFF8B5CF6)],
      [Color(0xFFD97706), Color(0xFFF59E0B)],
      [Color(0xFFBE185D), Color(0xFFEC4899)],
    ];
    final hash = name.codeUnits.fold<int>(0, (prev, elem) => prev + elem);
    return gradients[hash % gradients.length];
  }

  Widget _buildInitialsWidget(String initials, List<Color> gradient) {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: gradient,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        initials,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w900,
          color: Colors.white,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  Future<void> _makeCall(BuildContext context, String rawPhone) async {
    final cleanPhone = rawPhone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (cleanPhone.isEmpty) return;
    final uri = Uri.parse('tel:$cleanPhone');
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
      } else {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not dial $cleanPhone: $e'),
            backgroundColor: const Color(0xFFE11D48),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final emp = employee;
    final initials = _getInitials(emp.name);
    final gradient = _getAvatarGradient(emp.name);
    final managerName = emp.resolveManagerName(allEmployees);

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 0.8),
      ),
      child: InkWell(
        onTap: onEdit,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // ─ 1. Avatar with guaranteed initials fallback & status badge
              Stack(
                alignment: Alignment.bottomRight,
                children: [
                  ClipOval(
                    child: (emp.avatarUrl != null && emp.avatarUrl!.isNotEmpty)
                        ? SecureImage(
                            url: AppUi.absoluteUrl(emp.avatarUrl),
                            width: 44,
                            height: 44,
                            fit: BoxFit.cover,
                            fallback: _buildInitialsWidget(initials, gradient),
                          )
                        : _buildInitialsWidget(initials, gradient),
                  ),
                  Positioned(
                    bottom: 0,
                    right: 0,
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: emp.isActive ? const Color(0xFF10B981) : const Color(0xFF94A3B8),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 12),

              // ─ 2. Information Stack (Name, Code, Dept, Manager, Phone)
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Row 1: Name + Badge # + Micro indicators
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            emp.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                              height: 1.2,
                            ),
                          ),
                        ),
                        const SizedBox(width: 5),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            '#${emp.employeeCode}',
                            style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ),
                        if (emp.isBiometricVerified) ...[
                          const SizedBox(width: 4),
                          const Icon(Icons.fingerprint_rounded, size: 12, color: Color(0xFF059669)),
                        ],
                        if (emp.isLinkedToUser) ...[
                          const SizedBox(width: 4),
                          const Icon(Icons.link_rounded, size: 12, color: Color(0xFF4338CA)),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),

                    // Row 2: Designation · Department
                    Text(
                      '${emp.designation} · ${emp.department}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF64748B),
                        fontWeight: FontWeight.w500,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 4),

                    // Row 3: Phone & Manager Name (Never raw ID '3')
                    Row(
                      children: [
                        if (emp.phone.isNotEmpty) ...[
                          InkWell(
                            onTap: () => _makeCall(context, emp.phone),
                            borderRadius: BorderRadius.circular(4),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.phone_in_talk_rounded, size: 11, color: Color(0xFF059669)),
                                  const SizedBox(width: 3),
                                  Text(
                                    emp.phone,
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      color: Color(0xFF059669),
                                      fontWeight: FontWeight.w700,
                                      decoration: TextDecoration.underline,
                                      decorationColor: Color(0xFF34D399),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Flexible(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                managerName == 'Direct Report to Top' ? Icons.shield_outlined : Icons.account_tree_outlined,
                                size: 11,
                                color: managerName == 'Direct Report to Top' ? const Color(0xFF94A3B8) : const Color(0xFF4338CA),
                              ),
                              const SizedBox(width: 3),
                              Flexible(
                                child: Text(
                                  managerName == 'Direct Report to Top' ? '— Direct Report to Top' : managerName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: managerName == 'Direct Report to Top' ? const Color(0xFF94A3B8) : const Color(0xFF4338CA),
                                    fontWeight: managerName == 'Direct Report to Top' ? FontWeight.w500 : FontWeight.w800,
                                    fontStyle: managerName == 'Direct Report to Top' ? FontStyle.italic : FontStyle.normal,
                                  ),
                                ),
                              ),
                              if (emp.leadsTeam) ...[
                                const SizedBox(width: 5),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF0FDF4),
                                    border: Border.all(color: const Color(0xFFBBF7D0)),
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.group_outlined, size: 9, color: Color(0xFF166534)),
                                      const SizedBox(width: 2),
                                      Text(
                                        'Leads (${emp.directReportsCount})',
                                        style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, color: Color(0xFF166534)),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(width: 8),

              // ─ 3. Right-side Clean Aligned Actions & Status
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Enroll Face Action Badge if Biometrics is Left
                  if (!emp.isBiometricVerified) ...[
                    GestureDetector(
                      onTap: onEnrollBiometrics,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 3),
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFBEB),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: const Color(0xFFFDE68A)),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.camera_alt_rounded, size: 9, color: Color(0xFFD97706)),
                            SizedBox(width: 3),
                            Text(
                              'Enroll Face',
                              style: TextStyle(
                                fontSize: 8.5,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFFD97706),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],

                  // Status Pill
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: emp.isActive ? const Color(0xFFECFDF5) : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      emp.isActive ? 'ACTIVE' : 'OFF',
                      style: TextStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.3,
                        color: emp.isActive ? const Color(0xFF059669) : const Color(0xFF94A3B8),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),

                  // Compact 3-dot popup menu
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: PopupMenuButton<String>(
                      icon: const Icon(Icons.more_vert_rounded, size: 18, color: Color(0xFF64748B)),
                      padding: EdgeInsets.zero,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      onSelected: (val) {
                        if (val == 'call') {
                          _makeCall(context, emp.phone);
                        } else if (val == 'enroll_bio') {
                          onEnrollBiometrics();
                        } else if (val == 'edit') {
                          onEdit();
                        } else if (val == 'delete') {
                          onDelete();
                        }
                      },
                      itemBuilder: (ctx) => [
                        if (emp.phone.isNotEmpty) ...[
                          PopupMenuItem(
                            value: 'call',
                            height: 36,
                            child: Row(
                              children: [
                                const Icon(Icons.phone_in_talk_rounded, size: 16, color: Color(0xFF059669)),
                                const SizedBox(width: 8),
                                Text('Call ${emp.phone}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF059669))),
                              ],
                            ),
                          ),
                          const PopupMenuDivider(height: 1),
                        ],
                        if (!emp.isBiometricVerified) ...[
                          const PopupMenuItem(
                            value: 'enroll_bio',
                            height: 36,
                            child: Row(
                              children: [
                                Icon(Icons.face_retouching_natural_rounded, size: 16, color: Color(0xFFD97706)),
                                SizedBox(width: 8),
                                Text('Enroll Face Biometrics', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFFD97706))),
                              ],
                            ),
                          ),
                          const PopupMenuDivider(height: 1),
                        ],
                        const PopupMenuItem(
                          value: 'edit',
                          height: 36,
                          child: Row(
                            children: [
                              Icon(Icons.edit_outlined, size: 16, color: Color(0xFF4338CA)),
                              SizedBox(width: 8),
                              Text('Edit Profile', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ),
                        const PopupMenuDivider(height: 1),
                        const PopupMenuItem(
                          value: 'delete',
                          height: 36,
                          child: Row(
                            children: [
                              Icon(Icons.delete_outline_rounded, size: 16, color: Color(0xFFE11D48)),
                              SizedBox(width: 8),
                              Text('Remove', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFFE11D48))),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

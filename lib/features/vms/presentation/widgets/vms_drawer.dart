import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../../providers/auth_provider.dart';
import '../../../../providers/vms_provider.dart';
import '../screens/gate_scan_screen.dart';
import '../screens/vms_kiosk_screen.dart';

class VmsDrawer extends StatelessWidget {
  final VoidCallback? onExitToPortal;

  const VmsDrawer({super.key, this.onExitToPortal});

  @override
  Widget build(BuildContext context) {
    final vmsProv = context.watch<VmsProvider>();
    final authProv = context.watch<AuthProvider>();
    final user = authProv.user;
    final rbac = authProv.rbac;
    final activeSection = vmsProv.activeSection;
    final pendingCount = vmsProv.totalPendingApprovals;
    final companyName = user?.companyName ?? 'Enterprise';

    return Drawer(
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            // 1. Compact Enterprise VMS Header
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
                    child: const Icon(Icons.badge_rounded, color: Colors.white, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Visitor Management',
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
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // 2. Navigation Menu Items
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                children: [
                  _buildDrawerItem(
                    context: context,
                    icon: Icons.calendar_month_rounded,
                    title: 'Visits & Passes',
                    subtitle: 'Scheduled & on-premise visitors',
                    isSelected: activeSection == 'visits',
                    count: vmsProv.totalVisits,
                    onTap: () {
                      vmsProv.setActiveSection('visits');
                      Navigator.pop(context);
                    },
                  ),
                  _buildDrawerItem(
                    context: context,
                    icon: Icons.verified_user_rounded,
                    title: 'Approvals Queue',
                    subtitle: 'Pending host decision',
                    isSelected: activeSection == 'approvals',
                    badgeCount: pendingCount,
                    accentColor: const Color(0xFFF59E0B),
                    onTap: () {
                      vmsProv.setActiveSection('approvals');
                      Navigator.pop(context);
                    },
                  ),
                  _buildDrawerItem(
                    context: context,
                    icon: Icons.people_alt_rounded,
                    title: rbac.canViewAllVisits ? 'Visitor Directory' : 'My Visitors',
                    subtitle: rbac.canViewAllVisits
                        ? 'Manage registered visitors'
                        : 'Saved & frequent visitor contacts',
                    isSelected: activeSection == 'visitors',
                    count: vmsProv.registeredVisitors.length,
                    onTap: () {
                      vmsProv.setActiveSection('visitors');
                      Navigator.pop(context);
                    },
                  ),
                  _buildDrawerItem(
                    context: context,
                    icon: Icons.insights_rounded,
                    title: 'Overview & Analytics',
                    subtitle: 'Peak hours, occupancy & reports',
                    isSelected: activeSection == 'overview',
                    onTap: () {
                      vmsProv.setActiveSection('overview');
                      Navigator.pop(context);
                    },
                  ),

                  // Operations & Station Enclave (Security, Reception, & Admins only)
                  if (rbac.canScanGatePass || rbac.canLaunchKioskMode) ...[
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Divider(color: Color(0xFFF1F5F9), thickness: 1.2),
                    ),

                    // Gate Scanner Action (Guards, Reception, Admins)
                    if (rbac.canScanGatePass)
                      _buildDrawerItem(
                        context: context,
                        icon: Icons.qr_code_scanner_rounded,
                        title: 'Scan Gate Pass',
                        subtitle: 'Camera check-in / check-out',
                        isSelected: false,
                        accentColor: const Color(0xFF0EA5E9),
                        onTap: () {
                          Navigator.pop(context);
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const GateScanScreen()),
                          );
                        },
                      ),

                    // Hardware Kiosk Station Mode (Admins only for manual station setup)
                    if (rbac.canLaunchKioskMode)
                      _buildDrawerItem(
                        context: context,
                        icon: Icons.tablet_mac_rounded,
                        title: 'HW Kiosk Station Mode',
                        subtitle: 'Full-screen gate terminal enclave',
                        isSelected: false,
                        accentColor: const Color(0xFF6366F1),
                        onTap: () {
                          Navigator.pop(context);
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const VmsKioskScreen()),
                          );
                        },
                      ),
                  ],
                ],
              ),
            ),

            // 3. Bottom Action: Return to Platform Hub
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
                          Navigator.pop(context); // pop VMS back to App Portal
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
                    'Bharatlytics VMS v1.0.0 · Production Grade',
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

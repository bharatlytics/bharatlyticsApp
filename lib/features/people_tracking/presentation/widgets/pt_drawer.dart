import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../providers/auth_provider.dart';
import '../../../../providers/people_tracking_provider.dart';

/// Side menu for the People Tracking & CCTV module. Mirrors VmsDrawer/HrmsDrawer.
class PtDrawer extends StatelessWidget {
  final VoidCallback? onExitToPortal;

  const PtDrawer({super.key, this.onExitToPortal});

  @override
  Widget build(BuildContext context) {
    final pt = context.watch<PeopleTrackingProvider>();
    final user = context.watch<AuthProvider>().user;
    final active = pt.activeSection;
    final stats = pt.cameraStats;

    void go(String section) {
      pt.setActiveSection(section);
      Navigator.pop(context);
    }

    return Drawer(
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            // 1. Header
            Container(
              width: double.infinity,
              padding: EdgeInsets.only(
                top: MediaQuery.of(context).padding.top + 16,
                bottom: 14,
                left: 18,
                right: 18,
              ),
              decoration: const BoxDecoration(
                color: Color(0xFF0C2D48),
                borderRadius: BorderRadius.only(topRight: Radius.circular(24)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF0284C7), Color(0xFF38BDF8)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Icon(Icons.videocam_rounded, color: Colors.white, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'People Tracking & CCTV',
                          style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          user?.companyName ?? 'Enterprise',
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // 2. Sections
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                children: [
                  _item(
                    icon: Icons.space_dashboard_rounded,
                    title: 'Overview',
                    subtitle: 'Headcount, camera health & activity',
                    selected: active == 'overview',
                    onTap: () => go('overview'),
                  ),
                  _item(
                    icon: Icons.videocam_rounded,
                    title: 'Live Cameras',
                    subtitle: 'Monitor wall & feed health',
                    selected: active == 'cameras',
                    count: stats.total,
                    badgeCount: stats.offline,
                    onTap: () => go('cameras'),
                  ),
                  _item(
                    icon: Icons.compare_arrows_rounded,
                    title: 'In / Out Report',
                    subtitle: 'First in, last out & time on site',
                    selected: active == 'presence',
                    count: pt.summary.totalPeople,
                    onTap: () => go('presence'),
                  ),
                  _item(
                    icon: Icons.face_retouching_natural_rounded,
                    title: 'Detections Log',
                    subtitle: 'Every face-recognition sighting',
                    selected: active == 'events',
                    onTap: () => go('events'),
                  ),
                  _item(
                    icon: Icons.layers_rounded,
                    title: 'Zones & Occupancy',
                    subtitle: 'Area-wise in/out (last 24h)',
                    selected: active == 'zones',
                    onTap: () => go('zones'),
                  ),
                ],
              ),
            ),

            // 3. Exit to portal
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
                          Navigator.pop(context); // back to App Portal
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
                                  Text('Exit to Platform Hub',
                                      style: TextStyle(
                                          fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                                  Text('Return to all organization apps',
                                      style: TextStyle(fontSize: 10, color: Color(0xFF64748B))),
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
                    'Bharatlytics People Tracking v1.0.0',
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

  Widget _item({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool selected,
    required VoidCallback onTap,
    int? count,
    int? badgeCount,
  }) {
    const accent = Color(0xFF0369A1);
    final color = selected ? accent : const Color(0xFF475569);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: selected ? const Color(0xFFE0F2FE) : Colors.transparent,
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
                    color: selected ? accent : color.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, size: 20, color: selected ? Colors.white : color),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: selected ? FontWeight.w900 : FontWeight.w700,
                            color: const Color(0xFF1E293B),
                          )),
                      Text(subtitle, style: const TextStyle(fontSize: 10, color: Color(0xFF64748B))),
                    ],
                  ),
                ),
                if (badgeCount != null && badgeCount > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: const Color(0xFFE11D48), borderRadius: BorderRadius.circular(10)),
                    child: Text('$badgeCount down',
                        style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w900)),
                  )
                else if (count != null && count > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(8)),
                    child: Text('$count',
                        style: const TextStyle(color: Color(0xFF64748B), fontSize: 10, fontWeight: FontWeight.w700)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

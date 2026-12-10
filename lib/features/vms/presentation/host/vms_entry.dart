import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/services/notification_service.dart';
import '../../../../providers/auth_provider.dart';
import '../../../../providers/vms_provider.dart';
import '../screens/vms_dashboard_screen.dart';
import 'host_visits_screen.dart';

/// Number of open host screens (an open one handles taps itself).
int hostVisitsScreensOpen = 0;

/// Opens Visitor Management for the signed-in user.
///
/// Everyone lands on their personal host view ("My Visitors"), which only ever
/// contains their own visitors and approvals (server-enforced `scope=mine`).
/// Users with company-wide VMS rights get a "Gate operations" action there that
/// opens the full operations dashboard via [openGateOperations].
void openVmsHome(BuildContext context, {String? focusVisitId}) {
  Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => _Counted(child: HostVisitsScreen(focusVisitId: focusVisitId)),
  ));
}

/// Company-wide gate / admin dashboard. Callers must check `rbac.canViewAllVisits`.
void openGateOperations(BuildContext context, {String? initialSection}) {
  if (initialSection != null) {
    context.read<VmsProvider>().setActiveSection(initialSection);
  }
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => const VmsDashboardScreen()));
}

/// Routes a notification tap. VMS notifications open either the company gate operations
/// approvals or the personal host view focused on the visit.
void routeNotificationTap(BuildContext context, NotificationTap tap) {
  final auth = context.read<AuthProvider>();
  if (!auth.isAuthenticated || auth.user?.isDevice == true) return;
  if (tap.moduleId.toLowerCase().contains('vms')) {
    final rbac = auth.rbac;
    final url = (tap.actionUrl ?? '').toLowerCase();
    final kind = (tap.kind ?? '').toLowerCase();
    final isGateNotice = kind == 'gate_notice' ||
        kind == 'watchlist_alert' ||
        url.contains('watchlist') ||
        url.contains('approval') ||
        (tap.visitId == null || tap.visitId!.trim().isEmpty);
    final isApproval = kind == 'approval_required' || url.contains('approval');

    // If the user has permission to view all visits/approvals, gate notices and
    // unassigned approval alerts must route directly to Gate Operations Approvals
    // queue rather than a personal host screen.
    if (rbac.canViewAllVisits && (isGateNotice || isApproval)) {
      openGateOperations(context, initialSection: 'approvals');
      return;
    }

    if (hostVisitsScreensOpen > 0) return; // the open screen focuses the visit
    openVmsHome(context, focusVisitId: tap.visitId);
  }
}

class _Counted extends StatefulWidget {
  final Widget child;
  const _Counted({required this.child});
  @override
  State<_Counted> createState() => _CountedState();
}

class _CountedState extends State<_Counted> {
  late final bool _isHost = widget.child is HostVisitsScreen;
  @override
  void initState() {
    super.initState();
    if (_isHost) hostVisitsScreensOpen++;
  }

  @override
  void dispose() {
    if (_isHost) hostVisitsScreensOpen--;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../../vms/presentation/host/vms_entry.dart';
import '../../../../core/config/app_config.dart';
import '../../../../core/platform/client_platform.dart';
import '../../../../core/security/rbac_policy.dart';
import '../../../../core/services/notification_service.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../models/user_model.dart';
import '../../../../providers/auth_provider.dart';
import '../../../../widgets/app_version_tile.dart';
import '../../../auth/presentation/screens/login_screen.dart';
import '../../../employees/presentation/screens/employee_list_screen.dart';
import '../../../hrms/presentation/screens/hrms_dashboard_screen.dart';
import '../../../vms/presentation/screens/vms_dashboard_screen.dart';
import '../../../vms/presentation/screens/vms_kiosk_screen.dart';
import '../../../../providers/vms_provider.dart';
import '../../../../providers/employee_provider.dart';
import '../../../../providers/people_tracking_provider.dart';
import '../../../people_tracking/presentation/screens/pt_home_screen.dart';

class AppPortalScreen extends StatefulWidget {
  const AppPortalScreen({super.key});

  @override
  State<AppPortalScreen> createState() => _AppPortalScreenState();
}

class _AppPortalScreenState extends State<AppPortalScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        final auth = context.read<AuthProvider>();
        // Edge node and kiosk station accounts are strictly locked to Kiosk mode
        if (auth.user?.isDevice == true ||
            auth.user?.role == 'device_kiosk' ||
            auth.user?.role == 'kiosk') {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => const VmsKioskScreen()),
          );
          return;
        }
        if (auth.user != null) {
          final vms = context.read<VmsProvider>();
          vms.updateRbac(RbacPolicy(auth.user));
          if (!RbacPolicy(auth.user).isDevice) vms.fetchMine(isSilent: true);
        }
        // Notification taps → open the visit (also the tap that launched the app).
        _tapSub = NotificationService.taps.listen((t) {
          if (mounted) routeNotificationTap(context, t);
        });
        final launchTap = NotificationService().takePendingLaunchTap();
        if (launchTap != null) routeNotificationTap(context, launchTap);
        // Keep the Visitors badge live as approvals come and go.
        NotificationService().vmsRevision.addListener(_onVmsChange);
      } catch (_) {}
    });
  }

  StreamSubscription<NotificationTap>? _tapSub;

  void _onVmsChange() {
    if (!mounted) return;
    context.read<VmsProvider>().fetchMine(isSilent: true);
  }

  @override
  void dispose() {
    _tapSub?.cancel();
    NotificationService().vmsRevision.removeListener(_onVmsChange);
    super.dispose();
  }

  void _handleSignOut() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.logout_rounded, color: Color(0xFFE11D48), size: 22),
            SizedBox(width: 8),
            Text('Sign Out', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          ],
        ),
        content: const Text(
          'Are you sure you want to terminate this active mobile session?',
          style: TextStyle(fontSize: 13, color: Color(0xFF475569)),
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
              try {
                context.read<EmployeeProvider>().clearWorkforce();
              } catch (_) {}
              await context.read<AuthProvider>().logout();
              if (mounted) {
                Navigator.of(context).pushAndRemoveUntil(
                  MaterialPageRoute(builder: (_) => const LoginScreen()),
                  (route) => false,
                );
              }
            },
            child: const Text('Sign Out', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  void _handleLaunchApp(AccessibleApp app) {
    if (app.id == 'vms_gatekeeper') {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const VmsDashboardScreen()),
      );
      return;
    }
    if (app.id == 'hrms_attendance' || app.id == 'hrms') {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const HrmsDashboardScreen()),
      );
      return;
    }
    if (app.id == 'employees_directory' || app.id == 'hrms_directory') {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const EmployeeListScreen()),
      );
      return;
    }
    if (app.id == 'cctv_vision' || app.id == 'people_tracking') {
      context.read<PeopleTrackingProvider>().setActiveSection('overview');
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const PtHomeScreen()),
      );
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(app.icon, color: Colors.white, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Launching ${app.title}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        backgroundColor: app.accentGradientStart,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Widget _buildCompanyLogo(String? logoUrl, String companyName, {double size = 38}) {
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(5),
        // Logos uploaded as data URLs can't go through Image.network.
        child: (logoUrl != null && logoUrl.startsWith('data:image') && logoUrl.contains('base64,'))
            ? Image.memory(
                base64Decode(logoUrl.substring(logoUrl.indexOf('base64,') + 7)),
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => _buildFallbackInitials(companyName),
              )
            : (logoUrl != null && logoUrl.isNotEmpty)
            ? Image.network(
                logoUrl,
                headers: ClientPlatform.imageHeaders(AppConfig.appVersion),
                fit: BoxFit.contain,
                // A tenant logo that fails to load shows the tenant's initials, never
                // the platform emblem (which looked like "the logo isn't set").
                errorBuilder: (_, __, ___) => _buildFallbackInitials(companyName),
              )
            : Image.asset(
                'assets/images/platform_logo.png',
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => _buildFallbackInitials(companyName),
              ),
      ),
    );
  }

  Widget _buildFallbackInitials(String name) {
    final initials = name.trim().isNotEmpty
        ? name.trim().split(' ').map((w) => w.isNotEmpty ? w[0] : '').take(2).join()
        : 'CO';
    return Center(
      child: Text(
        initials.toUpperCase(),
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = context.watch<AuthProvider>();
    final user = authProvider.user;

    // Edge nodes / kiosk devices must NEVER access the platform portal.
    // Lock them exclusively to the dedicated kiosk screen.
    if (user?.isDevice == true ||
        user?.role == 'device_kiosk' ||
        user?.role == 'kiosk' ||
        user?.role == 'security_guard') {
      return const VmsKioskScreen();
    }

    final allApps = user?.allMarketplaceApps ?? const <AccessibleApp>[];
    final authorizedApps = allApps.where((a) => a.isAuthorized).toList();
    final companyName = user?.companyName ?? 'Enterprise Portal';
    final displayName = user?.name.isNotEmpty == true ? user!.name : 'Enterprise User';

    final firstName = displayName.split(' ').first;
    final displayRole = user?.primaryDisplayRole ?? (user?.designation ?? 'Platform Member');
    final dept = user?.department?.trim();
    final hasDept = dept != null && dept.isNotEmpty && dept != displayRole;
    final roleSubtitle = hasDept ? '$displayRole · $dept' : displayRole;

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: const Color(0xFFF8FAFC),
      drawer: _buildNavigationDrawer(context, user, authProvider),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 1,
        titleSpacing: 10,
        leading: InkWell(
          onTap: () => _scaffoldKey.currentState?.openDrawer(),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.only(left: 12, top: 8, bottom: 8),
            child: _buildCompanyLogo(user?.companyLogo, companyName, size: 40),
          ),
        ),
        title: InkWell(
          onTap: () => _scaffoldKey.currentState?.openDrawer(),
          borderRadius: BorderRadius.circular(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                companyName.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.3,
                  color: Color(0xFF0F172A),
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 5,
                    height: 5,
                    decoration: const BoxDecoration(
                      color: Color(0xFF10B981),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Flexible(
                    child: Text(
                      'Enterprise Portal',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.3,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          // Notification Bell with unread badge
          Consumer<NotificationService>(
            builder: (context, notifService, _) {
              final count = notifService.unreadCount;
              return IconButton(
                padding: const EdgeInsets.all(6),
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                visualDensity: VisualDensity.compact,
                onPressed: () => _showNotificationsSheet(context),
                icon: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const Icon(Icons.notifications_none_rounded, color: Color(0xFF334155), size: 21),
                    if (count > 0)
                      Positioned(
                        right: -3,
                        top: -3,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: const Color(0xFFE11D48),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.white, width: 1.5),
                          ),
                          constraints: const BoxConstraints(minWidth: 15, minHeight: 15),
                          child: Text(
                            count > 9 ? '9+' : '$count',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 8,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                tooltip: 'Notifications',
              );
            },
          ),

          // Profile avatar chip that opens full user details
          InkWell(
            onTap: () => _showUserProfileBottomSheet(context, user, authProvider),
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Stack(
                alignment: Alignment.bottomRight,
                children: [
                  Container(
                    padding: const EdgeInsets.all(1.5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: const Color(0xFF10B981), width: 1.5),
                    ),
                    child: AppUi.avatar(user?.avatarUrl, displayName, radius: 16, color: const Color(0xFF4338CA)),
                  ),
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. High-Tech AI Neural Identity Command Center
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF070B14), Color(0xFF0F172A), Color(0xFF1E1B4B)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: const Color(0xFF6366F1).withValues(alpha: 0.38), width: 1.2),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF4F46E5).withValues(alpha: 0.20),
                      blurRadius: 20,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    'Welcome, $firstName',
                                    style: const TextStyle(
                                      fontSize: 17.5,
                                      fontWeight: FontWeight.w900,
                                      color: Colors.white,
                                      letterSpacing: -0.2,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  const Icon(Icons.auto_awesome, size: 14, color: Color(0xFF38BDF8)),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                roleSubtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: Color(0xFF94A3B8),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        // Biometrics active chip with pulsing radar beacon
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981).withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.5)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircleAvatar(radius: 3, backgroundColor: Color(0xFF10B981)),
                              SizedBox(width: 5),
                              Text(
                                'ACTIVE',
                                style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.4,
                                  color: Color(0xFF34D399),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Clean, Professional Employee Details Bar
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A).withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF334155).withValues(alpha: 0.5)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.badge_outlined, size: 14, color: Color(0xFF60A5FA)),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              user?.cleanEmployeeCode != null
                                  ? 'Employee ID: ${user!.cleanEmployeeCode}'
                                  : (user?.linkedEmployeeName ?? displayName),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF93C5FD),
                              ),
                            ),
                          ),
                          InkWell(
                            onTap: () => _showUserProfileBottomSheet(context, user, authProvider),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'My Account',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF38BDF8),
                                  ),
                                ),
                                SizedBox(width: 2),
                                Icon(Icons.chevron_right_rounded, size: 14, color: Color(0xFF38BDF8)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 20),

              // 2. Section Header: Authorized Platform Apps (Strictly User-Permitted)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.check_circle_rounded, size: 15, color: Color(0xFF10B981)),
                      SizedBox(width: 6),
                      Text(
                        'MY APPLICATIONS',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.8,
                          color: Color(0xFF1E293B),
                        ),
                      ),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFECFDF5),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircleAvatar(radius: 2.5, backgroundColor: Color(0xFF10B981)),
                        const SizedBox(width: 4),
                        Text(
                          '${authorizedApps.length} AVAILABLE',
                          style: const TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF047857),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // 3. Authorized Apps Display (Primary Launcher Card or Grid)
              if (authorizedApps.isEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.apps_outlined, size: 40, color: Color(0xFF94A3B8)),
                        SizedBox(height: 12),
                        Text(
                          'No Applications Assigned',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Please contact your organization administrator to assign applications to your account.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                )
              else
                _buildOsAppLauncher(authorizedApps),

              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  /// High-Tech OS-Style App Springboard Launcher
  Widget _buildOsAppLauncher(List<AccessibleApp> apps) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.03),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: apps.length,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 4,
          childAspectRatio: 0.78,
          crossAxisSpacing: 6,
          mainAxisSpacing: 16,
        ),
        itemBuilder: (context, index) {
          final app = apps[index];
          return _buildOsAppIcon(app);
        },
      ),
    );
  }

  Widget _buildOsAppIcon(AccessibleApp app) {
    final isAuth = app.isAuthorized;

    // Reactive notification badge count
    int badgeCount = 0;
    try {
      final notif = context.watch<NotificationService>();
      badgeCount += notif.getUnreadCountForApp(app.id);
    } catch (_) {}

    if (app.id.toLowerCase().contains('vms')) {
      try {
        final vms = context.watch<VmsProvider>();
        badgeCount += vms.myApprovals.length;
      } catch (_) {}
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          if (isAuth) {
            _handleLaunchApp(app);
          } else {
            final auth = context.read<AuthProvider>();
            _showRestrictedAppModal(context, app, auth.user);
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Squircle OS Emblem with Badge
              Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      gradient: isAuth
                          ? LinearGradient(
                              colors: [app.accentGradientStart, app.accentGradientEnd],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            )
                          : const LinearGradient(
                              colors: [Color(0xFFF1F5F9), Color(0xFFE2E8F0)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                      borderRadius: BorderRadius.circular(16),
                      border: isAuth ? null : Border.all(color: const Color(0xFFCBD5E1)),
                      boxShadow: isAuth
                          ? [
                              BoxShadow(
                                color: app.accentGradientStart.withValues(alpha: 0.35),
                                blurRadius: 10,
                                offset: const Offset(0, 4),
                              ),
                            ]
                          : null,
                    ),
                    child: Icon(
                      app.icon,
                      color: isAuth ? Colors.white : const Color(0xFF64748B),
                      size: 28,
                    ),
                  ),

                  // Notification Badge on top right of the OS app icon
                  if (isAuth && badgeCount > 0)
                    Positioned(
                      top: -4,
                      right: -4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                        constraints: const BoxConstraints(minWidth: 19, minHeight: 19),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE11D48),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.white, width: 1.8),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFE11D48).withValues(alpha: 0.45),
                              blurRadius: 5,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Center(
                          child: Text(
                            badgeCount > 99 ? '99+' : '$badgeCount',
                            style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                              height: 1.0,
                            ),
                          ),
                        ),
                      ),
                    ),

                  // Lock indicator if app is restricted
                  if (!isAuth)
                    Positioned(
                      top: -3,
                      right: -3,
                      child: Container(
                        padding: const EdgeInsets.all(3.5),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                        child: const Icon(Icons.lock_rounded, size: 9, color: Colors.white),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 7),

              // Title underneath
              Text(
                app.displayName,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: isAuth ? const Color(0xFF1E293B) : const Color(0xFF64748B),
                  height: 1.15,
                ),
              ),
              if (!isAuth) ...[
                const SizedBox(height: 2),
                const Text(
                  'LOCKED',
                  style: TextStyle(fontSize: 8, fontWeight: FontWeight.w900, color: Color(0xFF94A3B8), letterSpacing: 0.3),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// User-Friendly Modal for Locked Enterprise Apps
  void _showRestrictedAppModal(BuildContext context, AccessibleApp app, UserModel? user) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(22),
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
            const SizedBox(height: 18),

            // App Identity Header
            Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [app.accentGradientStart, app.accentGradientEnd],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(app.icon, color: Colors.white, size: 26),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        app.title,
                        style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                      ),
                      const SizedBox(height: 2),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF1F2),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: const Color(0xFFFDA4AF)),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.lock_rounded, size: 10, color: Color(0xFFE11D48)),
                            SizedBox(width: 4),
                            Text(
                              'ACCESS REQUIRED',
                              style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w900, color: Color(0xFFE11D48)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              app.description,
              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), height: 1.35),
            ),
            const SizedBox(height: 16),

            // Employee Account & Access Info Card
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                children: [
                  _buildPolicyRow('Account', user?.name ?? 'Rajiv Kumar'),
                  const SizedBox(height: 6),
                  _buildPolicyRow('Department', user?.department ?? 'Human Resources'),
                  const SizedBox(height: 6),
                  _buildPolicyRow('Access Status', 'Not provisioned for your account'),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // Action: Request Access
            ElevatedButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Row(
                      children: [
                        const Icon(Icons.check_circle_rounded, color: Colors.white, size: 18),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Access request for ${app.title} submitted to your administrator',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                    backgroundColor: const Color(0xFF0F172A),
                    behavior: SnackBarBehavior.floating,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                );
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF4338CA),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('Request IAM Provisioning', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
            ),
          ],
        ),
      ),
    );
  }

  static Widget _buildPolicyRow(String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 110,
          child: Text(
            label,
            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
          ),
        ),
      ],
    );
  }

  void _showUserProfileBottomSheet(BuildContext context, UserModel? user, AuthProvider auth) {
    final displayName = user?.name.isNotEmpty == true ? user!.name : 'Enterprise User';
    final displayEmail = user?.email.isNotEmpty == true ? user!.email : '';
    final userRoles = user?.userFriendlyRoles ?? ['Platform Member'];
    final primaryRole = user?.primaryDisplayRole ?? 'Platform Member';
    final userDept = user?.department?.trim();
    final hasUserDept = userDept != null && userDept.isNotEmpty && userDept != primaryRole;
    final designationSubtitle = hasUserDept ? '$primaryRole · $userDept' : primaryRole;
    final linkedEmp = user?.linkedEmployeeName?.trim();
    final cleanCode = user?.cleanEmployeeCode;
    final linkedEmpDisplay = cleanCode != null ? '$linkedEmp (#$cleanCode)' : linkedEmp;
    final List<Map<String, dynamic>> rawSessions = [];
    if (user?.activeSessions.isNotEmpty == true) {
      rawSessions.addAll(user!.activeSessions.map((s) => Map<String, dynamic>.from(s)));
    } else {
      rawSessions.add({
        'deviceType': 'Mobile App (${Platform.operatingSystem})',
        'deviceName': 'Mobile Application',
        'os': Platform.operatingSystem,
        'location': '',
        'isCurrent': true,
        'status': 'Active now',
      });
    }

    // Deduplicate active sessions so each unique device or physical client only appears once
    final Map<String, Map<String, dynamic>> dedupedMap = {};
    for (final s in rawSessions) {
      final key = (s['deviceId']?.toString().isNotEmpty == true)
          ? s['deviceId'].toString()
          : '${s['deviceType']}_${s['ip']}_${s['os']}';
      if (!dedupedMap.containsKey(key)) {
        dedupedMap[key] = s;
      }
    }
    final sessions = dedupedMap.values.toList();

    final hasCurrent = sessions.any((s) => s['isCurrent'] == true);
    if (!hasCurrent && sessions.isNotEmpty) {
      final mobIdx = sessions.indexWhere((s) => s['deviceType']?.toString().toLowerCase().contains('mobile') == true);
      if (mobIdx != -1) {
        sessions[mobIdx]['isCurrent'] = true;
      } else {
        sessions[0]['isCurrent'] = true;
      }
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.65,
        minChildSize: 0.40,
        maxChildSize: 0.88,
        expand: false,
        builder: (_, scrollController) => SingleChildScrollView(
          controller: scrollController,
          padding: const EdgeInsets.all(20),
          child: Column(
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

              // User Header
              Row(
                children: [
                  AppUi.avatar(user?.avatarUrl, displayName, radius: 26, color: const Color(0xFF4338CA)),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          displayName,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                        ),
                        Text(
                          displayEmail,
                          style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEEF2FF),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                user?.companyCode ?? 'ENT',
                                style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF4338CA)),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              user?.companyName ?? 'Enterprise Organization',
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF475569)),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 18),
              const Divider(height: 1, color: Color(0xFFE2E8F0)),
              const SizedBox(height: 16),

              // Profile Overview Card
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  children: [
                    _buildProfileInfoRow(
                      icon: Icons.badge_outlined,
                      label: 'Designation & Department',
                      value: designationSubtitle,
                    ),
                    if (linkedEmp != null && linkedEmp.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      _buildProfileInfoRow(
                        icon: Icons.person_outline_rounded,
                        label: 'Linked Employee',
                        value: linkedEmpDisplay!,
                      ),
                    ],
                    const SizedBox(height: 10),
                    _buildProfileInfoRow(
                      icon: Icons.fingerprint_rounded,
                      label: 'Biometric Authentication',
                      value: user?.biometricsActive == true ? 'Enrolled & Active' : 'Not Configured',
                      valueColor: user?.biometricsActive == true ? const Color(0xFF059669) : const Color(0xFF64748B),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 18),

              // Assigned IAM Roles & Permissions (Clean Badges, No Mongo IDs)
              const Text(
                'ASSIGNED ROLES & PERMISSIONS',
                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF64748B), letterSpacing: 0.5),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: userRoles.map((role) {
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEEF2FF),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFC7D2FE)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.shield_outlined, size: 13, color: Color(0xFF4338CA)),
                        const SizedBox(width: 5),
                        Text(
                          role,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF4338CA)),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),

              const SizedBox(height: 20),

              // Attached Devices & Sessions
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'ACTIVE SESSIONS',
                    style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF64748B), letterSpacing: 0.5),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFECFDF5),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${sessions.length} ACTIVE',
                      style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, color: Color(0xFF047857)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              ...sessions.map((sess) {
                final isCurr = sess['isCurrent'] == true || (sess['deviceId'] != null && sess['deviceId'] == auth.deviceId);
                final isMob = sess['deviceType']?.toString().toLowerCase().contains('mobile') == true;
                final browser = sess['browser']?.toString() ?? '';
                final os = sess['os']?.toString() ?? (isMob ? 'Mobile' : 'Desktop OS');
                final devName = sess['deviceName']?.toString() ??
                    (isMob
                        ? 'Mobile Application'
                        : (browser.isNotEmpty ? '$browser on $os' : 'Web Portal Console'));
                final rawLoc = sess['location'] is Map
                    ? '${(sess['location'] as Map)['city'] ?? ''}, ${(sess['location'] as Map)['region'] ?? ''}'.trim().replaceAll(RegExp(r'^,\s*|,\s*$'), '')
                    : (sess['location']?.toString() ?? '');
                final cleanLoc = rawLoc.isNotEmpty ? rawLoc.replaceAll(RegExp(r'\s*\([^)]*\)'), '').trim() : '';

                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isCurr ? const Color(0xFFF8FAFC) : Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: isCurr ? const Color(0xFFCBD5E1) : const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: isCurr ? const Color(0xFFEEF2FF) : const Color(0xFFF1F5F9),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          isMob ? Icons.smartphone_rounded : Icons.laptop_rounded,
                          color: isCurr ? const Color(0xFF4338CA) : const Color(0xFF64748B),
                          size: 18,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              devName,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              cleanLoc.isNotEmpty ? '$os · $cleanLoc' : os,
                              style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: isCurr ? const Color(0xFFECFDF5) : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          isCurr ? 'THIS DEVICE' : 'ACTIVE',
                          style: TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w800,
                            color: isCurr ? const Color(0xFF047857) : const Color(0xFF64748B),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),

              const SizedBox(height: 18),

              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFFFF1F2),
                  foregroundColor: const Color(0xFFE11D48),
                  elevation: 0,
                  side: const BorderSide(color: Color(0xFFFECDD3)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(Icons.logout_rounded, size: 16),
                label: const Text('Sign Out Session', style: TextStyle(fontWeight: FontWeight.w800)),
                onPressed: () {
                  Navigator.of(ctx).pop();
                  _handleSignOut();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProfileInfoRow({
    required IconData icon,
    required String label,
    required String value,
    Color? valueColor,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: const Color(0xFF64748B)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(fontSize: 10, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 1),
              Text(
                value,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: valueColor ?? const Color(0xFF0F172A)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _showNotificationsSheet(BuildContext context) {
    // Silently refresh notifications from backend when sheet opens
    context.read<NotificationService>().fetchNotifications(isSilent: true);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.70,
        minChildSize: 0.45,
        maxChildSize: 0.90,
        expand: false,
        builder: (_, scrollController) => Consumer2<NotificationService, AuthProvider>(
          builder: (context, notifService, authProvider, _) {
            final items = notifService.notifications;
            final user = authProvider.user;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Top Handle
                const SizedBox(height: 12),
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

                // Header
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.notifications_active_rounded, color: Color(0xFF4338CA), size: 22),
                          const SizedBox(width: 8),
                          const Text(
                            'Notifications',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                          ),
                          if (notifService.unreadCount > 0) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFFE11D48),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '${notifService.unreadCount} NEW',
                                style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w900, color: Colors.white),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (items.isNotEmpty)
                        TextButton(
                          onPressed: () => notifService.markAllAsRead(),
                          child: const Text('Mark all read', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF4338CA))),
                        ),
                    ],
                  ),
                ),

                const SizedBox(height: 8),
                const Divider(height: 1, color: Color(0xFFE2E8F0)),

                // Notifications List
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () => notifService.fetchNotifications(),
                    child: items.isEmpty
                        ? Center(
                            child: SingleChildScrollView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: const EdgeInsets.all(24.0),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(18),
                                    decoration: const BoxDecoration(
                                      color: Color(0xFFF1F5F9),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(Icons.notifications_off_outlined, size: 40, color: Color(0xFF94A3B8)),
                                  ),
                                  const SizedBox(height: 14),
                                  const Text(
                                    'No notifications yet',
                                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF1E293B)),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    'Centralized dispatch for ${user?.name ?? 'Rajiv Kumar'}.\nAll alerts from organization apps will appear here.',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), height: 1.4),
                                  ),
                                  const SizedBox(height: 16),
                                  OutlinedButton.icon(
                                    onPressed: () => notifService.fetchNotifications(),
                                    icon: const Icon(Icons.sync_rounded, size: 16),
                                    label: const Text('Refresh', style: TextStyle(fontWeight: FontWeight.w700)),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: const Color(0xFF4338CA),
                                      side: const BorderSide(color: Color(0xFFC7D2FE)),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : ListView.separated(
                            controller: scrollController,
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            itemCount: items.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 8),
                            itemBuilder: (ctx, i) {
                              final n = items[i];
                              final timeStr = DateFormat('hh:mm a · dd MMM').format(n.timestamp);

                              IconData icon = Icons.notifications_rounded;
                              Color iconColor = const Color(0xFF4338CA);
                              Color bgColor = const Color(0xFFEEF2FF);

                              if (n.type.contains('vms')) {
                                icon = Icons.badge_outlined;
                                iconColor = const Color(0xFF6366F1);
                                bgColor = const Color(0xFFEEF2FF);
                              } else if (n.type.contains('cctv')) {
                                icon = Icons.videocam_outlined;
                                iconColor = const Color(0xFFE11D48);
                                bgColor = const Color(0xFFFFF1F2);
                              } else if (n.type.contains('attendance') || n.type.contains('hrms')) {
                                icon = Icons.access_time_rounded;
                                iconColor = const Color(0xFF059669);
                                bgColor = const Color(0xFFECFDF5);
                              } else if (n.type.contains('room')) {
                                icon = Icons.meeting_room_outlined;
                                iconColor = const Color(0xFF2563EB);
                                bgColor = const Color(0xFFEFF6FF);
                              }

                              final moduleLabel = n.moduleName ??
                                  (n.type.contains('vms')
                                      ? 'Visitor Management'
                                      : (n.type.contains('cctv') ? 'CCTV Alert' : null));

                              return InkWell(
                                onTap: () {
                                  if (n.isVms) {
                                    Navigator.of(context).pop(); // close the sheet
                                    notifService.openNotification(n); // → opens the visit
                                  } else {
                                    notifService.markAsRead(n.id);
                                  }
                                },
                                borderRadius: BorderRadius.circular(10),
                                child: Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: n.isRead ? Colors.white : const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: n.isRead ? const Color(0xFFE2E8F0) : const Color(0xFFC7D2FE),
                                      width: n.isRead ? 1 : 1.5,
                                    ),
                                  ),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(8),
                                        decoration: BoxDecoration(
                                          color: bgColor,
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Icon(icon, color: iconColor, size: 18),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            if (moduleLabel != null) ...[
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                                decoration: BoxDecoration(
                                                  color: bgColor,
                                                  borderRadius: BorderRadius.circular(4),
                                                ),
                                                child: Text(
                                                  moduleLabel.toUpperCase(),
                                                  style: TextStyle(
                                                    fontSize: 8,
                                                    fontWeight: FontWeight.w800,
                                                    color: iconColor,
                                                    letterSpacing: 0.3,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(height: 3),
                                            ],
                                            Row(
                                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    n.title,
                                                    style: TextStyle(
                                                      fontSize: 12.5,
                                                      fontWeight: n.isRead ? FontWeight.w700 : FontWeight.w900,
                                                      color: const Color(0xFF0F172A),
                                                    ),
                                                  ),
                                                ),
                                                if (!n.isRead)
                                                  Container(
                                                    width: 7,
                                                    height: 7,
                                                    decoration: const BoxDecoration(
                                                      color: Color(0xFF4338CA),
                                                      shape: BoxShape.circle,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                            const SizedBox(height: 3),
                                            Text(
                                              n.body,
                                              style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                                            ),
                                            const SizedBox(height: 6),
                                            Text(
                                              timeStr,
                                              style: const TextStyle(fontSize: 9.5, color: Color(0xFF94A3B8), fontWeight: FontWeight.w600),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildNavigationDrawer(BuildContext context, UserModel? user, AuthProvider auth) {
    final companyName = user?.companyName ?? 'Enterprise Organization';

    return Drawer(
      backgroundColor: Colors.white,
      elevation: 16,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 1. Drawer Header (Enterprise Tenant Only - Company Identity)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: Row(
                children: [
                  _buildCompanyLogo(user?.companyLogo, companyName, size: 44),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                companyName.toUpperCase(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.white,
                                  letterSpacing: 0.3,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: const Color(0xFF4338CA),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                user?.companyCode ?? (user?.companyInitials ?? 'ENT'),
                                style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w900, color: Colors.white),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'Enterprise Operating System',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF94A3B8),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // 2. Navigation Items List (Platform workspace menu matching web dashboard)
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                children: [
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Text(
                      'PLATFORM WORKSPACE',
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF94A3B8), letterSpacing: 0.8),
                    ),
                  ),

                  // Mobile Operations Hub (Home)
                  _buildDrawerTile(
                    icon: Icons.dashboard_rounded,
                    title: 'Operations Hub',
                    subtitle: 'Home & active applications',
                    isSelected: true,
                    onTap: () {
                      Navigator.of(context).pop(); // Close drawer
                    },
                  ),

                  // Workforce & Employee Directory (CRUD)
                  _buildDrawerTile(
                    icon: Icons.people_alt_rounded,
                    title: 'Employees',
                    subtitle: 'Workforce directory, profiles & IAM roles',
                    badge: 'HR MASTER',
                    badgeColor: const Color(0xFF4338CA),
                    onTap: () {
                      Navigator.of(context).pop(); // Close drawer
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const EmployeeListScreen()),
                      );
                    },
                  ),

                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    child: Divider(height: 1, color: Color(0xFFE2E8F0)),
                  ),

                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Text(
                      'ACCOUNT & SECURITY',
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF94A3B8), letterSpacing: 0.8),
                    ),
                  ),

                  // User Profile & IAM
                  _buildDrawerTile(
                    icon: Icons.account_circle_outlined,
                    title: 'My Profile & Roles',
                    subtitle: 'View assigned roles & account details',
                    onTap: () {
                      Navigator.of(context).pop();
                      _showUserProfileBottomSheet(context, user, auth);
                    },
                  ),
                ],
              ),
            ),

            // 3. Drawer Bottom Session & Logout Bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: const BoxDecoration(
                color: Color(0xFFF8FAFC),
                border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const AppVersionTile(compact: true),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: Color(0xFF10B981),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Online · Active Session',
                          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF475569)),
                        ),
                      ),
                      InkWell(
                        onTap: () {
                          Navigator.of(context).pop();
                          _handleSignOut();
                        },
                        borderRadius: BorderRadius.circular(6),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          child: Row(
                            children: [
                              Icon(Icons.logout_rounded, size: 14, color: Color(0xFFE11D48)),
                              SizedBox(width: 4),
                              Text(
                                'Sign Out',
                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFFE11D48)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDrawerTile({
    required IconData icon,
    required String title,
    required String subtitle,
    String? badge,
    Color? badgeColor,
    bool isSelected = false,
    required VoidCallback onTap,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        color: isSelected ? const Color(0xFFEEF2FF) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
      ),
      child: ListTile(
        onTap: onTap,
        dense: true,
        leading: Icon(
          icon,
          color: isSelected ? const Color(0xFF4338CA) : const Color(0xFF64748B),
          size: 20,
        ),
        title: Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: isSelected ? FontWeight.w900 : FontWeight.w700,
                  color: isSelected ? const Color(0xFF4338CA) : const Color(0xFF0F172A),
                ),
              ),
            ),
            if (badge != null) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                decoration: BoxDecoration(
                  color: (badgeColor ?? const Color(0xFF4338CA)).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  badge,
                  style: TextStyle(
                    fontSize: 8,
                    fontWeight: FontWeight.w900,
                    color: badgeColor ?? const Color(0xFF4338CA),
                  ),
                ),
              ),
            ],
          ],
        ),
        subtitle: Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 10,
            color: isSelected ? const Color(0xFF6366F1) : const Color(0xFF64748B),
          ),
        ),
        trailing: Icon(
          Icons.chevron_right_rounded,
          size: 16,
          color: isSelected ? const Color(0xFF4338CA) : const Color(0xFFCBD5E1),
        ),
      ),
    );
  }
}

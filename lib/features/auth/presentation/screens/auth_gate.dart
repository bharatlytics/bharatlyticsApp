import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../providers/auth_provider.dart';
import '../../../access_control/presentation/access_terminal_screen.dart';
import '../../../portal/presentation/screens/app_portal_screen.dart';
import '../../../portal/presentation/screens/super_admin_portal_screen.dart';
import '../../../vms/presentation/screens/vms_kiosk_screen.dart';
import 'login_screen.dart';

/// The landing screen for the current session. Device sessions follow the
/// server-assigned route: a door controller's QR lands on the Access Control
/// terminal, a VMS kiosk QR/credential on the gate kiosk. Single source of truth
/// for AuthGate, password login and QR login.
Widget homeForSession(AuthProvider auth) {
  if (auth.user?.isDevice == true) {
    return auth.isAccessControlTerminal ? const AccessTerminalScreen() : const VmsKioskScreen();
  }
  if (auth.isSuperAdmin) {
    return const SuperAdminPortalScreen();
  }
  return const AppPortalScreen();
}

/// Root routing gate.
///
/// On launch, [AuthProvider] restores any saved session. This widget shows a
/// brief splash until that restore completes, then routes an authenticated user
/// straight to the portal (so the login screen is skipped on relaunch) or to
/// the kiosk screen if authenticated as a hardware device/terminal.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();

    if (!auth.isInitialized) {
      return const _SplashScreen();
    }
    if (!auth.isAuthenticated) {
      return const LoginScreen();
    }
    return homeForSession(auth);
  }
}

class _SplashScreen extends StatelessWidget {
  const _SplashScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bgLight,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFFE0E7FF), width: 2.5),
                boxShadow: [
                  BoxShadow(
                    color: AppTheme.primary.withValues(alpha: 0.18),
                    blurRadius: 20,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Image.asset(
                'assets/images/bharatlytics_logo.png',
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) =>
                    const Icon(Icons.hub_outlined, size: 40, color: AppTheme.primary),
              ),
            ),
            const SizedBox(height: 22),
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.2, color: AppTheme.primary),
            ),
            const SizedBox(height: 14),
            const Text(
              'Restoring secure session…',
              style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondaryLight, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

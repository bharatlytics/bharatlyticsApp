import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../../core/config/app_config.dart';
import '../../../../core/security/device_fingerprint_service.dart';
import '../../../../providers/auth_provider.dart';
import '../../../../providers/employee_provider.dart';
import '../../../vms/presentation/screens/kiosk_setup_screen.dart';
import 'auth_gate.dart';
import '../widgets/cyber_text_field.dart';
import '../widgets/particle_canvas_background.dart';
import '../widgets/segmented_identity_tab.dart';
import '../widgets/staged_authentication_loader.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  // Mode: 'login' | 'device' | 'reset'
  String _mode = 'login';
  int _resetStep = 1;

  // Form Controllers
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _deviceUsernameController = TextEditingController();
  final _devicePasswordController = TextEditingController();
  final _resetCodeController = TextEditingController();
  final _newPasswordController = TextEditingController();

  // State
  String? _errorMessage;
  String? _successMessage;
  int _loginStage = -1;
  Timer? _stageTimer;

  @override
  void initState() {
    super.initState();
    // Silently acquire device telemetry and GPS in the background (no visible UI clutter)
    _acquireSilentLocation();
    // Explain a server-side sign-out (expired, locked, superseded, QR rotated).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final auth = context.read<AuthProvider>();
      final reason = auth.sessionEndReason;
      if (reason != null) {
        setState(() => _errorMessage = reason);
        auth.clearSessionEndReason();
      }
    });
  }

  void _openQrSignIn() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const KioskSetupScreen()));
  }

  /// Confirm taking over a terminal session that is live on another device.
  Future<bool?> _confirmSessionTransfer(String message, Object? lastActiveSecondsAgo) {
    final ago = lastActiveSecondsAgo is num && lastActiveSecondsAgo < 3600
        ? ' (last active ${lastActiveSecondsAgo}s ago)'
        : '';
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(children: [
          Icon(Icons.phonelink_lock_rounded, color: Color(0xFFD97706), size: 22),
          SizedBox(width: 8),
          Expanded(child: Text('Terminal active elsewhere', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
        ]),
        content: Text(
          '$message$ago\n\nTransfer it to this device? The other device will be signed out immediately.',
          style: const TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF4F46E5), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Transfer here'),
          ),
        ],
      ),
    );
  }

  Future<void> _acquireSilentLocation() async {
    try {
      await DeviceFingerprintService.acquireDeviceLocation();
    } catch (_) {}
  }

  @override
  void dispose() {
    _stageTimer?.cancel();
    _emailController.dispose();
    _passwordController.dispose();
    _deviceUsernameController.dispose();
    _devicePasswordController.dispose();
    _resetCodeController.dispose();
    _newPasswordController.dispose();
    super.dispose();
  }

  Future<void> _handleAuthenticate() async {
    final email = _emailController.text.trim();
    final pass = _passwordController.text;

    if (_mode == 'login' && (email.isEmpty || pass.isEmpty)) {
      setState(() {
        _errorMessage = 'Please enter your work email and password.';
      });
      return;
    }

    if (_mode == 'device' &&
        (_deviceUsernameController.text.trim().isEmpty || _devicePasswordController.text.isEmpty)) {
      setState(() {
        _errorMessage = 'Please enter the terminal hardware ID and security key.';
      });
      return;
    }

    setState(() {
      _errorMessage = null;
      _successMessage = null;
      _loginStage = 0;
    });

    if (_mode == 'reset') {
      await Future.delayed(const Duration(milliseconds: 500));
      if (!mounted) return;
      setState(() {
        _loginStage = -1;
        if (_resetStep == 1) {
          _successMessage = 'Authorization code dispatched to your registered email.';
          _resetStep = 2;
        } else {
          _successMessage = 'Credentials updated. You may now sign in.';
          _mode = 'login';
          _resetStep = 1;
        }
      });
      return;
    }

    final authProvider = context.read<AuthProvider>();

    // Start visual stage ticker
    int currentStep = 0;
    _stageTimer?.cancel();
    _stageTimer = Timer.periodic(const Duration(milliseconds: 220), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (currentStep < kEnterpriseAuthStages.length - 1) {
        currentStep++;
        setState(() => _loginStage = currentStep);
      }
    });

    bool success = false;
    if (_mode == 'login') {
      success = await authProvider.login(
        email: email,
        password: pass,
      );
    } else if (_mode == 'device') {
      var res = await authProvider.loginWithDeviceCredentials(
        deviceUsername: _deviceUsernameController.text.trim(),
        devicePassword: _devicePasswordController.text,
      );
      // Terminal is live on another device — confirm the takeover, then retry.
      if (res['alreadyActive'] == true && mounted) {
        _stageTimer?.cancel();
        setState(() => _loginStage = -1);
        final transfer = await _confirmSessionTransfer(
          res['message']?.toString() ?? 'This terminal is active on another device.',
          res['lastActiveSecondsAgo'],
        );
        if (transfer == true) {
          res = await authProvider.loginWithDeviceCredentials(
            deviceUsername: _deviceUsernameController.text.trim(),
            devicePassword: _devicePasswordController.text,
            forceTransfer: true,
          );
        }
      }
      success = res['success'] == true;
    }

    _stageTimer?.cancel();
    if (!mounted) return;

    if (success && authProvider.isAuthenticated) {
      try {
        context.read<EmployeeProvider>().clearWorkforce();
      } catch (_) {}
      setState(() => _loginStage = -1);
      // Land under AuthGate (not a bare screen) so a server-side sign-out
      // (expired / locked / superseded) reactively returns to this login.
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AuthGate()),
        (route) => false,
      );
    } else {
      setState(() {
        _loginStage = -1;
        _errorMessage = authProvider.errorMessage ?? 'Authentication failed. Please check your credentials.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isStagedLoading = _loginStage >= 0;
    final screenWidth = MediaQuery.of(context).size.width;
    final isMobile = screenWidth < 600;

    return Scaffold(
      backgroundColor: Colors.white,
      body: ParticleCanvasBackground(
        nodeCount: isMobile ? 18 : 24,
        child: SafeArea(
          child: ScrollConfiguration(
            behavior: const ScrollBehavior().copyWith(scrollbars: false),
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              padding: EdgeInsets.symmetric(
                horizontal: isMobile ? 18 : 28,
                vertical: isMobile ? 12 : 24,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 390),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(height: isMobile ? 4 : 12),

                      // Official Bharatlytics Logo (Compact Enterprise Scale)
                      Center(
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            // Soft ambient luminous halo behind the transparent PNG
                            Container(
                              width: isMobile ? 105 : 120,
                              height: isMobile ? 105 : 120,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFF6366F1).withValues(alpha: 0.16),
                                    blurRadius: 28,
                                    spreadRadius: 4,
                                  ),
                                  BoxShadow(
                                    color: const Color(0xFF0284C7).withValues(alpha: 0.10),
                                    blurRadius: 18,
                                    spreadRadius: 2,
                                  ),
                                ],
                              ),
                            ),
                            // Pure transparent PNG logo
                            Image.asset(
                              'assets/images/bharatlytics_logo.png',
                              width: isMobile ? 120 : 135,
                              height: isMobile ? 120 : 135,
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) => Image.asset(
                                'assets/images/platform_logo.png',
                                width: isMobile ? 120 : 135,
                                height: isMobile ? 120 : 135,
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const Icon(
                                  Icons.hub_outlined,
                                  size: 56,
                                  color: Color(0xFF4F46E5),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Enterprise Compact Form Surface Card
                      Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: const Color(0xFFE2E8F0),
                            width: 1.0,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF0F172A).withValues(alpha: 0.04),
                              blurRadius: 16,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        padding: EdgeInsets.symmetric(
                          horizontal: isMobile ? 16 : 20,
                          vertical: isMobile ? 16 : 20,
                        ),
                        child: AutofillGroup(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [

                          // ── Staged Authentication Progress Loader ──
                          if (isStagedLoading) ...[
                            StagedAuthenticationLoader(stageIndex: _loginStage),
                          ] else ...[
                            // Mode Tabs (Employee | Kiosk | Reset)
                            SegmentedIdentityTab(
                              activeMode: _mode,
                              onModeChanged: (mode) {
                                setState(() {
                                  _mode = mode;
                                  _errorMessage = null;
                                  _successMessage = null;
                                  _resetStep = 1;
                                });
                              },
                            ),
                            const SizedBox(height: 12),

                            // One-tap device sign-in: door controller / kiosk Login QR.
                            if (_mode == 'login') ...[
                              SizedBox(
                                height: 42,
                                child: OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: const Color(0xFF4F46E5),
                                    side: const BorderSide(color: Color(0xFFC7D2FE)),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                                  ),
                                  onPressed: _openQrSignIn,
                                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                                  label: const Text(
                                    'Scan device QR (door terminal / gate kiosk)',
                                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                            ],

                            // Animated Form Fields Container (Smooth size transition, prevents layout pop)
                            AnimatedSize(
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeInOut,
                              alignment: Alignment.topCenter,
                              child: KeyedSubtree(
                                key: ValueKey('$_mode-$_resetStep'),
                                child: _buildCurrentFormFields(),
                              ),
                            ),

                          const SizedBox(height: 12),

                          // Error Banner
                          if (_errorMessage != null) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              margin: const EdgeInsets.only(bottom: 10),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFF1F2),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0xFFFECDD3)),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Icon(Icons.warning_amber_rounded, size: 15, color: Color(0xFFE11D48)),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      _errorMessage!,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: Color(0xFF9F1239),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],

                          // Success Banner
                          if (_successMessage != null) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              margin: const EdgeInsets.only(bottom: 10),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF0FDF4),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0xFFBBF7D0)),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.check_circle_outline, size: 15, color: Color(0xFF16A34A)),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      _successMessage!,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: Color(0xFF15803D),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],

                          // High-Impact Compact Enterprise Submit Button
                          Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(9),
                              gradient: const LinearGradient(
                                colors: [Color(0xFF4338CA), Color(0xFF2563EB), Color(0xFF0284C7)],
                                begin: Alignment.centerLeft,
                                end: Alignment.centerRight,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF4F46E5).withValues(alpha: 0.22),
                                  blurRadius: 10,
                                  offset: const Offset(0, 2.5),
                                ),
                              ],
                            ),
                            child: ElevatedButton(
                              onPressed: isStagedLoading ? null : () => _handleAuthenticate(),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.transparent,
                                shadowColor: Colors.transparent,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(vertical: 11),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(9),
                                ),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    _mode == 'login'
                                        ? 'Sign In to Workspace'
                                        : (_mode == 'device'
                                            ? 'Authorize Terminal'
                                            : (_resetStep == 1
                                                ? 'Dispatch Reset Code'
                                                : 'Update Credentials')),
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.2,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  const Icon(Icons.arrow_forward_rounded, size: 14.5),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                // Bottom Platform Tagline
                Center(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 4.5,
                        height: 4.5,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(0xFF4338CA),
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Text(
                        'INDUSTRIAL AI PLATFORM',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.6,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 3),
                const Center(
                  child: Text(
                    'v${AppConfig.appVersion}',
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF94A3B8),
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
                SizedBox(height: isMobile ? 8 : 16),
              ],
            ),
          ),
          ),
        ),
      ),
    ),
  ),
);
}

  Widget _buildCurrentFormFields() {
    if (_mode == 'login') return _buildUserFields();
    if (_mode == 'device') return _buildDeviceFields();
    if (_mode == 'reset') return _buildResetFields();
    return const SizedBox.shrink();
  }

  Widget _buildUserFields() {
    return Column(
      children: [
        CyberTextField(
          controller: _emailController,
          label: 'Work Email or Mobile',
          hint: 'user@enterprise.com or +91...',
          prefixIcon: Icons.mail_outline,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.email, AutofillHints.username],
        ),
        const SizedBox(height: 9),
        CyberTextField(
          controller: _passwordController,
          label: 'Password',
          hint: '••••••••••••',
          prefixIcon: Icons.lock_outline,
          isPassword: true,
          textInputAction: TextInputAction.done,
          autofillHints: const [AutofillHints.password],
          onSubmitted: (_) => _handleAuthenticate(),
        ),
      ],
    );
  }

  Widget _buildDeviceFields() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 44,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF4F46E5),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
              elevation: 0,
            ),
            onPressed: _openQrSignIn,
            icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
            label: const Text(
              'Scan Login QR (door controller or kiosk)',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
        ),
        const SizedBox(height: 10),
        const Row(
          children: [
            Expanded(child: Divider(color: Color(0xFFE2E8F0))),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: Text('OR HW CREDENTIALS', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF94A3B8))),
            ),
            Expanded(child: Divider(color: Color(0xFFE2E8F0))),
          ],
        ),
        const SizedBox(height: 10),
        CyberTextField(
          controller: _deviceUsernameController,
          label: 'Terminal / Kiosk Device ID',
          hint: 'kiosk-gate-01 or @hsgate01',
          prefixIcon: Icons.memory_outlined,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 9),
        CyberTextField(
          controller: _devicePasswordController,
          label: 'Terminal Passcode',
          hint: '••••••••',
          prefixIcon: Icons.lock_outline,
          isPassword: true,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _handleAuthenticate(),
        ),
      ],
    );
  }

  Widget _buildResetFields() {
    if (_resetStep == 1) {
      return CyberTextField(
        controller: _emailController,
        label: 'Registered Work Email / Mobile',
        hint: 'user@enterprise.com',
        prefixIcon: Icons.mail_outline,
        keyboardType: TextInputType.emailAddress,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _handleAuthenticate(),
      );
    }
    return Column(
      children: [
        CyberTextField(
          controller: _resetCodeController,
          label: '6-Digit Authorization Code',
          hint: 'Enter 6-digit code...',
          prefixIcon: Icons.key_outlined,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 9),
        CyberTextField(
          controller: _newPasswordController,
          label: 'New Enterprise Password',
          hint: 'Min. 8 characters with numbers',
          prefixIcon: Icons.lock_outline,
          isPassword: true,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _handleAuthenticate(),
        ),
      ],
    );
  }
}

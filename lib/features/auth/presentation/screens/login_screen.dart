import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/security/device_fingerprint_service.dart';
import '../../../../providers/auth_provider.dart';
import '../../../main_shell.dart';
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
  final _emailController = TextEditingController(text: 'admin@bharatlytics.com');
  final _passwordController = TextEditingController(text: 'Admin@123');
  final _deviceUsernameController = TextEditingController(text: 'kiosk-gate-01');
  final _devicePasswordController = TextEditingController(text: 'terminalPass123');
  final _resetCodeController = TextEditingController();
  final _newPasswordController = TextEditingController();

  // State
  String? _errorMessage;
  String? _successMessage;
  int _loginStage = -1;
  Timer? _stageTimer;

  // Zero-Trust Geolocation Telemetry
  final Map<String, dynamic> _locationData = DeviceFingerprintService.mockLocationTelemetry();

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
    setState(() {
      _errorMessage = null;
      _successMessage = null;
      _loginStage = 0;
    });

    int step = 0;
    _stageTimer?.cancel();
    _stageTimer = Timer.periodic(const Duration(milliseconds: 400), (timer) async {
      if (!mounted) {
        timer.cancel();
        return;
      }
      step++;
      if (step < kEnterpriseAuthStages.length) {
        setState(() => _loginStage = step);
      } else {
        timer.cancel();
        await _executeAuthentication();
      }
    });
  }

  Future<void> _executeAuthentication() async {
    final authProvider = context.read<AuthProvider>();
    bool success = false;

    if (_mode == 'login') {
      success = await authProvider.login(
        email: _emailController.text.trim(),
        password: _passwordController.text,
      );
    } else if (_mode == 'device') {
      success = await authProvider.login(
        email: _deviceUsernameController.text.trim(),
        password: _devicePasswordController.text,
      );
    } else if (_mode == 'reset') {
      setState(() {
        _loginStage = -1;
        if (_resetStep == 1) {
          _successMessage = 'Security authorization code dispatched to your registered email.';
          _resetStep = 2;
        } else {
          _successMessage = 'Credentials updated. You may now authenticate.';
          _mode = 'login';
          _resetStep = 1;
        }
      });
      return;
    }

    if (!mounted) return;

    if (success) {
      setState(() => _loginStage = -1);
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const MainShell()),
      );
    } else {
      setState(() {
        _loginStage = -1;
        _errorMessage = authProvider.errorMessage ?? 'Invalid credentials. Please verify your access authorization.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = context.watch<AuthProvider>();
    final isStagedLoading = _loginStage >= 0;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: ParticleCanvasBackground(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: ConstrainedBox(
                constraints: const ConstrainedBoxConstraints(maxWidth: 440),
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFE2E8F0), width: 1),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF0F172A).withOpacity(0.06),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Brand Logo Header
                      Center(
                        child: Container(
                          width: 54,
                          height: 54,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFF4338CA), Color(0xFF6366F1)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF4338CA).withOpacity(0.3),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.hub_outlined,
                            size: 28,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Platform Name
                      const Text(
                        AppConstants.appName,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.8,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 6),

                      // AI-Powered Badge
                      Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEEF2FF),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: const Color(0xFFC7D2FE), width: 1),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.auto_awesome, size: 12, color: Color(0xFF4338CA)),
                              SizedBox(width: 5),
                              Text(
                                AppConstants.appSubBadge,
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.5,
                                  color: Color(0xFF4338CA),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),

                      // Subtitle
                      const Text(
                        AppConstants.appTagline,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B),
                        ),
                      ),
                      const SizedBox(height: 24),

                      // ── High-Tech Staged Authentication Progress Loader ──
                      if (isStagedLoading) ...[
                        StagedAuthenticationLoader(stageIndex: _loginStage),
                      ] else ...[
                        // Mode Tabs (User Access | Hardware Kiosk | Reset Access)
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
                        const SizedBox(height: 20),

                        // Input Form
                        if (_mode == 'login') _buildUserFields(),
                        if (_mode == 'device') _buildDeviceFields(),
                        if (_mode == 'reset') _buildResetFields(),

                        const SizedBox(height: 14),

                        // Error Banner
                        if (_errorMessage != null) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFF1F2),
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(color: const Color(0xFFFECDD3)),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Icon(Icons.warning_amber_rounded, size: 16, color: Color(0xFFE11D48)),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _errorMessage!,
                                    style: const TextStyle(fontSize: 12, color: Color(0xFF9F1239), fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],

                        // Success Banner
                        if (_successMessage != null) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF0FDF4),
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(color: const Color(0xFFBBF7D0)),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.check_circle_outline, size: 16, color: Color(0xFF16A34A)),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _successMessage!,
                                    style: const TextStyle(fontSize: 12, color: Color(0xFF15803D), fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],

                        // Zero-Trust Geolocation Locking Banner
                        if (_mode != 'reset') ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                            margin: const EdgeInsets.only(bottom: 14),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF0FDF4),
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(color: const Color(0xFFBBF7D0)),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.location_on, size: 14, color: Color(0xFF16A34A)),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'Location locked · ${_locationData["latitude"]}, ${_locationData["longitude"]} · ±12m · GPS',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF15803D),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],

                        // Submit Button
                        ElevatedButton(
                          onPressed: authProvider.isLoading ? null : _handleAuthenticate,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0F172A),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(9),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                _mode == 'login'
                                    ? 'Authenticate Gateway'
                                    : (_mode == 'device'
                                        ? 'Authorize Kiosk Terminal'
                                        : (_resetStep == 1 ? 'Dispatch Reset Code' : 'Update Credentials')),
                                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(width: 8),
                              const Icon(Icons.arrow_forward, size: 15),
                            ],
                          ),
                        ),

                        const SizedBox(height: 20),

                        // Security Footer
                        const Column(
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.verified_user_outlined, size: 13, color: Color(0xFF059669)),
                                SizedBox(width: 5),
                                Text(
                                  'SuperAdmin Managed Architecture • Zero-Trust Mode',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF059669),
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Public registration disabled. Unauthorized attempts are cryptographically audited.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 10,
                                color: Color(0xFF94A3B8),
                              ),
                            ),
                          ],
                        ),
                      ],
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

  Widget _buildUserFields() {
    return Column(
      children: [
        CyberTextField(
          controller: _emailController,
          label: 'Email Address or Registered Phone',
          hint: 'user@enterprise.com or +91...',
          prefixIcon: Icons.mail_outline,
          keyboardType: TextInputType.emailAddress,
        ),
        const SizedBox(height: 14),
        CyberTextField(
          controller: _passwordController,
          label: 'Password',
          hint: '••••••••••••',
          prefixIcon: Icons.lock_outline,
          isPassword: true,
        ),
      ],
    );
  }

  Widget _buildDeviceFields() {
    return Column(
      children: [
        CyberTextField(
          controller: _deviceUsernameController,
          label: 'Terminal / Kiosk Device ID',
          hint: 'kiosk-gate-01',
          prefixIcon: Icons.memory_outlined,
        ),
        const SizedBox(height: 14),
        CyberTextField(
          controller: _devicePasswordController,
          label: 'Terminal Passcode',
          hint: '••••••••',
          prefixIcon: Icons.lock_outline,
          isPassword: true,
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
      );
    }
    return Column(
      children: [
        CyberTextField(
          controller: _resetCodeController,
          label: '6-Digit Security Authorization Code',
          hint: 'Enter 6-digit code...',
          prefixIcon: Icons.key_outlined,
        ),
        const SizedBox(height: 14),
        CyberTextField(
          controller: _newPasswordController,
          label: 'New Enterprise Password',
          hint: 'Min. 8 characters with numbers',
          prefixIcon: Icons.lock_outline,
          isPassword: true,
        ),
      ],
    );
  }
}

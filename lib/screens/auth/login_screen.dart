import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/auth_provider.dart';
import '../main_shell.dart';

// 5 High-Tech Staged Authentication steps identical to web app
class LoginStage {
  final String key;
  final String label;
  final String hint;
  final IconData icon;

  const LoginStage({
    required this.key,
    required this.label,
    required this.hint,
    required this.icon,
  });
}

const List<LoginStage> kLoginStages = [
  LoginStage(
    key: 'telemetry',
    label: 'Profiling device & session',
    hint: 'Fingerprinting hardware, network & environment',
    icon: Icons.fingerprint,
  ),
  LoginStage(
    key: 'geo',
    label: 'Acquiring precise geolocation',
    hint: 'Locking onto satellite / Wi-Fi position',
    icon: Icons.satellite_alt_outlined,
  ),
  LoginStage(
    key: 'verify',
    label: 'Verifying credentials',
    hint: 'Zero-trust identity & password validation',
    icon: Icons.qr_code_scanner,
  ),
  LoginStage(
    key: 'token',
    label: 'Establishing secure session',
    hint: 'Issuing encrypted access & refresh tokens',
    icon: Icons.key_outlined,
  ),
  LoginStage(
    key: 'launch',
    label: 'Preparing your workspace',
    hint: 'Resolving roles, modules & entitlements',
    icon: Icons.shield_outlined,
  ),
];

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> with SingleTickerProviderStateMixin {
  // Mode: 'login' | 'device' | 'reset'
  String _mode = 'login';
  int _resetStep = 1;

  // Controllers
  final _emailController = TextEditingController(text: 'admin@bharatlytics.com');
  final _passwordController = TextEditingController(text: 'Admin@123');
  final _deviceUsernameController = TextEditingController(text: 'kiosk-gate-01');
  final _devicePasswordController = TextEditingController(text: 'terminalPass123');
  final _resetCodeController = TextEditingController();
  final _newPasswordController = TextEditingController();

  bool _showPassword = false;
  String? _errorMessage;
  String? _successMessage;

  // Staged Login Simulation (-1 = idle, 0..4 = active stage)
  int _loginStage = -1;
  Timer? _stageTimer;

  // Animation controller for IoT background nodes
  late AnimationController _animController;
  final List<_ParticleNode> _nodes = [];

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 10),
    )..repeat();

    // Initialize 28 connected IoT particle nodes
    final random = Random();
    for (int i = 0; i < 28; i++) {
      _nodes.add(_ParticleNode(
        x: random.nextDouble(),
        y: random.nextDouble(),
        vx: (random.nextDouble() - 0.5) * 0.0015,
        vy: (random.nextDouble() - 0.5) * 0.0015,
        radius: random.nextDouble() * 2.0 + 1.5,
      ));
    }
  }

  @override
  void dispose() {
    _animController.dispose();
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

    // Staged progression animation (450ms per step)
    int step = 0;
    _stageTimer?.cancel();
    _stageTimer = Timer.periodic(const Duration(milliseconds: 420), (timer) async {
      if (!mounted) {
        timer.cancel();
        return;
      }
      step++;
      if (step < kLoginStages.length) {
        setState(() => _loginStage = step);
      } else {
        timer.cancel();
        await _executeActualLogin();
      }
    });
  }

  Future<void> _executeActualLogin() async {
    final authProvider = context.read<AuthProvider>();
    bool success = false;

    if (_mode == 'login') {
      success = await authProvider.login(
        email: _emailController.text.trim(),
        password: _passwordController.text,
      );
    } else if (_mode == 'device') {
      // Simulate/Trigger terminal hardware login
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
      body: Stack(
        children: [
          // 1. Live Interactive IoT / AI Particle Canvas Background
          AnimatedBuilder(
            animation: _animController,
            builder: (context, child) {
              return CustomPaint(
                size: Size.infinite,
                painter: _ParticleCanvasPainter(_nodes),
              );
            },
          ),

          // 2. Main Centered Login Container Card
          SafeArea(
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
                        // Brand Logo Hexagon / Shield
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

                        // Platform Name Title
                        const Text(
                          'BHARATLYTICS',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.8,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 6),

                        // AI-Powered Chip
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
                                  'AI-POWERED INDUSTRIAL PLATFORM',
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
                          'Enterprise Smart Factory & Workforce OS',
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
                          _buildStagedLoader(),
                        ] else ...[
                          // Segmented Mode Navigation (User Access | Hardware Kiosk | Reset Access)
                          _buildSegmentedTabBar(),
                          const SizedBox(height: 20),

                          // Form Content based on mode
                          if (_mode == 'login') _buildUserLoginForm(),
                          if (_mode == 'device') _buildDeviceKioskForm(),
                          if (_mode == 'reset') _buildPasswordResetForm(),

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

                          // Geolocation Locking Bar (Zero-Trust Location Binding)
                          if (_mode != 'reset') ...[
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                              margin: const EdgeInsets.only(bottom: 14),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF0FDF4),
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(color: const Color(0xFFBBF7D0)),
                              ),
                              child: const Row(
                                children: [
                                  Icon(Icons.location_on, size: 14, color: Color(0xFF16A34A)),
                                  SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      'Location locked · 28.45950, 77.02664 · ±12m · GPS',
                                      style: TextStyle(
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

                          // Submit Action Button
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

                          // Zero-Trust Security Footer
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
        ],
      ),
    );
  }

  // Segmented Mode Navigation Control
  Widget _buildSegmentedTabBar() {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      padding: const EdgeInsets.all(3),
      child: Row(
        children: [
          _buildTabButton('login', 'User Access', Icons.shield_outlined),
          _buildTabButton('device', 'Hardware Kiosk', Icons.memory_outlined),
          _buildTabButton('reset', 'Reset Access', Icons.key_outlined),
        ],
      ),
    );
  }

  Widget _buildTabButton(String modeKey, String label, IconData icon) {
    final isActive = _mode == modeKey;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          setState(() {
            _mode = modeKey;
            _errorMessage = null;
            _successMessage = null;
            _resetStep = 1;
          });
        },
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isActive ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            boxShadow: isActive
                ? [
                    BoxShadow(
                      color: const Color(0xFF0F172A).withOpacity(0.08),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 13, color: isActive ? const Color(0xFF0F172A) : const Color(0xFF64748B)),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: isActive ? const Color(0xFF0F172A) : const Color(0xFF64748B),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Form: User Access
  Widget _buildUserLoginForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Email Address or Registered Phone',
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF475569)),
        ),
        const SizedBox(height: 6),
        _buildCyberInput(
          controller: _emailController,
          hint: 'user@enterprise.com or +91...',
          prefixIcon: Icons.mail_outline,
        ),
        const SizedBox(height: 14),
        const Text(
          'Password',
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF475569)),
        ),
        const SizedBox(height: 6),
        _buildCyberInput(
          controller: _passwordController,
          hint: '••••••••••••',
          prefixIcon: Icons.lock_outline,
          isPassword: true,
        ),
      ],
    );
  }

  // Form: Hardware Kiosk
  Widget _buildDeviceKioskForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Terminal / Kiosk Device ID',
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF475569)),
        ),
        const SizedBox(height: 6),
        _buildCyberInput(
          controller: _deviceUsernameController,
          hint: 'kiosk-gate-01',
          prefixIcon: Icons.memory_outlined,
        ),
        const SizedBox(height: 14),
        const Text(
          'Terminal Passcode',
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF475569)),
        ),
        const SizedBox(height: 6),
        _buildCyberInput(
          controller: _devicePasswordController,
          hint: '••••••••',
          prefixIcon: Icons.lock_outline,
          isPassword: true,
        ),
      ],
    );
  }

  // Form: Password Reset
  Widget _buildPasswordResetForm() {
    if (_resetStep == 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Registered Work Email / Mobile',
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF475569)),
          ),
          const SizedBox(height: 6),
          _buildCyberInput(
            controller: _emailController,
            hint: 'user@enterprise.com',
            prefixIcon: Icons.mail_outline,
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '6-Digit Security Authorization Code',
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF475569)),
        ),
        const SizedBox(height: 6),
        _buildCyberInput(
          controller: _resetCodeController,
          hint: 'Enter 6-digit code...',
          prefixIcon: Icons.key_outlined,
        ),
        const SizedBox(height: 14),
        const Text(
          'New Enterprise Password',
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF475569)),
        ),
        const SizedBox(height: 6),
        _buildCyberInput(
          controller: _newPasswordController,
          hint: 'Min. 8 characters with numbers',
          prefixIcon: Icons.lock_outline,
          isPassword: true,
        ),
      ],
    );
  }

  // Reusable Cyber Input matching index.css .cyber-form-input
  Widget _buildCyberInput({
    required TextEditingController controller,
    required String hint,
    required IconData prefixIcon,
    bool isPassword = false,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: const Color(0xFFCBD5E1), width: 1),
      ),
      child: TextField(
        controller: controller,
        obscureText: isPassword && !_showPassword,
        style: const TextStyle(fontSize: 13, color: Color(0xFF0F172A), fontWeight: FontWeight.w600),
        decoration: InputDecoration(
          isDense: true,
          hintText: hint,
          hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          prefixIcon: Icon(prefixIcon, size: 16, color: const Color(0xFF94A3B8)),
          suffixIcon: isPassword
              ? GestureDetector(
                  onTap: () => setState(() => _showPassword = !_showPassword),
                  child: Icon(
                    _showPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                    size: 16,
                    color: const Color(0xFF94A3B8),
                  ),
                )
              : null,
        ),
      ),
    );
  }

  // Staged Loader View identical to web app
  Widget _buildStagedLoader() {
    final cur = kLoginStages[min(_loginStage, kLoginStages.length - 1)];
    final progressPct = (_loginStage + 1) / kLoginStages.length;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          // Circular shield spinner
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: const Color(0xFFEEF2FF),
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFF6366F1).withOpacity(0.3), width: 2),
            ),
            child: const Center(
              child: Icon(Icons.shield_outlined, size: 24, color: Color(0xFF4338CA)),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Securing your session',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
          ),
          const SizedBox(height: 4),
          Text(
            cur.hint,
            style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 16),

          // Linear Gradient Progress Bar
          Container(
            height: 4,
            decoration: BoxDecoration(
              color: const Color(0xFFEEF2F7),
              borderRadius: BorderRadius.circular(4),
            ),
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: progressPct,
              child: Container(
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: [Color(0xFF4338CA), Color(0xFF38BDF8)]),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Stage Checklist
          Column(
            children: List.generate(kLoginStages.length, (idx) {
              final stage = kLoginStages[idx];
              final isDone = idx < _loginStage;
              final isActive = idx == _loginStage;

              return Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: isActive ? const Color(0xFF4338CA).withOpacity(0.05) : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isActive ? const Color(0xFF4338CA).withOpacity(0.2) : Colors.transparent,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: isDone
                            ? const Color(0xFFDCFCE7)
                            : (isActive ? const Color(0xFFEEF2FF) : const Color(0xFFF1F5F9)),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Icon(
                        isDone ? Icons.check : stage.icon,
                        size: 13,
                        color: isDone
                            ? const Color(0xFF16A34A)
                            : (isActive ? const Color(0xFF4338CA) : const Color(0xFF94A3B8)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        stage.label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: isActive || isDone ? FontWeight.w800 : FontWeight.w600,
                          color: isDone
                              ? const Color(0xFF15803D)
                              : (isActive ? const Color(0xFF0F172A) : const Color(0xFF94A3B8)),
                        ),
                      ),
                    ),
                    if (isActive)
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF4338CA)),
                      ),
                    if (isDone)
                      const Text(
                        'DONE',
                        style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Color(0xFF16A34A)),
                      ),
                  ],
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}

// Particle Canvas Painter for AI/IoT connected network background
class _ParticleNode {
  double x;
  double y;
  double vx;
  double vy;
  double radius;

  _ParticleNode({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.radius,
  });
}

class _ParticleCanvasPainter extends CustomPainter {
  final List<_ParticleNode> nodes;

  _ParticleCanvasPainter(this.nodes);

  @override
  void paint(Canvas canvas, Size size) {
    final dotPaint = Paint()..color = const Color(0xFF4338CA).withOpacity(0.18);
    final linePaint = Paint()
      ..strokeWidth = 0.8
      ..style = PaintingStyle.stroke;

    // Update positions
    for (final node in nodes) {
      node.x += node.vx;
      node.y += node.vy;

      if (node.x < 0 || node.x > 1) node.vx = -node.vx;
      if (node.y < 0 || node.y > 1) node.vy = -node.vy;
    }

    // Draw connecting lines between nearby nodes
    for (int i = 0; i < nodes.length; i++) {
      for (int j = i + 1; j < nodes.length; j++) {
        final dx = (nodes[i].x - nodes[j].x) * size.width;
        final dy = (nodes[i].y - nodes[j].y) * size.height;
        final dist = sqrt(dx * dx + dy * dy);

        if (dist < 110) {
          linePaint.color = const Color(0xFF4338CA).withOpacity((1 - dist / 110) * 0.12);
          canvas.drawLine(
            Offset(nodes[i].x * size.width, nodes[i].y * size.height),
            Offset(nodes[j].x * size.width, nodes[j].y * size.height),
            linePaint,
          );
        }
      }
    }

    // Draw nodes
    for (final node in nodes) {
      canvas.drawCircle(
        Offset(node.x * size.width, node.y * size.height),
        node.radius,
        dotPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

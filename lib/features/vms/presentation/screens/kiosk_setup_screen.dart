import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';

import '../../../../providers/auth_provider.dart';
import '../../../auth/presentation/screens/auth_gate.dart';

/// White-themed provisioning screen to deploy physical tablets as Hardware VMS Kiosks.
/// Supports scanning the "1-Scan Login QR" from Platform Device Management,
/// pasting the kiosk token directly, or authenticating via HW device credentials.
class KioskSetupScreen extends StatefulWidget {
  const KioskSetupScreen({super.key});

  @override
  State<KioskSetupScreen> createState() => _KioskSetupScreenState();
}

class _KioskSetupScreenState extends State<KioskSetupScreen> {
  int _activeTab = 0; // 0 = 1-Scan QR, 1 = Hardware Credentials
  final MobileScannerController _scannerController = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    facing: CameraFacing.back,
    torchEnabled: false,
  );

  final TextEditingController _deviceUsernameController = TextEditingController();
  final TextEditingController _devicePasswordController = TextEditingController();
  final TextEditingController _manualTokenController = TextEditingController();

  bool _isProcessing = false;
  bool _isFlashOn = false;
  String? _errorMessage;

  @override
  void dispose() {
    _scannerController.dispose();
    _deviceUsernameController.dispose();
    _devicePasswordController.dispose();
    _manualTokenController.dispose();
    super.dispose();
  }

  /// Extracts the kiosk token whether the scanned payload is a URL or raw token.
  /// Accepts the same parameters as the web login (kioskToken / qrToken /
  /// pairingToken). Returns null for QRs that are clearly not device sign-in
  /// codes (e.g. a visitor pass or an arbitrary website).
  String? _parseKioskToken(String raw) {
    final trimmed = raw.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri != null && uri.hasScheme && uri.host.isNotEmpty) {
      for (final key in const ['kioskToken', 'qrToken', 'pairingToken']) {
        final v = uri.queryParameters[key];
        if (v != null && v.trim().isNotEmpty) return v.trim();
      }
      return null; // a URL without a sign-in token
    }
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _handleQrDetected(BarcodeCapture capture) async {
    if (_isProcessing) return;
    final barcodes = capture.barcodes;
    if (barcodes.isEmpty) return;

    final raw = barcodes.first.rawValue;
    if (raw == null || raw.trim().isEmpty) return;

    final token = _parseKioskToken(raw);
    if (token == null) {
      // Keep scanning; just explain what was scanned.
      setState(() => _errorMessage = raw.contains('/pass/')
          ? 'That is a visitor pass. Scan the device Login QR (on the controller or in Device Management).'
          : 'That QR is not a Bharatlytics device sign-in code.');
      return;
    }

    setState(() => _isProcessing = true);
    await _scannerController.stop();
    await _performKioskQrLogin(token, forceTransfer: false);
  }

  Future<void> _performKioskQrLogin(String token, {bool forceTransfer = false}) async {
    final auth = context.read<AuthProvider>();
    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    final result = await auth.loginWithKioskToken(
      kioskToken: token,
      forceTransfer: forceTransfer,
    );

    if (!mounted) return;

    if (result['success'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('✓ Station linked: ${result['deviceName']}'),
          backgroundColor: const Color(0xFF16A34A),
        ),
      );
      // AuthGate lands where the QR says (door controller QR → Access Control
      // terminal, VMS kiosk QR → gate kiosk) and returns to login on its own if
      // the server later ends the session.
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AuthGate()),
        (route) => false,
      );
      return;
    }

    if (result['alreadyActive'] == true) {
      final shouldTransfer = await _showTransferConflictDialog(
        result['message']?.toString() ?? 'This terminal is active on another device.',
        result['activeDeviceIp']?.toString(),
      );

      if (shouldTransfer == true && mounted) {
        await _performKioskQrLogin(token, forceTransfer: true);
        return;
      }
    }

    setState(() {
      _isProcessing = false;
      _errorMessage = result['message']?.toString() ?? 'Kiosk pairing failed.';
    });

    try {
      await _scannerController.start();
    } catch (e) {
      debugPrint('[KioskSetup] Scanner start failed: $e');
    }
  }

  Future<bool?> _showTransferConflictDialog(String message, String? remoteIp) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: Color(0xFFE2E8F0))),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF3C7),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.phonelink_lock_rounded, color: Color(0xFFD97706), size: 22),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Station Active Elsewhere',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              message,
              style: const TextStyle(fontSize: 13, color: Color(0xFF374151), height: 1.4),
            ),
            if (remoteIp != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.router_outlined, size: 16, color: Color(0xFF64748B)),
                    const SizedBox(width: 8),
                    Text(
                      'Active Node IP: $remoteIp',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            const Text(
              'Do you want to disconnect that terminal and transfer the active gate session here?',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Disconnect & Transfer', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  Future<void> _handleDeviceCredentialsLogin() async {
    final username = _deviceUsernameController.text.trim();
    final password = _devicePasswordController.text;

    if (username.isEmpty || password.isEmpty) {
      setState(() => _errorMessage = 'Please enter Device ID/Username and Passcode.');
      return;
    }

    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    final auth = context.read<AuthProvider>();
    final result = await auth.loginWithDeviceCredentials(
      deviceUsername: username,
      devicePassword: password,
    );

    if (!mounted) return;

    if (result['success'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('✓ Station linked: ${result['deviceName']}'),
          backgroundColor: const Color(0xFF16A34A),
        ),
      );
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AuthGate()),
        (route) => false,
      );
    } else {
      setState(() {
        _isProcessing = false;
        _errorMessage = result['message']?.toString() ?? 'Device authentication failed.';
      });
    }
  }

  void _showManualTokenDialog() {
    _manualTokenController.clear();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Enter Kiosk Token / URL', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Paste the URL or raw kiosk token generated in Device Management:',
              style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _manualTokenController,
              maxLines: 3,
              style: const TextStyle(fontSize: 12.5, color: Color(0xFF0F172A)),
              decoration: InputDecoration(
                hintText: 'https://app.bharatlytics.com/blgroup/login?kioskToken=... or DEV-EDGE-358',
                hintStyle: const TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8)),
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF4F46E5), width: 1.5)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF4F46E5),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () {
              final raw = _manualTokenController.text.trim();
              Navigator.of(ctx).pop();
              final parsed = raw.isEmpty ? null : _parseKioskToken(raw);
              if (parsed != null) {
                _performKioskQrLogin(parsed);
              } else if (raw.isNotEmpty) {
                setState(() => _errorMessage = 'That URL does not contain a device sign-in token.');
              }
            },
            child: const Text('Authenticate'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Color(0xFF0F172A), size: 18),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Hardware Kiosk Provisioning',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
            ),
            Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: const BoxDecoration(color: Color(0xFF16A34A), shape: BoxShape.circle),
                ),
                const SizedBox(width: 5),
                const Text(
                  'Physical Gate Terminal Enclave',
                  style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ],
        ),
        actions: [
          if (_activeTab == 0) ...[
            IconButton(
              icon: Icon(_isFlashOn ? Icons.flash_on_rounded : Icons.flash_off_rounded, color: const Color(0xFF0F172A), size: 20),
              onPressed: () async {
                await _scannerController.toggleTorch();
                setState(() => _isFlashOn = !_isFlashOn);
              },
            ),
            IconButton(
              icon: const Icon(Icons.flip_camera_ios_rounded, color: Color(0xFF0F172A), size: 20),
              onPressed: () => _scannerController.switchCamera(),
            ),
          ],
          const SizedBox(width: 6),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(color: Color(0xFFE2E8F0), height: 1),
        ),
      ),
      body: Column(
        children: [
          // Mode Tab Switcher
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xFFE2E8F0),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: () {
                      setState(() {
                        _activeTab = 0;
                        _errorMessage = null;
                      });
                      try {
                        _scannerController.start();
                      } catch (_) {}
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      decoration: BoxDecoration(
                        color: _activeTab == 0 ? Colors.white : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: _activeTab == 0
                            ? [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 4, offset: const Offset(0, 1))]
                            : null,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.qr_code_scanner_rounded, size: 16, color: _activeTab == 0 ? const Color(0xFF4F46E5) : const Color(0xFF64748B)),
                          const SizedBox(width: 6),
                          Text(
                            '1-Scan Login QR',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: _activeTab == 0 ? const Color(0xFF4F46E5) : const Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: GestureDetector(
                    onTap: () {
                      setState(() {
                        _activeTab = 1;
                        _errorMessage = null;
                      });
                      try {
                        _scannerController.stop();
                      } catch (_) {}
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      decoration: BoxDecoration(
                        color: _activeTab == 1 ? Colors.white : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: _activeTab == 1
                            ? [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 4, offset: const Offset(0, 1))]
                            : null,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.terminal_rounded, size: 16, color: _activeTab == 1 ? const Color(0xFF4F46E5) : const Color(0xFF64748B)),
                          const SizedBox(width: 6),
                          Text(
                            'HW Credentials',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: _activeTab == 1 ? const Color(0xFF4F46E5) : const Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Error Banner
          if (_errorMessage != null)
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF1F2),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFFECDD3)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.error_outline_rounded, color: Color(0xFFE11D48), size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _errorMessage!,
                      style: const TextStyle(color: Color(0xFF9F1239), fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),

          // Main Content View
          Expanded(
            child: _activeTab == 0 ? _buildQrScannerView() : _buildCredentialsView(),
          ),
        ],
      ),
    );
  }

  Widget _buildQrScannerView() {
    return Stack(
      alignment: Alignment.center,
      children: [
        // Camera Viewfinder
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFCBD5E1), width: 1.5),
            ),
            child: MobileScanner(
              controller: _scannerController,
              onDetect: _handleQrDetected,
            ),
          ),
        ),

        // Reticle Target Frame
        IgnorePointer(
          child: Container(
            width: 240,
            height: 240,
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFF4F46E5), width: 2),
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF4F46E5).withValues(alpha: 0.20),
                  blurRadius: 16,
                  spreadRadius: 2,
                ),
              ],
            ),
          ),
        ),

        // Overlay Instructions & Manual Token Fallback
        Positioned(
          bottom: 28,
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.80),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_isProcessing)
                      const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    else
                      const Icon(Icons.center_focus_strong_rounded, size: 14, color: Colors.white),
                    const SizedBox(width: 6),
                    Text(
                      _isProcessing ? 'Verifying Station Credentials...' : 'Point camera at Platform 1-Scan Login QR',
                      style: const TextStyle(fontSize: 11.5, color: Colors.white, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF4F46E5),
                  backgroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: const BorderSide(color: Color(0xFFCBD5E1))),
                ),
                onPressed: _showManualTokenDialog,
                icon: const Icon(Icons.paste_rounded, size: 15),
                label: const Text('Enter Token / URL Manually', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCredentialsView() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.03),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEEF2FF),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.terminal_rounded, color: Color(0xFF4F46E5), size: 20),
                        ),
                        const SizedBox(width: 12),
                        const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Device Station Authentication',
                              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                            ),
                            Text(
                              'Hardware Account Provisioning',
                              style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),

                    // Device Username / UID Field
                    const Text('DEVICE USERNAME / UID', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B), letterSpacing: 0.5)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _deviceUsernameController,
                      style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
                      decoration: InputDecoration(
                        hintText: '@hsgate01 or DEV-EDGE-358',
                        hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12.5),
                        prefixIcon: const Icon(Icons.badge_outlined, color: Color(0xFF64748B), size: 18),
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF4F46E5), width: 1.5)),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Device Passcode Field
                    const Text('DEVICE PASSCODE / HARDWARE KEY', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B), letterSpacing: 0.5)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _devicePasswordController,
                      obscureText: true,
                      style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
                      decoration: InputDecoration(
                        hintText: '••••••••',
                        hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12.5),
                        prefixIcon: const Icon(Icons.lock_outline_rounded, color: Color(0xFF64748B), size: 18),
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF4F46E5), width: 1.5)),
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Submit Button
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF4F46E5),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          elevation: 0,
                        ),
                        onPressed: _isProcessing ? null : _handleDeviceCredentialsLogin,
                        child: _isProcessing
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.login_rounded, size: 18),
                                  SizedBox(width: 8),
                                  Text('Authenticate Terminal', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                                ],
                              ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF0F9FF),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFBAE6FD)),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline_rounded, color: Color(0xFF0284C7), size: 16),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Device credentials can be viewed under Platform Devices & IoT Management. Once authenticated, this tablet enters dedicated Gate Kiosk Mode.',
                        style: TextStyle(fontSize: 11.5, color: Color(0xFF0369A1), height: 1.4),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

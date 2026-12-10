import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_ui.dart';
import '../../../../providers/auth_provider.dart';
import '../../../../providers/vms_provider.dart';
import '../../../../models/vms_visit_model.dart';
import '../widgets/guard_override_dialog.dart';

/// Gate-side QR scanner for security guards and hosts.
///
/// Scans a visitor's digital pass QR (or a pass URL), resolves the matching
/// visit within the user's RBAC scope, and offers the appropriate gate action
/// (check-in / approve / check-out) based on both the visit status and the
/// current user's permissions.
class GateScanScreen extends StatefulWidget {
  const GateScanScreen({super.key});

  @override
  State<GateScanScreen> createState() => _GateScanScreenState();
}

class _GateScanScreenState extends State<GateScanScreen> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    facing: CameraFacing.back,
  );

  bool _handling = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Extract a pass code from a raw QR payload. Accepts either a bare code or a
  /// full pass URL like `https://.../vms/pass/ABC123`.
  String _extractPassCode(String raw) {
    final value = raw.trim();
    final uri = Uri.tryParse(value);
    if (uri != null && uri.pathSegments.isNotEmpty) {
      final idx = uri.pathSegments.indexOf('pass');
      if (idx != -1 && idx + 1 < uri.pathSegments.length) {
        return uri.pathSegments[idx + 1].toUpperCase();
      }
      // Some passes encode the code as the last path segment.
      if (uri.host.isNotEmpty) {
        return uri.pathSegments.last.toUpperCase();
      }
    }
    return value.toUpperCase();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_handling) return;
    final barcodes = capture.barcodes;
    if (barcodes.isEmpty) return;
    final raw = barcodes.first.rawValue;
    if (raw == null || raw.trim().isEmpty) return;

    // Capture provider reference before any async gap.
    final vmsProv = context.read<VmsProvider>();

    setState(() => _handling = true);
    await _controller.stop();

    final code = _extractPassCode(raw);

    // Resolve within the user's already-scoped, loaded visits first.
    VmsVisitModel? match = _findByCode(vmsProv.rawVisits, code);

    // If not present locally, query server's dedicated /scan-pass/:code endpoint
    if (match == null) {
      final remoteResult = await vmsProv.scanPassCode(code);
      if (remoteResult['matched'] == true && remoteResult['visit'] != null) {
        try {
          match = VmsVisitModel.fromJson(Map<String, dynamic>.from(remoteResult['visit']));
        } catch (e) {
          debugPrint('[GateScan] Could not parse matched visit: $e');
        }
      }
    }

    // Fallback: pull fresh list and recheck
    if (match == null) {
      await vmsProv.fetchVisits(isSilent: true);
      match = _findByCode(vmsProv.rawVisits, code);
    }

    if (!mounted) return;

    if (match == null) {
      await _showNotFound(code);
      return;
    }

    await _showVisitActions(match);
  }

  VmsVisitModel? _findByCode(List<VmsVisitModel> visits, String code) {
    for (final v in visits) {
      final pc = (v.passCode ?? '').toUpperCase();
      if (pc.isNotEmpty && pc == code) return v;
      if (v.id.toUpperCase() == code) return v;
    }
    return null;
  }

  Future<void> _resumeScanning() async {
    if (!mounted) return;
    setState(() => _handling = false);
    try {
      await _controller.start();
    } catch (e) {
      debugPrint('[GateScan] Scanner restart failed: $e');
    }
  }

  Future<void> _showNotFound(String code) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: false,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.search_off_rounded, size: 44, color: Color(0xFFEF4444)),
            const SizedBox(height: 12),
            const Text(
              'Pass not found in your scope',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text(
              'No visit matching code "$code" was found among the visits you are authorized to see. '
              'It may belong to another host, or be an invalid pass.',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => Navigator.pop(ctx),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF6366F1),
                  foregroundColor: Colors.white,
                ),
                child: const Text('Scan Again'),
              ),
            ),
          ],
        ),
      ),
    );
    await _resumeScanning();
  }

  Future<void> _showVisitActions(VmsVisitModel visit) async {
    final rbac = context.read<AuthProvider>().rbac;
    final vmsProv = context.read<VmsProvider>();

    // Guard: even though the list is scoped, double-check authority.
    final inScope = rbac.isVisitInScope(visit);

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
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
              Row(
                children: [
                  AppUi.avatar(visit.photoUrl ?? visit.gatePhotoUrl, visit.visitorName,
                      radius: 24, color: visit.statusColor),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          visit.visitorName,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          '${visit.organization.isNotEmpty ? visit.organization : "Guest"} · Host: ${visit.hostEmployeeName}',
                          style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: visit.statusColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      visit.displayStatus,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.bold,
                        color: visit.statusColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (visit.passCode != null)
                Text(
                  'Pass Code: ${visit.passCode}',
                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace', color: Color(0xFF6366F1)),
                ),
              const SizedBox(height: 18),

              if (!inScope) ...[
                _lockedNote('You are not authorized to action this visit.'),
              ] else ...[
                // Show the most relevant gate action(s) for the visit's status.
                if ((visit.isScheduled ||
                        visit.status == 'approved' ||
                        visit.status == 'pending_approval') &&
                    rbac.canCheckIn(visit))
                  _actionButton(
                    label: 'Check In Visitor',
                    icon: Icons.login,
                    color: const Color(0xFF10B981),
                    onTap: () => _runAction(
                      ctx,
                      // Same NDA-signing / reasoned-override path as the kiosk.
                      () => checkInWithGuardOverride(
                        context,
                        visitorName: visit.visitorName,
                        allowSecurityOverride: rbac.canManageWatchlist,
                        vms: vmsProv,
                        visitId: visit.id,
                        checkIn: (compliance, security, reason) => vmsProv.checkInVisit(
                          visit.id,
                          passCode: visit.passCode,
                          guardOverride: compliance,
                          guardSecurityOverride: security,
                          guardOverrideReason: reason,
                        ),
                      ),
                    ),
                  ),
                if (visit.status == 'pending_approval' && rbac.canApprove(visit)) ...[
                  const SizedBox(height: 10),
                  _actionButton(
                    label: 'Approve Entry',
                    icon: Icons.check_circle_outline,
                    color: const Color(0xFF4338CA),
                    onTap: () => _runAction(ctx, () => vmsProv.approveVisit(visit.id)),
                  ),
                ],
                if (visit.isCheckedIn && rbac.canCheckOut(visit)) ...[
                  const SizedBox(height: 10),
                  _actionButton(
                    label: 'Check Out Visitor',
                    icon: Icons.logout,
                    color: const Color(0xFF64748B),
                    onTap: () => _runAction(
                      ctx,
                      () => checkOutWithGuardOverride(
                        context,
                        visitorName: visit.visitorName,
                        checkOut: (reason) => vmsProv.checkOutVisit(
                          visit.id,
                          guardOverride: reason != null,
                          guardOverrideReason: reason,
                        ),
                      ),
                    ),
                  ),
                ],
                if (visit.isCheckedOut) _lockedNote('This visitor has already departed.'),
                if (visit.isRejected) _lockedNote('This visit was rejected — entry is not permitted.'),
              ],

              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Close'),
                ),
              ),
            ],
          ),
        );
      },
    );

    await _resumeScanning();
  }

  Widget _actionButton({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 18),
        label: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
        style: ElevatedButton.styleFrom(
          backgroundColor: color,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 13),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
    );
  }

  Widget _lockedNote(String text) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF64748B).withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline, size: 15, color: Color(0xFF64748B)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
          ),
        ],
      ),
    );
  }

  Future<void> _runAction(
    BuildContext sheetCtx,
    Future<Map<String, dynamic>> Function() action,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(sheetCtx);
    final res = await action();
    if (!mounted) return;
    if (res['overrideCancelled'] == true) return; // guard backed out of an override
    messenger.showSnackBar(
      SnackBar(
        content: Text(res['message']?.toString() ?? res['error']?.toString() ?? 'Done'),
        backgroundColor: res['success'] == true ? const Color(0xFF10B981) : const Color(0xFFEF4444),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Scan Gate Pass'),
        actions: [
          IconButton(
            tooltip: 'Toggle torch',
            icon: const Icon(Icons.flash_on),
            onPressed: () => _controller.toggleTorch(),
          ),
          IconButton(
            tooltip: 'Flip camera',
            icon: const Icon(Icons.cameraswitch),
            onPressed: () => _controller.switchCamera(),
          ),
        ],
      ),
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
          ),
          // Simple viewfinder overlay
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white.withValues(alpha: 0.85), width: 2.5),
                borderRadius: BorderRadius.circular(18),
              ),
            ),
          ),
          Positioned(
            bottom: 40,
            left: 0,
            right: 0,
            child: Column(
              children: [
                if (_handling)
                  const CircularProgressIndicator(color: Colors.white)
                else
                  const Text(
                    'Align the visitor pass QR within the frame',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:provider/provider.dart';

import '../../../core/platform/device_network.dart';
import '../../../providers/auth_provider.dart';
import '../../auth/presentation/screens/auth_gate.dart';
import '../../vms/presentation/screens/kiosk_camera_utils.dart';
import '../data/access_terminal_api.dart';
import '../data/local_control_client.dart';
import 'offline_access_sheet.dart';

/// Access Control terminal: a phone/tablet mounted at a door, signed in by
/// scanning that door controller's Login QR. It recognises faces and asks the
/// platform to open the door (`recognize-open`); when the platform or the
/// controller is unreachable it offers PIN-gated offline control over the
/// controller's own Wi-Fi hotspot.
class AccessTerminalScreen extends StatefulWidget {
  const AccessTerminalScreen({super.key});

  @override
  State<AccessTerminalScreen> createState() => _AccessTerminalScreenState();
}

enum _Boot { loading, ready, unbound }

class _AccessTerminalScreenState extends State<AccessTerminalScreen> with WidgetsBindingObserver {
  final _api = AccessTerminalApi.instance;
  final _perf = detectKioskPerfProfile();

  _Boot _boot = _Boot.loading;
  AcController? _controller;
  String? _bootError;
  bool _controllerFromCache = false;

  // Connectivity
  bool _cloudReachable = true;
  int _cloudFailures = 0;
  bool _terminalLocked = false;
  int _pendingOffline = 0;
  Timer? _statusTimer;
  Timer? _heartbeatTimer;

  // Camera / FR
  List<CameraDescription> _cameras = [];
  int _cameraIndex = 0;
  CameraController? _camera;
  bool _cameraReady = false;
  String? _cameraError;
  bool _streaming = false;
  bool _detecting = false;
  bool _capturing = false;
  bool _modalOpen = false;
  DateTime _lastDetection = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _cooldownUntil = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastFrame = DateTime.now();
  Timer? _watchdog;
  late final FaceDetector _faceDetector = FaceDetector(
    options: FaceDetectorOptions(performanceMode: FaceDetectorMode.fast, minFaceSize: _perf.minFaceSize),
  );

  // Rotation auto-calibration (same strategy as the VMS kiosk).
  static const List<int> _rotationCandidates = [270, 90, 0, 180];
  int? _rotationOverride;
  int _rotationProbe = -1;
  bool _rotationLocked = false;
  int? _lockedAtDeg;
  int _zeroFaceStreak = 0;

  // Result overlay
  AcAttempt? _result;
  Timer? _resultTimer;
  String _prompt = 'Look at the camera to unlock';

  bool get _shouldScan =>
      mounted &&
      _boot == _Boot.ready &&
      _cameraReady &&
      !_terminalLocked &&
      !_modalOpen &&
      _result == null &&
      !_capturing &&
      _cloudReachable;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    DeviceNetwork.instance.keepScreenOn(true);
    _bootstrap();
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _statusTimer?.cancel();
    _heartbeatTimer?.cancel();
    _watchdog?.cancel();
    _resultTimer?.cancel();
    _stopStream();
    _camera?.dispose();
    _faceDetector.close();
    DeviceNetwork.instance.keepScreenOn(false);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _statusTimer?.cancel();
      _heartbeatTimer?.cancel();
      _watchdog?.cancel();
      // A door-open capture in flight owns the camera; release once it ends.
      if (_capturing) {
        _stopStream();
      } else {
        // The OS revokes the camera in background; release so resume builds
        // a fresh session instead of streaming from a dead one.
        _releaseCamera();
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_boot != _Boot.ready) return; // bootstrap starts timers + camera itself
      _startTimers();
      _refreshStatus();
      if (_cameras.isEmpty) {
        _initCamera();
      } else if (!_capturing) {
        // Camera was released on pause; if a capture was in flight it keeps
        // its controller and the 4s watchdog recovers a stalled stream after.
        _startCamera(_cameras[_cameraIndex]);
      }
    }
  }

  // ── Boot ───────────────────────────────────────────────────────────────────

  Future<void> _bootstrap() async {
    setState(() {
      _boot = _Boot.loading;
      _bootError = null;
    });
    final r = await _api.whoAmI();
    if (!mounted) return;
    if (r.controller == null) {
      setState(() {
        _boot = _Boot.unbound;
        _bootError = r.error ?? 'This terminal is not linked to a controller.';
      });
      return;
    }
    setState(() {
      _controller = r.controller;
      _controllerFromCache = r.fromCache;
      _cloudReachable = !r.fromCache;
      _boot = _Boot.ready;
    });
    _pendingOffline = (await OfflineEventStore.instance.pending()).length;
    // The screen may have been closed while we awaited: don't start timers
    // that nothing would ever cancel.
    if (!mounted || _disposed) return;
    _startTimers();
    _sendHeartbeat();
    if (!r.fromCache) _syncOffline();
    await _initCamera();
  }

  void _startTimers() {
    _statusTimer?.cancel();
    _statusTimer = Timer.periodic(const Duration(seconds: 30), (_) => _refreshStatus());
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 30), (_) => _sendHeartbeat());
    _watchdog?.cancel();
    _watchdog = Timer.periodic(const Duration(seconds: 4), (_) => _checkPipeline());
  }

  Future<void> _refreshStatus() async {
    if (_boot != _Boot.ready || _modalOpen) return;
    final r = await _api.whoAmI();
    if (!mounted) return;
    if (r.controller == null && !r.fromCache && r.error != null && !_isTransportMessage(r.error!)) {
      // The controller was unlinked/removed while we were running.
      setState(() {
        _boot = _Boot.unbound;
        _bootError = r.error;
      });
      _stopStream();
      return;
    }
    final wasReachable = _cloudReachable;
    setState(() {
      if (r.controller != null) _controller = r.controller;
      _controllerFromCache = r.fromCache;
      _markCloud(!r.fromCache && r.controller != null);
    });
    if (!wasReachable && _cloudReachable) {
      _syncOffline();
      _startStream();
    }
  }

  bool _isTransportMessage(String m) => m.toLowerCase().contains('reach');

  void _markCloud(bool ok) {
    if (ok) {
      _cloudFailures = 0;
      _cloudReachable = true;
    } else {
      _cloudFailures++;
      // Two consecutive failures before declaring an outage (one blip is noise).
      if (_cloudFailures >= 2) _cloudReachable = false;
    }
  }

  Future<void> _sendHeartbeat() async {
    if (!mounted || _disposed) return;
    final auth = context.read<AuthProvider>();
    final id = auth.user?.id;
    if (id == null || _controller == null) return;
    final status = await _api.heartbeat(deviceIdentifier: id, controllerName: _controller!.name);
    if (!mounted) return;
    if (status == 'locked' && !_terminalLocked) {
      setState(() => _terminalLocked = true);
      _stopStream();
    } else if (status == 'ok' && _terminalLocked) {
      setState(() => _terminalLocked = false);
      _startStream();
    }
  }

  Future<void> _syncOffline() async {
    final left = await OfflineEventStore.instance.sync();
    if (mounted) setState(() => _pendingOffline = left);
  }

  // ── Camera ─────────────────────────────────────────────────────────────────

  Future<void> _initCamera() async {
    try {
      _cameras = await availableCameras();
      if (!mounted) return;
      if (_cameras.isEmpty) {
        setState(() => _cameraError = 'No camera found on this device.');
        return;
      }
      final front = _cameras.indexWhere((c) => c.lensDirection == CameraLensDirection.front);
      _cameraIndex = front >= 0 ? front : 0;
      await _startCamera(_cameras[_cameraIndex]);
    } on CameraException catch (e) {
      if (!mounted) return;
      setState(() => _cameraError = e.code == 'CameraAccessDenied'
          ? 'Camera permission is required. Allow it in Settings, then tap Retry.'
          : 'Camera unavailable: ${e.description ?? e.code}');
    } catch (e) {
      if (mounted) setState(() => _cameraError = 'Camera unavailable: $e');
    }
  }

  bool _disposed = false;
  Future<void>? _cameraStarting;

  /// Detaches the controller from the tree before disposing it.
  Future<void> _releaseCamera() async {
    await _stopStream();
    final old = _camera;
    if (old == null) return;
    _camera = null;
    if (mounted && !_disposed) {
      setState(() => _cameraReady = false);
    } else {
      _cameraReady = false;
    }
    try {
      await old.dispose();
    } catch (_) {}
  }

  /// Single-flight: the 4s watchdog, resume and camera switch can overlap;
  /// two concurrent starts used to leak a controller (camera stays locked).
  Future<void> _startCamera(CameraDescription description) {
    if (_disposed) return Future.value();
    return _cameraStarting ??= _doStartCamera(description).whenComplete(() => _cameraStarting = null);
  }

  Future<void> _doStartCamera(CameraDescription description) async {
    await _releaseCamera();
    await Future.delayed(const Duration(milliseconds: 200));
    if (!mounted || _disposed) return;
    final c = CameraController(
      description,
      _perf.cameraResolution,
      enableAudio: false,
      imageFormatGroup: Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888,
    );
    try {
      await c.initialize();
      if (!mounted || _disposed) {
        await c.dispose();
        return;
      }
      _camera = c;
      setState(() {
        _cameraReady = true;
        _cameraError = null;
      });
      _startStream();
    } on CameraException catch (e) {
      try {
        await c.dispose();
      } catch (_) {}
      if (!mounted) return;
      setState(() => _cameraError = e.code.startsWith('CameraAccessDenied')
          ? 'Camera permission is required. Allow it in Settings, then tap Retry.'
          : 'Failed to start camera: ${e.description ?? e.code}');
    }
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2) return;
    _cameraIndex = (_cameraIndex + 1) % _cameras.length;
    _rotationLocked = false;
    _rotationOverride = null;
    _rotationProbe = -1;
    await _startCamera(_cameras[_cameraIndex]);
  }

  void _startStream() {
    final c = _camera;
    if (!_shouldScan || c == null || !c.value.isInitialized || _streaming || c.value.isStreamingImages) return;
    try {
      c.startImageStream(_onFrame);
      _streaming = true;
      _lastFrame = DateTime.now();
    } catch (_) {
      _streaming = false;
    }
  }

  Future<void> _stopStream() async {
    final c = _camera;
    if (c == null || !_streaming) return;
    _streaming = false;
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
    } catch (_) {}
  }

  /// Restarts a stalled pipeline (some Camera2 HALs silently stop delivering).
  void _checkPipeline() {
    // Never restart while a capture or a start is already in flight.
    if (!_shouldScan || _capturing || _cameraStarting != null) return;
    if (!_streaming) {
      _startStream();
      return;
    }
    if (DateTime.now().difference(_lastFrame) > const Duration(seconds: 6)) {
      _streaming = false;
      if (_cameras.isNotEmpty) _startCamera(_cameras[_cameraIndex]);
    }
  }

  Future<void> _onFrame(CameraImage image) async {
    _lastFrame = DateTime.now();
    if (_disposed || _detecting || !_shouldScan) return;
    final now = DateTime.now();
    if (now.difference(_lastDetection) < _perf.detectionThrottle || now.isBefore(_cooldownUntil)) return;
    _lastDetection = now;

    final c = _camera;
    if (c == null) return;
    final deg = deviceOrientationDegreesFor(c);
    if (_rotationLocked && _lockedAtDeg != null && _lockedAtDeg != deg) {
      _rotationLocked = false;
      _rotationOverride = null;
      _rotationProbe = -1;
      _zeroFaceStreak = 0;
    }
    final input = inputImageFromCameraImage(image, c.description, deg, rotationOverrideDegrees: _rotationOverride);
    if (input == null) return;

    _detecting = true;
    try {
      final faces = await _faceDetector.processImage(input);
      if (!mounted) return;
      if (faces.isEmpty) {
        _zeroFaceStreak++;
        if (!_rotationLocked && _zeroFaceStreak >= 12) {
          _zeroFaceStreak = 0;
          _rotationProbe = (_rotationProbe + 1) % _rotationCandidates.length;
          _rotationOverride = _rotationCandidates[_rotationProbe];
        }
        return;
      }
      _zeroFaceStreak = 0;
      if (!_rotationLocked) {
        _rotationLocked = true;
        _lockedAtDeg = deg;
      }
      if (faces.length > 1) {
        _setPrompt('One person at a time, please');
        _cooldownUntil = DateTime.now().add(const Duration(milliseconds: 1200));
        return;
      }
      await _captureAndOpen();
    } catch (e) {
      // Transient ML Kit error — next frame retries. Logged so a persistent
      // failure (bad frame format, closed detector) is diagnosable.
      debugPrint('[AccessTerminal] frame processing error: $e');
    } finally {
      _detecting = false;
    }
  }

  void _setPrompt(String p) {
    if (_prompt != p && mounted) setState(() => _prompt = p);
  }

  Future<void> _captureAndOpen() async {
    final c = _camera;
    final ctrl = _controller;
    if (c == null || ctrl == null || _capturing) return;
    setState(() {
      _capturing = true;
      _prompt = 'Verifying…';
    });
    await _stopStream();
    AcAttempt attempt;
    try {
      final shot = await c.takePicture().timeout(const Duration(seconds: 5));
      final raw = await shot.readAsBytes();
      try {
        await File(shot.path).delete();
      } catch (_) {}
      final small = await downscaleImageBytes(raw, maxWidth: 512);
      final b64 = await encodeBase64Async(small.bytes);
      attempt = await _api.recognizeOpen(deviceId: ctrl.deviceId, frameBase64: b64);
    } on TimeoutException {
      attempt = const AcAttempt(decision: AcDecision.error, headline: 'Camera timed out', detail: 'Retrying…');
      if (_cameras.isNotEmpty) unawaited(_startCamera(_cameras[_cameraIndex]));
    } catch (e) {
      attempt = AcAttempt(decision: AcDecision.error, headline: 'Capture failed', detail: e.toString());
    }
    if (!mounted) return;

    if (attempt.networkError) {
      setState(() => _markCloud(false));
    } else if (attempt.decision != AcDecision.error) {
      setState(() => _markCloud(true));
    }
    if (attempt.isGranted) HapticFeedback.heavyImpact();
    if (attempt.decision == AcDecision.denied ||
        attempt.decision == AcDecision.inactive ||
        attempt.decision == AcDecision.watchlisted ||
        attempt.decision == AcDecision.authorizedNotOpened) {
      HapticFeedback.vibrate();
    }
    _showResult(attempt);
  }

  void _showResult(AcAttempt a) {
    _resultTimer?.cancel();
    final hold = a.isQuiet
        ? const Duration(milliseconds: 1200)
        : (a.isGranted ? const Duration(seconds: 4) : const Duration(seconds: 5));
    setState(() {
      _capturing = false;
      _result = a;
    });
    _resultTimer = Timer(hold, _clearResult);
  }

  void _clearResult() {
    if (!mounted) return;
    _resultTimer?.cancel();
    // Server suppresses a repeat grant within 6s; matching that client-side avoids
    // re-sending the same face that is still standing in front of the camera.
    _cooldownUntil = DateTime.now().add(const Duration(seconds: 3));
    setState(() {
      _result = null;
      _prompt = 'Look at the camera to unlock';
    });
    _startStream();
  }

  // ── Actions ────────────────────────────────────────────────────────────────

  Future<void> _openOffline() async {
    final ctrl = _controller ?? await _api.cachedController();
    if (ctrl == null || !mounted) return;
    setState(() => _modalOpen = true);
    await _stopStream();
    if (!mounted) return;
    await showOfflineAccessSheet(context, ctrl);
    if (!mounted) return;
    setState(() => _modalOpen = false);
    _pendingOffline = (await OfflineEventStore.instance.pending()).length;
    await _refreshStatus();
    _startStream();
  }

  Future<void> _confirmSignOut() async {
    setState(() => _modalOpen = true);
    await _stopStream();
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign out this terminal?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: Text(
          'The door at ${_controller?.name ?? 'this controller'} will stop accepting face unlock from this phone '
          'until the controller QR is scanned again.'
          '${_pendingOffline > 0 ? '\n\n$_pendingOffline offline action(s) are not synced yet and will be discarded.' : ''}',
          style: const TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFDC2626), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (ok != true) {
      setState(() => _modalOpen = false);
      _startStream();
      return;
    }
    await _signOut();
  }

  Future<void> _signOut() async {
    final auth = context.read<AuthProvider>();
    final nav = Navigator.of(context);
    await _api.clearCache();
    await OfflineEventStore.instance.clear();
    await auth.logout();
    nav.pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const AuthGate()), (r) => false);
  }

  // ── UI ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false, // a door terminal must not be backed out of
      child: Scaffold(
        backgroundColor: const Color(0xFF0B1220),
        body: SafeArea(
          child: switch (_boot) {
            _Boot.loading => _centerMessage(
                icon: null,
                title: 'Connecting to the door controller…',
                body: null,
              ),
            _Boot.unbound => _centerMessage(
                icon: Icons.link_off_rounded,
                title: 'Terminal not linked',
                body: _bootError,
                actions: [
                  ElevatedButton(onPressed: _bootstrap, child: const Text('Retry')),
                  const SizedBox(width: 10),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                    onPressed: _signOut,
                    child: const Text('Scan a new QR'),
                  ),
                ],
              ),
            _Boot.ready => _terminal(),
          },
        ),
      ),
    );
  }

  Widget _centerMessage({IconData? icon, required String title, String? body, List<Widget> actions = const []}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon == null)
              const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
            else
              Icon(icon, size: 44, color: const Color(0xFFFCA5A5)),
            const SizedBox(height: 16),
            Text(title, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
            if (body != null) ...[
              const SizedBox(height: 8),
              Text(body, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 13, height: 1.4)),
            ],
            if (actions.isNotEmpty) ...[const SizedBox(height: 18), Row(mainAxisSize: MainAxisSize.min, children: actions)],
          ],
        ),
      ),
    );
  }

  Widget _terminal() {
    final ctrl = _controller!;
    return Column(
      children: [
        _header(ctrl),
        _statusBanner(ctrl),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _cameraView(),
                  if (_result != null) _resultOverlay(_result!),
                  if (_terminalLocked) _lockedOverlay(),
                ],
              ),
            ),
          ),
        ),
        _footer(ctrl),
      ],
    );
  }

  Widget _header(AcController ctrl) {
    final online = _cloudReachable && ctrl.online;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 6, 4),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: const Color(0xFF1E293B), borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.sensor_door_rounded, color: Colors.white, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(ctrl.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
                Text(ctrl.location ?? ctrl.actionSummary ?? 'Access terminal', maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5)),
              ],
            ),
          ),
          Semantics(
            label: online ? 'Controller online' : 'Controller or platform offline',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: online ? const Color(0xFF052E16) : const Color(0xFF450A0A),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: online ? const Color(0xFF16A34A) : const Color(0xFFDC2626)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.circle, size: 8, color: online ? const Color(0xFF22C55E) : const Color(0xFFEF4444)),
                  const SizedBox(width: 5),
                  Text(online ? 'ONLINE' : 'OFFLINE',
                      style: TextStyle(
                          fontSize: 10.5, fontWeight: FontWeight.w800, color: online ? const Color(0xFF86EFAC) : const Color(0xFFFCA5A5))),
                ],
              ),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Terminal options',
            icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
            onSelected: (v) {
              if (v == 'switch') _switchCamera();
              if (v == 'offline') _openOffline();
              if (v == 'refresh') _refreshStatus();
              if (v == 'signout') _confirmSignOut();
            },
            itemBuilder: (_) => [
              if (_cameras.length > 1) const PopupMenuItem(value: 'switch', child: Text('Switch camera')),
              const PopupMenuItem(value: 'refresh', child: Text('Refresh status')),
              const PopupMenuItem(value: 'offline', child: Text('Offline access')),
              const PopupMenuItem(value: 'signout', child: Text('Sign out terminal')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statusBanner(AcController ctrl) {
    String? text;
    Color color = const Color(0xFFF59E0B);
    if (!_cloudReachable) {
      text = 'Platform unreachable — face unlock is paused. Use offline access to open the door.';
      color = const Color(0xFFEF4444);
    } else if (!ctrl.online) {
      final mins = ((ctrl.offlineForSec ?? 0) / 60).round();
      text = 'Controller offline${mins > 0 ? ' for ${mins}m' : ''} — the door cannot open from face unlock. Ask security or use offline access.';
    } else if (_pendingOffline > 0) {
      text = '$_pendingOffline offline action(s) waiting to sync.';
      color = const Color(0xFF38BDF8);
    }
    if (text == null) return const SizedBox.shrink();
    final showOffline = !_cloudReachable || !ctrl.online;
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 6, 14, 0),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Row(
        children: [
          Icon(showOffline ? Icons.cloud_off_rounded : Icons.sync_rounded, color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 12, height: 1.3))),
          if (showOffline && ctrl.offlineEnabled)
            TextButton(
              style: TextButton.styleFrom(foregroundColor: color),
              onPressed: _openOffline,
              child: const Text('Offline access', style: TextStyle(fontWeight: FontWeight.w800)),
            )
          else if (_pendingOffline > 0 && _cloudReachable)
            TextButton(onPressed: _syncOffline, child: const Text('Sync now')),
        ],
      ),
    );
  }

  Widget _cameraView() {
    if (_cameraError != null) {
      return Container(
        color: const Color(0xFF111827),
        alignment: Alignment.center,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.no_photography_rounded, color: Color(0xFFFCA5A5), size: 40),
            const SizedBox(height: 10),
            Text(_cameraError!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 13)),
            const SizedBox(height: 12),
            ElevatedButton(onPressed: _initCamera, child: const Text('Retry camera')),
          ],
        ),
      );
    }
    final c = _camera;
    if (!_cameraReady || c == null || !c.value.isInitialized) {
      return const ColoredBox(
        color: Color(0xFF111827),
        child: Center(child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2)),
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: c.value.previewSize?.height ?? 480,
            height: c.value.previewSize?.width ?? 640,
            child: CameraPreview(c),
          ),
        ),
        // Face guide
        Center(
          child: Container(
            width: 230,
            height: 290,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(140),
              border: Border.all(color: Colors.white.withValues(alpha: 0.55), width: 2),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 18,
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(20)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_capturing) ...[
                    const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    _cloudReachable ? _prompt : 'Face unlock paused — platform offline',
                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _resultOverlay(AcAttempt a) {
    final (Color bg, IconData icon) = switch (a.decision) {
      AcDecision.granted || AcDecision.duplicate => (const Color(0xFF15803D), Icons.lock_open_rounded),
      AcDecision.grantedUnconfirmed => (const Color(0xFF15803D), Icons.lock_open_rounded),
      AcDecision.authorizedNotOpened => (const Color(0xFFB45309), Icons.door_front_door_outlined),
      AcDecision.inactive => (const Color(0xFFB91C1C), Icons.person_off_rounded),
      AcDecision.watchlisted => (const Color(0xFF7F1D1D), Icons.gpp_bad_rounded),
      AcDecision.denied || AcDecision.conflict || AcDecision.notRecognized => (const Color(0xFFB91C1C), Icons.block_rounded),
      AcDecision.noFace => (const Color(0xFF334155), Icons.face_retouching_off_rounded),
      AcDecision.unavailable || AcDecision.error => (const Color(0xFF475569), Icons.error_outline_rounded),
    };
    final showOfflineCta = a.networkError || (a.decision == AcDecision.authorizedNotOpened && a.reason == 'controller_offline');
    return Semantics(
      liveRegion: true,
      label: '${a.headline}. ${a.detail}',
      child: GestureDetector(
        onTap: _clearResult,
        child: Container(
          color: bg.withValues(alpha: 0.92),
          padding: const EdgeInsets.all(24),
          alignment: Alignment.center,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white, size: 72),
              const SizedBox(height: 14),
              Text(a.headline, textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w900)),
              const SizedBox(height: 8),
              Text(a.detail, textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.4)),
              if (a.confidence != null && a.isGranted) ...[
                const SizedBox(height: 6),
                Text('Match ${(a.confidence! * 100).toStringAsFixed(0)}%',
                    style: const TextStyle(color: Colors.white70, fontSize: 12)),
              ],
              if (showOfflineCta && (_controller?.offlineEnabled ?? false)) ...[
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white)),
                  onPressed: () {
                    _clearResult();
                    _openOffline();
                  },
                  icon: const Icon(Icons.wifi_tethering_rounded),
                  label: const Text('Offline access'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _lockedOverlay() => Container(
        color: const Color(0xF20B1220),
        alignment: Alignment.center,
        padding: const EdgeInsets.all(24),
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_rounded, color: Colors.white, size: 54),
            SizedBox(height: 12),
            Text('Terminal locked', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
            SizedBox(height: 6),
            Text('An administrator locked this terminal. It unlocks automatically when released.',
                textAlign: TextAlign.center, style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 13)),
          ],
        ),
      );

  Widget _footer(AcController ctrl) {
    final cached = _controllerFromCache
        ? 'Showing last known controller state (${_ago(ctrl.fetchedAt)}).'
        : (ctrl.actionSummary ?? '${ctrl.actionVerb} · ${ctrl.actionSeconds}s');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Row(
        children: [
          const Icon(Icons.bolt_rounded, color: Color(0xFF64748B), size: 16),
          const SizedBox(width: 6),
          Expanded(child: Text(cached, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5))),
        ],
      ),
    );
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes}m ago';
    if (d.inDays < 1) return '${d.inHours}h ago';
    return '${d.inDays}d ago';
  }
}

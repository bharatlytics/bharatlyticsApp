import 'dart:async';
import 'dart:convert';
import 'dart:io' show File, Platform;
import 'dart:ui' as ui;
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:intl/intl.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';

import '../../../../core/config/app_config.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/platform/client_platform.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/security/device_fingerprint_service.dart';
import '../../../../core/services/device_fleet_service.dart';
import '../../../../models/employee_model.dart';
import '../../../../models/vms_visit_model.dart';
import '../../../../providers/auth_provider.dart';
import '../../../../providers/employee_provider.dart';
import '../../../../providers/vms_provider.dart';
import '../../../auth/presentation/screens/auth_gate.dart';
import 'kiosk_camera_utils.dart';
import '../widgets/guard_override_dialog.dart';
import '../widgets/visitor_face_capture.dart';
import '../widgets/kiosk_gate_board.dart';

/// Widget-scoped live clock. Rebuilds only its own two Text lines every second
/// instead of the entire kiosk screen.
class _KioskClock extends StatefulWidget {
  const _KioskClock();

  @override
  State<_KioskClock> createState() => _KioskClockState();
}

class _KioskClockState extends State<_KioskClock> {
  final ValueNotifier<DateTime> _now = ValueNotifier<DateTime>(DateTime.now());
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      _now.value = DateTime.now();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _now.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DateTime>(
      valueListenable: _now,
      builder: (context, now, _) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              DateFormat('hh:mm a').format(now),
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
            ),
            Text(
              DateFormat('EEE, MMM d').format(now),
              style: const TextStyle(fontSize: 9.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
            ),
          ],
        );
      },
    );
  }
}

/// Fullscreen, zero-scroll, white-themed Hardware Kiosk Terminal for VMS Gate Tablets & Mobiles.
/// Features AI Face Recognition Check-In, QR Pass Scanner, Searchable Host Directory Walk-In,
/// Visitor Departure, and PIN-protected admin lock.
/// Fullscreen, zero-scroll, white-themed Hardware Kiosk Terminal for VMS Gate Tablets & Mobiles.
/// Features Direct Fullscreen Live AI Camera View with continuous face recognition,
/// instant verified visitor/employee check-in/out overlays, unknown visitor walk-in registration,
/// QR pass scanner, and PIN-protected admin lock.
enum _FaceQualityState {
  idle,
  noFace,
  multipleFaces,
  poorAlignment,
  tooFar,
  validFace,
}

class VmsKioskScreen extends StatefulWidget {
  const VmsKioskScreen({super.key});

  @override
  State<VmsKioskScreen> createState() => _VmsKioskScreenState();
}

class _VmsKioskScreenState extends State<VmsKioskScreen> with WidgetsBindingObserver implements KioskRemoteOpsListener {
  // Coarse hardware tier drives resolution, scan cadence, and telemetry cadence.
  final KioskPerfProfile _perf = detectKioskPerfProfile();

  // Camera & Face Detection
  CameraController? _cameraController;
  List<CameraDescription> _cameras = [];
  int _cameraIndex = -1;
  bool _isCameraInitialized = false;
  String? _cameraError;

  // Image-stream detection state (replaces per-scan takePicture polling).
  bool _isStreaming = false;
  bool _detectingFrame = false;
  DateTime _lastDetectionAt = DateTime.fromMillisecondsSinceEpoch(0);
  // Cooldown so we don't re-upload the same recognized/unknown person repeatedly.
  DateTime _cooldownUntil = DateTime.fromMillisecondsSinceEpoch(0);

  late final FaceDetector _faceDetector = FaceDetector(
    options: FaceDetectorOptions(
      enableLandmarks: false,
      enableContours: false,
      enableClassification: false,
      enableTracking: false,
      performanceMode: FaceDetectorMode.fast,
      minFaceSize: _perf.minFaceSize,
    ),
  );

  bool _isProcessing = false;
  bool _isTakingSnapshot = false;
  bool _isModalOpen = false;
  String? _capturedFrameBase64;
  String _capturedFrameMime = 'image/jpeg'; // MIME of the captured still bytes
  Map<String, dynamic>? _matchedPerson;
  VmsVisitModel? _matchedVisit;
  /// True when we could NOT reach the server to verify this person's visit.
  /// "Unknown" must never be rendered as "no visit exists".
  bool _visitLookupFailed = false;
  /// True while the background visit lookup is still in flight.
  bool _isResolvingVisit = false;
  bool _isUnknownPerson = false;
  String? _unknownFaceBase64;
  String? _statusText;

  /// Whether a face is currently visible. That's the ONLY visual state we track
  /// now — no alignment/size/centering machine (it produced stale indicators).
  bool _faceDetected = false;
  static const String _kIdlePrompt = 'Look at the camera to check in';

  // ── Rotation auto-calibration ────────────────────────────────────────────
  // The correct ML Kit rotation for a camera buffer varies by device/plugin
  // convention. Getting it wrong means ML Kit reports zero faces forever, with
  // no visible clue. Rather than trust one formula on every handset, we probe:
  // if nothing is ever detected we cycle through the remaining rotations, and
  // lock onto the first one that actually yields a face.
  static const List<int> _rotationCandidates = [270, 90, 0, 180];
  int? _rotationOverride; // null => use the computed formula
  int _rotationProbeIndex = -1;
  int _zeroFaceStreak = 0;
  bool _rotationLocked = false;
  int? _lockedAtOrientationDeg; // device orientation when we locked

  Timer? _unknownDismissTimer;
  // Recently-actioned person: ignore their face for a short window so they are
  // not immediately re-matched into the opposite action.
  String? _suppressedPersonKey;
  DateTime _suppressedUntil = DateTime.fromMillisecondsSinceEpoch(0);
  // Increments per FR match; a late visit-lookup reply carrying an older value
  // is discarded (name comparison alone mixed up same-name visitors).
  int _matchSeq = 0;

  final _scaffoldKey = GlobalKey<ScaffoldState>();

  // FR Service Health
  String _frStatus = 'checking'; // 'online' | 'offline' | 'degraded' | 'unknown'
  String? _frStatusDetail;
  int? _frRosterSize;
  Timer? _telemetryTimer;
  Timer? _frHealthTimer; // periodic FR/server health re-poll (auto-recovery)
  bool _frHealthCheckInFlight = false;
  int _frHealthMisses = 0;
  /// When the current ML Kit detection started; the watchdog clears a hung one.
  DateTime? _detectStartedAt;

  // ── Pipeline self-healing ────────────────────────────────────────────────
  // The scan pipeline has several gates (stream alive, snapshot in flight,
  // result on screen, cooldown). Historically any one of them getting stuck
  // silently killed recognition until the app was restarted. The watchdog makes
  // recovery deterministic: if we SHOULD be scanning but no camera frame has
  // arrived recently, it restarts the stream, then the camera.
  Timer? _pipelineWatchdog;
  DateTime _lastFrameAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _watchdogStrikes = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<VmsProvider>().refreshAll();
      context.read<EmployeeProvider>().fetchEmployees();
      _checkFrHealth();
      _initCamera();

      // Start Enterprise Device Fleet Telemetry & Live WebSocket Command Listener
      final auth = context.read<AuthProvider>();
      // Fleet telemetry + remote commands are only for provisioned device
      // sessions. Identity comes from this device's own login: the server
      // sends `deviceIdentifier`, and also broadcasts commands on
      // `device_<device _id>` (= user.id for device sessions), so older
      // servers that omit the identifier still reach the right kiosk.
      if (auth.token != null && auth.user != null && auth.user!.isDevice) {
        DeviceFleetService().startFleetManagement(
          token: auth.token!,
          companyId: auth.user!.companyId ?? '',
          userId: auth.user!.id,
          userName: auth.user!.name,
          deviceIdentifier: auth.deviceIdentifier,
          listener: this,
        );
      }
    });

    // Fallback liveness/location heartbeat
    _telemetryTimer = Timer.periodic(_perf.telemetryInterval, (_) {
      if (mounted) _sendSessionTelemetryAndLocation();
    });

    // Continuously re-poll FR/server health so the kiosk auto-recovers to
    // "AI LIVE" once the server is back up (instead of staying stuck on
    // CHECKING / Scanning paused after a startup or transient outage).
    _startFrHealthPolling();

    // Self-healing watchdog for the scan pipeline.
    _startPipelineWatchdog();
  }

  /// True when the kiosk should currently be actively scanning for faces.
  bool get _shouldBeScanning =>
      _frStatus == 'online' &&
      !_isModalOpen &&
      _matchedPerson == null &&
      !_isUnknownPerson &&
      !_isProcessing &&
      !_isTakingSnapshot &&
      _isCameraInitialized;

  void _startPipelineWatchdog() {
    _pipelineWatchdog?.cancel();
    _pipelineWatchdog = Timer.periodic(const Duration(milliseconds: 1500), (_) {
      if (!mounted) return;
      if (!_shouldBeScanning) {
        // Legitimately paused (result on screen, modal open, offline). Not stuck.
        _watchdogStrikes = 0;
        return;
      }

      // Frames keep arriving but a hung ML Kit call holds the gate shut: every
      // frame was skipped and the kiosk looked idle with a face in view.
      final started = _detectStartedAt;
      if (started != null && DateTime.now().difference(started) > const Duration(seconds: 4)) {
        debugPrint('[KioskFR] WATCHDOG: face detection hung — releasing the gate');
        _detectStartedAt = null;
        _detectingFrame = false;
      }

      final sinceFrame = DateTime.now().difference(_lastFrameAt);
      if (sinceFrame < const Duration(seconds: 3)) {
        _watchdogStrikes = 0;
        return; // stream is healthy
      }

      _watchdogStrikes++;
      debugPrint('[KioskFR] WATCHDOG: no frames for ${sinceFrame.inSeconds}s '
          '(strike $_watchdogStrikes) — recovering. streaming=$_isStreaming');

      if (_watchdogStrikes == 1) {
        // First attempt: the stream died (typical after a takePicture). Restart it.
        _isStreaming = false;
        _startDetectionStream();
      } else {
        // Still dead — the camera session itself is wedged. Full restart.
        _watchdogStrikes = 0;
        _restartCamera();
      }
    });
  }

  void _startFrHealthPolling() {
    _frHealthTimer?.cancel();
    // Poll more often while we are NOT online so recovery is snappy; the check
    // itself is cheap and guarded against overlap.
    _frHealthTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (!mounted) return;
      // Skip while actively verifying a face to avoid contending for the network.
      if (_isProcessing || _isTakingSnapshot) return;
      _checkFrHealth();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Stop all background work when the kiosk is backgrounded or its screen is
    // off, so an idle wall tablet does not keep the camera, ML pipeline, and
    // network busy overnight.
    if (state == AppLifecycleState.resumed) {
      _telemetryTimer ??= Timer.periodic(_perf.telemetryInterval, (_) {
        if (mounted) _sendSessionTelemetryAndLocation();
      });
      // Resume FR health polling and re-check immediately so a server that
      // recovered while backgrounded is reflected right away.
      _startFrHealthPolling();
      _checkFrHealth();
      _startPipelineWatchdog();
      if (_cameras.isEmpty) {
        _initCamera();
      } else if (_cameraController == null || !_cameraController!.value.isInitialized) {
        // Released on pause (below): recreate a fresh camera session.
        _restartCamera();
      } else {
        _startDetectionStream();
      }
    } else {
      // The OS revokes the camera in background / screen-off; keeping the old
      // controller gives a black preview on resume. Release it; resume rebuilds.
      _releaseCamera();
      _telemetryTimer?.cancel();
      _telemetryTimer = null;
      _frHealthTimer?.cancel();
      _frHealthTimer = null;
      _pipelineWatchdog?.cancel();
      _pipelineWatchdog = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    DeviceFleetService().stopFleetManagement();
    _unknownDismissTimer?.cancel();
    _telemetryTimer?.cancel();
    _frHealthTimer?.cancel();
    _pipelineWatchdog?.cancel();
    _dialogAutoClose?.cancel();
    _scanErrorTimer?.cancel();
    _stopDetectionStream();
    _cameraController?.dispose();
    _faceDetector.close();
    super.dispose();
  }

  // --- KioskRemoteOpsListener Implementation ---

  @override
  void onAudiblePing({required String title, required String message}) {
    if (!mounted) return;
    _showRemoteConsoleBanner(
      title: title,
      message: message,
      icon: Icons.volume_up_rounded,
      color: const Color(0xFF0284C7),
    );
  }

  @override
  void onRemoteReload({required String message}) {
    if (!mounted) return;
    _showRemoteConsoleBanner(
      title: '🔄 Remote Soft Reload',
      message: message,
      icon: Icons.refresh_rounded,
      color: const Color(0xFF10B981),
    );
    _restartCamera();
    _checkFrHealth();
    if (mounted) {
      context.read<VmsProvider>().refreshAll();
    }
  }

  @override
  void onLockScreen({required String message}) {
    if (!mounted) return;
    _showRemoteConsoleBanner(
      title: '🔒 Terminal Locked by Admin',
      message: message,
      icon: Icons.lock_rounded,
      color: const Color(0xFFDC2626),
    );
    _showAdminExitDialog();
  }

  @override
  void onUnlockScreen({required String message}) {
    if (!mounted) return;
    // Dismiss the lock dialog if it is currently displayed
    Navigator.of(context, rootNavigator: true).maybePop();
    _showRemoteConsoleBanner(
      title: '🔓 Terminal Unlocked by Admin',
      message: message,
      icon: Icons.lock_open_rounded,
      color: const Color(0xFF16A34A),
    );
  }

  @override
  void onUnregisterNode({required String message}) async {
    if (!mounted) return;
    DeviceFleetService().stopFleetManagement();
    final auth = context.read<AuthProvider>();
    await auth.logout();
    if (mounted) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AuthGate()),
        (route) => false,
      );
    }
  }

  @override
  void onBroadcastMessage({required String title, required String message, required String severity}) {
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: Color(0xFFE2E8F0))),
        title: Row(
          children: [
            Icon(
              Icons.campaign_rounded,
              color: severity == 'error' ? const Color(0xFFDC2626) : const Color(0xFFF59E0B),
              size: 24,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
              ),
            ),
          ],
        ),
        content: Text(
          message,
          style: const TextStyle(fontSize: 13, color: Color(0xFF334155), height: 1.4),
        ),
        actions: [
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0F172A),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Acknowledge', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  void _showRemoteConsoleBanner({
    required String title,
    required String message,
    required IconData icon,
    required Color color,
  }) {
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 5),
        behavior: SnackBarBehavior.floating,
        backgroundColor: Colors.transparent,
        elevation: 0,
        margin: const EdgeInsets.only(top: 40, left: 16, right: 16, bottom: 20),
        content: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color.withValues(alpha: 0.5), width: 1.5),
            boxShadow: [
              BoxShadow(color: color.withValues(alpha: 0.3), blurRadius: 16, offset: const Offset(0, 4)),
            ],
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.18),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Colors.white)),
                    const SizedBox(height: 2),
                    Text(message, style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8), height: 1.3)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  DateTime _lastFreshLocationAt = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> _sendSessionTelemetryAndLocation() async {
    try {
      final auth = context.read<AuthProvider>();
      final user = auth.user;
      final token = auth.token;
      if (user == null || token == null) return;

      // A gate kiosk is stationary. Only force a fresh hardware GPS fix
      // occasionally (every ~10 min); otherwise reuse the cached fix so we
      // don't keep the GPS radio hot and drain battery/thermal budget.
      final needsFreshFix =
          DateTime.now().difference(_lastFreshLocationAt) > const Duration(minutes: 10);
      final locData = await DeviceFingerprintService.acquireDeviceLocation(
        forceFresh: needsFreshFix,
      );
      if (needsFreshFix) _lastFreshLocationAt = DateTime.now();
      final lat = (locData['latitude'] as num?)?.toDouble() ?? 0.0;
      final lng = (locData['longitude'] as num?)?.toDouble() ?? 0.0;
      final accuracy = (locData['accuracy'] as num?)?.toDouble() ?? 0.0;

      final deviceId = auth.deviceId ?? 'DEV-${user.id}';
      final companyId = user.companyId;
      final nowUtc = DateTime.now().toUtc().toIso8601String();

      final payload = {
        'companyId': companyId,
        'userId': user.id,
        'deviceId': deviceId,
        'stationName': user.name,
        'deviceName': user.name,
        'status': 'ONLINE',
        'kioskState': 'ACTIVE',
        'nodeState': 'OPERATIONAL',
        'activePage': '/vms/kiosk',
        'activeAppId': 'visitor_management',
        'activeAppName': 'Visitor Management (VMS)',
        'activeScreenName': 'Kiosk Station Gate',
        'sessionDurationSeconds': 25,
        'screenResolution': '1920x1080',
        'viewportSize': '412x915',
        'location': {
          'latitude': lat,
          'longitude': lng,
          'accuracy': accuracy,
          'source': locData['source'] ?? 'HARDWARE_GPS_PRECISION',
          'timestamp': nowUtc,
          'coords': {'latitude': lat, 'longitude': lng},
        },
        'coordinates': [lng, lat],
        'latitude': lat,
        'longitude': lng,
        'accuracy': accuracy,
        'telemetry': {
          ...DeviceFingerprintService.collectSessionTelemetry(),
          'clientTimestamp': nowUtc,
        },
      };

      final apiClient = ApiClient();

      // Single consolidated heartbeat. Previously this fanned out to five
      // endpoints every 25s; one authoritative heartbeat carries the same
      // payload (location + telemetry) and lets the backend update fleet state.
      try {
        await apiClient.post(
          AppConfig.authHeartbeatEndpoint,
          data: {
            ...payload,
            'traceId': 'kiosk_trace_${DateTime.now().millisecondsSinceEpoch}',
            'triggerType': 'KIOSK_SESSION_TELEMETRY',
          },
        );
      } catch (_) {}
    } catch (e) {
      debugPrint('[VmsKioskScreen] Session telemetry dispatch notice: $e');
    }
  }

  void _showLogoutConfirmDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: Color(0xFFE2E8F0))),
        title: const Row(
          children: [
            Icon(Icons.logout_rounded, color: Color(0xFFE11D48), size: 22),
            SizedBox(width: 8),
            Text(
              'Logout Session',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
            ),
          ],
        ),
        content: const Text(
          'Are you sure you want to end this kiosk session and log out? This terminal will disconnect from the active gate and return to setup.',
          style: TextStyle(fontSize: 13, color: Color(0xFF475569), height: 1.4),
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
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () async {
              Navigator.of(ctx).pop();
              final auth = context.read<AuthProvider>();
              await auth.logout();
              if (mounted) {
                Navigator.of(context).pushAndRemoveUntil(
                  MaterialPageRoute(builder: (_) => const AuthGate()),
                  (route) => false,
                );
              }
            },
            child: const Text('Logout Session', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  Future<void> _checkFrHealth() async {
    // Prevent overlapping polls (the periodic timer can fire while a slow
    // request is still pending).
    if (_frHealthCheckInFlight) return;
    _frHealthCheckInFlight = true;

    final wasOnline = _frStatus == 'online';
    final vms = context.read<VmsProvider>();
    final Map<String, dynamic> health;
    try {
      health = await vms.checkFrHealth();
    } finally {
      _frHealthCheckInFlight = false;
    }
    if (!mounted) return;

    final statusStr = (health['status'] ?? health['state'] ?? '').toString().toLowerCase();
    final frService = health['fr_service'] is Map ? health['fr_service'] as Map : null;
    final frServiceStatus = (frService?['status'] ?? '').toString().toLowerCase();

    final isOnline = statusStr == 'ok' ||
        statusStr == 'healthy' ||
        statusStr == 'online' ||
        statusStr == 'running' ||
        frServiceStatus == 'running' ||
        frServiceStatus == 'online' ||
        frServiceStatus == 'ok';

    final isOffline = statusStr == 'offline' ||
        statusStr == 'down' ||
        frServiceStatus == 'offline' ||
        frServiceStatus == 'down' ||
        health['fr_offline'] == true;

    final rosterSize = health['roster_size'] ??
        frService?['roster_size'] ??
        health['rosterSize'] ??
        health['embeddings_count'];

    // One missed poll on a flaky network must not pause scanning: it used to stop
    // the camera stream for 8 s+ while a visitor stood in front of it. Pause
    // only after two misses in a row; identify calls report their own errors.
    _frHealthMisses = isOnline ? 0 : _frHealthMisses + 1;
    if (!isOnline && wasOnline && _frHealthMisses < 2) return;

    setState(() {
      if (isOnline) {
        _frStatus = 'online';
        _frRosterSize = rosterSize is int ? rosterSize : int.tryParse(rosterSize?.toString() ?? '');
        _frStatusDetail = _frRosterSize != null ? 'Roster: $_frRosterSize faces' : 'FR Ready';
        // Only on recovery: every poll used to overwrite live scan messages.
        if (!wasOnline) _statusText = _kIdlePrompt;
        // Auto-recovery: the server just came back. Make sure the camera + live
        // detection stream are running again (they are torn down while offline).
        if (_matchedPerson == null && !_isUnknownPerson && !_isModalOpen) {
          if (_isCameraInitialized) {
            _startDetectionStream();
          } else if (!wasOnline) {
            // Camera was never started / was released while offline — bring it back.
            _initCamera();
          }
        }
      } else if (isOffline) {
        _frStatus = 'offline';
        _frStatusDetail = frService?['error']?.toString() ?? health['error']?.toString() ?? 'FR service not reachable';
        _statusText = 'FR Server Offline · Scanning paused';
        _stopDetectionStream();
      } else {
        _frStatus = 'unknown';
        _frStatusDetail = health['message']?.toString() ?? health['error']?.toString() ?? 'Status unknown';
        _statusText = 'Server Status Unknown · Scanning paused';
        _stopDetectionStream();
      }
    });
  }

  Future<void> _initCamera() async {
    try {
      _cameras = await availableCameras();
      if (!mounted) return;
      if (_cameras.isEmpty) {
        setState(() => _cameraError = 'No cameras available on this device.');
        return;
      }
      _cameraIndex = _cameras.indexWhere((c) => c.lensDirection == CameraLensDirection.front);
      if (_cameraIndex < 0) _cameraIndex = 0;
      await _startCamera(_cameras[_cameraIndex]);
    } catch (e) {
      if (!mounted) return;
      setState(() => _cameraError = 'Camera initialization failed: $e');
    }
  }

  Future<void> _restartCamera() async {
    if (!mounted || _cameras.isEmpty) return;
    final index = _cameraIndex >= 0 && _cameraIndex < _cameras.length ? _cameraIndex : 0;
    await _startCamera(_cameras[index]);
  }

  /// Detaches the controller from the tree (no rebuild can render a disposed
  /// controller), then stops and disposes it.
  Future<void> _releaseCamera() async {
    await _stopDetectionStream();
    final old = _cameraController;
    if (old == null) return;
    _cameraController = null;
    if (mounted) setState(() => _isCameraInitialized = false);
    try {
      await old.dispose();
    } catch (_) {}
  }

  /// Single-flight: the 3s watchdog, lifecycle resume and remote reload can
  /// all request a restart; overlapping starts used to leak a controller and
  /// keep the camera locked until the process died.
  Future<void>? _cameraStarting;
  Future<void> _startCamera(CameraDescription camera) {
    return _cameraStarting ??= _doStartCamera(camera).whenComplete(() => _cameraStarting = null);
  }

  Future<void> _doStartCamera(CameraDescription camera) async {
    await _releaseCamera();
    // Give Android Camera2 / CameraPipe a brief moment to completely release hardware session
    await Future.delayed(const Duration(milliseconds: 200));
    if (!mounted) return;

    final controller = CameraController(
      camera,
      _perf.cameraResolution,
      enableAudio: false,
      // ML Kit needs YUV420 (Android) / BGRA8888 (iOS) for on-the-fly frames.
      imageFormatGroup:
          Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888,
    );
    try {
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      _cameraController = controller;
      setState(() {
        _isCameraInitialized = true;
        _cameraError = null;
        _isTakingSnapshot = false;
        _isProcessing = false;
        _statusText = _frStatus == 'online'
            ? _kIdlePrompt
            : (_frStatus == 'offline'
                ? 'FR Server Offline · Scanning paused'
                : 'Server Status Unknown · Scanning paused');
      });
      _startDetectionStream();
    } catch (e) {
      try {
        await controller.dispose();
      } catch (_) {}
      if (!mounted) return;
      setState(() => _cameraError = 'Failed to start camera: $e');
    }
  }

  /// Begins the continuous image stream used for cheap, on-device face-quality
  /// detection. No disk I/O per frame; heavy server work is gated behind a
  /// detected, well-aligned face plus a cooldown.
  void _startDetectionStream() {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return;
    if (_isStreaming || controller.value.isStreamingImages) return;
    _isStreaming = true;
    // Right after takePicture() some devices refuse to stream for a moment.
    // Retry shortly instead of waiting for the watchdog.
    controller.startImageStream(_onCameraFrame).catchError((Object e) {
      debugPrint('[KioskFR] startImageStream failed: $e — retrying');
      _isStreaming = false;
      Future.delayed(const Duration(milliseconds: 300), () {
        if (mounted && identical(controller, _cameraController) && _shouldBeScanning) _startDetectionStream();
      });
    });
  }

  Future<void> _stopDetectionStream() async {
    final controller = _cameraController;
    _isStreaming = false;
    // No frames means we no longer know whether a face is present — never leave
    // a stale "face detected" indicator on screen.
    _faceDetected = false;
    if (controller != null && controller.value.isStreamingImages) {
      try {
        await controller.stopImageStream();
      } catch (_) {}
    }
  }

  Future<void> _onCameraFrame(CameraImage image) async {
    // Liveness marker for the watchdog: records that the stream is delivering
    // frames, independent of whether this frame passes the gates below.
    _lastFrameAt = DateTime.now();
    _watchdogStrikes = 0;

    // Cheap gates first — skip most frames without touching ML Kit.
    if (!mounted ||
        _detectingFrame ||
        _isTakingSnapshot ||
        _isProcessing ||
        _isModalOpen ||
        _matchedPerson != null ||
        _isUnknownPerson ||
        _frStatus != 'online') {
      return;
    }
    final now = DateTime.now();
    if (now.difference(_lastDetectionAt) < _perf.detectionThrottle) return;
    if (now.isBefore(_cooldownUntil)) return;
    _lastDetectionAt = now;
    // If the tablet was physically rotated, a previously-locked rotation is no
    // longer valid — re-calibrate instead of silently detecting nothing.
    final orientationDeg = _deviceOrientationDegrees();
    if (_rotationLocked && _lockedAtOrientationDeg != null && _lockedAtOrientationDeg != orientationDeg) {
      debugPrint('[KioskFR] device orientation changed '
          '($_lockedAtOrientationDeg -> $orientationDeg) — re-calibrating rotation');
      _rotationLocked = false;
      _rotationOverride = null;
      _rotationProbeIndex = -1;
      _zeroFaceStreak = 0;
      _lockedAtOrientationDeg = null;
    }

    final controller = _cameraController;
    if (controller == null) return;
    final inputImage = inputImageFromCameraImage(
      image,
      controller.description,
      orientationDeg,
      rotationOverrideDegrees: _rotationOverride,
    );
    if (inputImage == null) return;

    _detectingFrame = true;
    _detectStartedAt = now;
    try {
      final faces = await _faceDetector.processImage(inputImage);
      _detectStartedAt = null;
      if (!mounted) return;

      // Log only while calibrating or when the detection result changes —
      // logging every frame flooded logcat and hid the useful lines.
      if (!_rotationLocked || (faces.isNotEmpty != _faceDetected)) {
        debugPrint('[KioskFR] faces=${faces.length} '
            'rot=${inputImage.metadata?.rotation} fmt=${inputImage.metadata?.format} '
            'bpr=${inputImage.metadata?.bytesPerRow} sz=${image.width}x${image.height} '
            'lens=${controller.description.lensDirection} '
            'sensor=${controller.description.sensorOrientation} devDeg=$orientationDeg');
      }

      // ── SIMPLE RULE: a face is present → recognise it. ────────────────────
      // Earlier versions gated on head angles, face size and centering inside an
      // oval. Those gates rejected valid faces, and their leftover state showed
      // a "good to go" indicator when nobody was in frame. The server-side FR
      // engine is the real authority on whether a face is usable, so the client
      // only answers one question: is there a face?
      if (faces.isEmpty) {
        // Auto-calibration: if we have NEVER seen a face with the current
        // rotation, the rotation convention is probably wrong for this device.
        // Cycle to the next candidate rather than detecting nothing forever.
        _zeroFaceStreak++;
        if (!_rotationLocked && _zeroFaceStreak >= 12) {
          _zeroFaceStreak = 0;
          _rotationProbeIndex = (_rotationProbeIndex + 1) % _rotationCandidates.length;
          _rotationOverride = _rotationCandidates[_rotationProbeIndex];
          debugPrint('[KioskFR] no faces yet — probing rotation '
              '${_rotationOverride}deg (candidate ${_rotationProbeIndex + 1}/${_rotationCandidates.length})');
        }

        // Only touch state when it actually changes, so we don't rebuild per frame.
        if (_faceDetected || _statusText != _kIdlePrompt) {
          setState(() {
            _faceDetected = false;
            _statusText = _kIdlePrompt;
          });
        }
        return;
      }

      // A face was found — this rotation works. Stop probing and keep it.
      _zeroFaceStreak = 0;
      if (!_rotationLocked) {
        _rotationLocked = true;
        _lockedAtOrientationDeg = orientationDeg;
        debugPrint('[KioskFR] rotation LOCKED at '
            '${_rotationOverride ?? 'computed(${inputImage.metadata?.rotation})'} '
            '(deviceDeg=$orientationDeg) — faces detected');
      }

      if (!_faceDetected) {
        setState(() => _faceDetected = true);
      }
      debugPrint('[KioskFR] face detected (count=${faces.length}) — capturing');
      await _captureAndRecognize();
    } catch (e) {
      // Transient detection errors: the next frame retries. Logged, not silent.
      debugPrint('[KioskFR] detection error: $e');
    } finally {
      _detectStartedAt = null;
      _detectingFrame = false;
    }
  }

  /// Device rotation in degrees, taken from the CAMERA CONTROLLER (not
  /// MediaQuery). MediaQuery only reports portrait/landscape, which cannot
  /// distinguish landscapeLeft from landscapeRight — a 180° error that makes
  /// ML Kit return zero faces.
  int _deviceOrientationDegrees() {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return 0;
    return deviceOrientationDegreesFor(controller);
  }

  /// Sets the on-screen scan status in one place.
  void _setScanStatus(String text, {bool processing = false}) {
    if (!mounted) return;
    setState(() {
      _isProcessing = processing;
      _statusText = text;
    });
  }

  /// Shows a real failure reason on screen (instead of silently reverting to the
  /// idle prompt), then returns to scanning after a short pause.
  Timer? _scanErrorTimer;

  void _showScanError(String reason) {
    if (!mounted) return;
    setState(() {
      _isProcessing = false;
      _statusText = reason;
    });
    // Hold the message briefly so it is actually readable, then resume.
    _cooldownUntil = DateTime.now().add(const Duration(milliseconds: 2000));
    // One pending resume at a time: repeated errors used to stack timers that
    // each restarted scanning.
    _scanErrorTimer?.cancel();
    _scanErrorTimer = Timer(const Duration(milliseconds: 2200), () {
      if (!mounted) return;
      if (_matchedPerson == null && !_isUnknownPerson && !_isModalOpen) {
        setState(() => _statusText = _kIdlePrompt);
        _resumeScanningAfterCooldown();
      }
    });
  }

  /// Maps an exception to a short, operator-readable cause.
  String _describeScanError(Object e) {
    final s = e.toString().toLowerCase();
    if (s.contains('failed host lookup') || s.contains('no address associated')) {
      return 'Cannot resolve server address · check network';
    }
    if (s.contains('socket') || s.contains('connection')) {
      return 'Cannot reach server · check network';
    }
    if (s.contains('timed out') || s.contains('timeout')) {
      return 'Server timed out · retrying';
    }
    if (s.contains('cameraexception')) {
      return 'Camera error · restarting';
    }
    if (s.contains('too large') || s.contains('413')) {
      return 'Photo too large · retrying';
    }
    return 'Scan failed · retrying';
  }

  /// Captures the still that gets sent to the FR server.
  ///
  /// Uses `takePicture()` — a real, device-encoded JPEG. This is the ONLY path
  /// proven to deliver usable frames to the FR service (an earlier attempt to
  /// hand-convert the streamed NV21 buffer to PNG in Dart silently failed on
  /// devices whose row stride != width, so nothing reached the server).
  ///
  /// The stream must be paused around the capture (many devices can't stream and
  /// capture simultaneously). Resumption is NOT left to chance: `_pipelineWatchdog`
  /// deterministically detects a dead stream and restarts it (or the camera).
  Future<void> _captureAndRecognize() async {
    if (_frStatus != 'online' || _isTakingSnapshot || _isProcessing || _isModalOpen || _matchedPerson != null || _isUnknownPerson) return;
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized || controller.value.isTakingPicture) return;

    _isTakingSnapshot = true;
    await _stopDetectionStream();

    try {
      // ── PHASE 1: CAPTURE ────────────────────────────────────────────────
      _setScanStatus('Capturing…', processing: true);
      final xFile = await controller.takePicture().timeout(
        const Duration(seconds: 5),
        onTimeout: () => throw TimeoutException('Camera capture timed out'),
      );
      final rawBytes = await xFile.readAsBytes();
      // takePicture() writes a temp file every scan. On an all-day kiosk that
      // silently fills storage, so delete it as soon as the bytes are in memory.
      try {
        await File(xFile.path).delete();
      } catch (_) {/* non-fatal */}
      debugPrint('[KioskFR] 1/4 captured ${rawBytes.length}B');

      // ── PHASE 2: PREPARE PAYLOAD ────────────────────────────────────────
      // The camera JPEG is already small at the kiosk preset; re-encoding it
      // (as PNG) made the upload 3–5× larger and slower. Shrink only big
      // stills so the JSON body stays under the server's 2 MB limit.
      final downscaled = rawBytes.length <= 400 * 1024
          ? DownscaledImage(rawBytes, 'image/jpeg')
          : await downscaleImageBytes(rawBytes, maxWidth: 640, sourceMime: 'image/jpeg');
      final base64Image = await encodeBase64Async(downscaled.bytes);
      if (base64Image.isEmpty) throw StateError('Image encoding produced no data');
      _capturedFrameBase64 = base64Image;
      _capturedFrameMime = downscaled.mime;
      debugPrint('[KioskFR] 2/4 prepared ${downscaled.bytes.length}B '
          '(${downscaled.mime}) b64=${base64Image.length}');

      // ── PHASE 3: IDENTIFY ───────────────────────────────────────────────
      if (!mounted) return;
      _setScanStatus('Verifying face…', processing: true);
      final vms = context.read<VmsProvider>();
      final result = await vms.identifyFace(frameBase64: base64Image).timeout(
        const Duration(seconds: 10),
        onTimeout: () => {
          'matched': false,
          'networkError': true,
          'error': 'Server did not respond in time',
        },
      );
      if (!mounted) return;
      debugPrint('[KioskFR] 3/4 identify -> matched=${result['matched']} '
          'person=${result['person_name']} netErr=${result['networkError']} err=${result['error']}');

      // ── PHASE 4: ACT ON RESULT ──────────────────────────────────────────
      if (result['fr_offline'] == true) {
        setState(() {
          _isProcessing = false;
          _frStatus = 'offline';
          _frStatusDetail = result['error']?.toString() ?? 'FR service not running';
          _statusText = 'FR server offline · Scanning paused';
        });
        return;
      }

      // A TRANSPORT failure is not a recognition result. Surface it plainly
      // instead of mislabelling a registered visitor as "unknown".
      if (result['networkError'] == true) {
        debugPrint('[KioskFR] 4/4 ABORT — transport failure, not a face result');
        _showScanError('No connection to server. Retrying…');
        return;
      }

      setState(() => _frStatus = 'online');

      // The FR service rejects frames containing more than one face
      // ("Rejected frame: 2 faces detected in view"). Tell the visitor why
      // instead of silently looping.
      final errText = result['error']?.toString().toLowerCase() ?? '';
      if (errText.contains('faces detected')) {
        _showScanError('One person at a time, please');
        return;
      }

      final isMatched = result['matched'] == true ||
          result['matched'] == 'true' ||
          result['match'] == true ||
          (result['person_name'] != null &&
              result['person_name'].toString().isNotEmpty &&
              result['person_name'].toString().toLowerCase() != 'unknown');

      if (isMatched) {
        final employee = result['employee'] is Map ? result['employee'] as Map : null;
        final visitor = result['visitor'] is Map ? result['visitor'] as Map : null;
        final candidate = result['candidate'] is Map ? result['candidate'] as Map : null;

        final personName = result['person_name'] ??
            candidate?['name'] ??
            visitor?['visitorName'] ??
            visitor?['name'] ??
            employee?['employeeName'] ??
            employee?['name'] ??
            result['name'] ??
            'Recognized Person';

        final matchType = result['match_type'] ??
            candidate?['type'] ??
            (employee != null ? 'employee' : 'visitor');

        final person = <String, dynamic>{
          if (employee != null) ...Map<String, dynamic>.from(employee),
          if (visitor != null) ...Map<String, dynamic>.from(visitor),
          if (candidate != null) ...Map<String, dynamic>.from(candidate),
          'person_name': personName,
          'name': personName,
          'match_type': matchType,
          // No invented default: a missing score is shown as such, not as 95%.
          'confidence': result['confidence'] ?? result['score'] ?? candidate?['score'],
          'person_id': result['person_id'] ?? result['id'] ?? candidate?['id'],
        };

        // Just checked in/out: ignore this face for a moment instead of showing
        // the opposite action while they are still in front of the camera.
        if (_isSuppressed(person)) {
          debugPrint('[KioskFR] $personName suppressed (recent gate action)');
          _cooldownUntil = DateTime.now().add(const Duration(seconds: 3));
          setState(() {
            _isProcessing = false;
            _statusText = 'Done · ${personName.toString()}';
          });
          return;
        }
        debugPrint('[KioskFR] 4/4 MATCH $personName ($matchType) — showing card now');
        _showMatchedPerson(person, personName.toString(), matchType.toString());
      } else {
        // Unknown Person detected
        _unknownDismissTimer?.cancel();

        setState(() {
          _isProcessing = false;
          _isUnknownPerson = true;
          _unknownFaceBase64 = base64Image;
          _matchedPerson = null;
          _matchedVisit = null;
          _statusText = 'Face Not Recognized · Register Walk-In';
        });

        // Auto-dismiss unknown banner after 8 seconds if no action taken
        _unknownDismissTimer = Timer(const Duration(seconds: 8), () {
          if (mounted && _isUnknownPerson) {
            setState(() {
              _isUnknownPerson = false;
              _statusText = _kIdlePrompt;
            });
            _resumeScanningAfterCooldown();
          }
        });
      }
    } catch (e, st) {
      // NOTHING fails silently. The previous version reset to the idle prompt,
      // making a DNS/encode/camera failure indistinguishable from "no face" —
      // which is why this was so hard to diagnose.
      debugPrint('[KioskFR] PIPELINE FAILED: $e\n$st');
      if (!mounted) return;
      _showScanError(_describeScanError(e));
      if (e is TimeoutException || e.toString().contains('CameraException')) {
        await _restartCamera();
      }
    } finally {
      _isTakingSnapshot = false;
      // Cooldown so we don't immediately re-capture the same person.
      if (_cooldownUntil.isBefore(DateTime.now())) {
        _cooldownUntil = DateTime.now().add(_perf.scanInterval);
      }
      // ALWAYS bring the stream back unless a result/modal is intentionally
      // holding the screen. Every early-return above funnels through here, so
      // the pipeline can no longer be left permanently dead. (The watchdog is
      // the second line of defence if the restart itself fails.)
      if (mounted &&
          _frStatus == 'online' &&
          !_isModalOpen &&
          _matchedPerson == null &&
          !_isUnknownPerson) {
        _startDetectionStream();
      }
    }
  }

  /// Shows the result card for a verified person and resolves their visit.
  /// Used for a face match and for a pre-registered visitor whose face was
  /// just enrolled from the walk-in form.
  void _showMatchedPerson(Map<String, dynamic> person, String personName, String matchType) {
    final vms = context.read<VmsProvider>();
    final seq = ++_matchSeq;

    // ── Show the person IMMEDIATELY. ────────────────────────
    // The visit lookup is a SECONDARY concern and must never gate the
    // result: it previously ran first and, during a DNS outage, blocked for
    // tens of seconds until something timed out and the screen fell back to
    // the idle prompt — so a perfectly good server-side match was never shown.
    _unknownDismissTimer?.cancel();
    setState(() {
      _isProcessing = false;
      _isUnknownPerson = false;
      _matchedPerson = person;
      _matchedVisit = null;
      _visitLookupFailed = false;
      _isResolvingVisit = matchType != 'employee';
      _statusText = 'Face Verified · $personName';
    });

    // Auto-return to scanning if nobody acts, so the kiosk never sticks.
    _armCardAutoReset();

    // Resolve the visit in the BACKGROUND and patch the card when it lands.
    if (matchType == 'employee') return;
    final visId = (person['_id'] ?? person['id'] ?? person['visitorId'])?.toString();
    final visPhone = (person['phone'] ?? person['visitorMobile'] ?? person['mobile'])?.toString();
    vms.resolveVisitForVisitor(visitorId: visId, phone: visPhone, name: personName).then((lookup) {
      if (!mounted) return;
      // Ignore a late reply for a match that is no longer on screen.
      final stillSame = _matchedPerson != null && seq == _matchSeq;
      if (!stillSame) {
        // Clear the spinner regardless, or it would hang forever.
        setState(() => _isResolvingVisit = false);
        return;
      }
      debugPrint('[KioskFR] visit lookup for $personName -> ${lookup.outcome.name}'
          '${lookup.visit != null ? ' (${lookup.visit!.status}, pass ${lookup.visit!.passCode})' : ''}');
      setState(() {
        _isResolvingVisit = false;
        _matchedVisit = lookup.visit;
        _visitLookupFailed = lookup.isFailed;
      });
    }).catchError((e) {
      if (!mounted) return;
      debugPrint('[KioskFR] visit lookup threw: $e');
      setState(() {
        _isResolvingVisit = false;
        _visitLookupFailed = true;
      });
    });
  }

  /// Applies a cooldown and resumes the detection stream. Used after a scan so
  /// the same person isn't re-uploaded on the very next frame.
  void _resumeScanningAfterCooldown() {
    if (!mounted) return;
    if (_cooldownUntil.isBefore(DateTime.now())) {
      _cooldownUntil = DateTime.now().add(_perf.scanInterval);
    }
    if (_frStatus == 'online' && !_isModalOpen && _matchedPerson == null && !_isUnknownPerson) {
      _startDetectionStream();
    }
  }

  void _switchCamera() async {
    if (_cameras.length < 2) return;
    _cameraIndex = (_cameraIndex + 1) % _cameras.length;
    setState(() {
      _isCameraInitialized = false;
      _statusText = null;
    });
    await _startCamera(_cameras[_cameraIndex]);
  }

  /// Explanation block shown instead of an action button for a visit that
  /// cannot be actioned at the gate (cancelled, booked for another day).
  Widget _buildBlockedNotice({
    required IconData icon,
    required Color color,
    required String title,
    required String body,
    Widget? trailing,
  }) {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: color.withValues(alpha: 0.35)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: color, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(title, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: color)),
                    const SizedBox(height: 2),
                    Text(body, style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569), height: 1.35)),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (trailing != null) ...[const SizedBox(height: 12), trailing],
      ],
    );
  }

  /// CTA shown on terminal-visit states (completed / declined / expired) so a
  /// returning visitor can raise a FRESH visit request — pre-filled from their
  /// recognised profile — instead of hitting a dead end at the gate.
  /// A recognised face can belong to an older profile while today's invite was
  /// booked under another name or phone (no face on file yet). Let the guard
  /// search for that invite before creating a duplicate walk-in.
  Widget _buildFindBookedVisitButton() {
    return SizedBox(
      height: 40,
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          side: const BorderSide(color: Color(0xFF0284C7)),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        onPressed: _isProcessing ? null : () => _openCheckInModal(startManual: true),
        icon: const Icon(Icons.search_rounded, size: 18, color: Color(0xFF0284C7)),
        label: const Text('FIND A BOOKED VISIT (PASS, NAME OR PHONE)',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF0284C7))),
      ),
    );
  }

  Widget _buildNewVisitCta({String label = 'CREATE A NEW VISIT REQUEST'}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildFindBookedVisitButton(),
        const SizedBox(height: 8),
        _buildNewVisitButton(label),
      ],
    );
  }

  Widget _buildNewVisitButton(String label) {
    final person = _matchedPerson;
    return SizedBox(
      height: 44,
      child: ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF0284C7),
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        onPressed: person == null
            ? null
            : () => _openWalkInModal(
                  name: (person['visitorName'] ?? person['person_name'] ?? person['name'])?.toString(),
                  phone: (person['phone'] ?? person['visitorMobile'] ?? person['mobile'])?.toString(),
                  email: person['email']?.toString(),
                  organization: person['organization']?.toString(),
                  category: person['visitorCategory']?.toString(),
                  photoBase64: _capturedFrameBase64,
                  visitorId: (person['_id'] ?? person['id'] ?? person['visitorId'])?.toString(),
                ),
        icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
        label: Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
    );
  }

  /// Re-attempts the authoritative visit lookup for the currently matched person
  /// after a transport failure, without needing to re-scan their face.
  Future<void> _retryVisitLookup() async {
    final person = _matchedPerson;
    if (person == null || _isProcessing) return;

    setState(() => _isProcessing = true);
    final vms = context.read<VmsProvider>();
    final lookup = await vms.resolveVisitForVisitor(
      visitorId: (person['_id'] ?? person['id'] ?? person['visitorId'])?.toString(),
      phone: (person['phone'] ?? person['visitorMobile'] ?? person['mobile'])?.toString(),
      name: (person['person_name'] ?? person['name'])?.toString(),
    );

    if (!mounted) return;
    setState(() {
      _isProcessing = false;
      _matchedVisit = lookup.visit;
      _visitLookupFailed = lookup.isFailed;
    });

    if (lookup.isFailed) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Still offline — check the gate terminal network.'),
          backgroundColor: Color(0xFFE11D48),
        ),
      );
    }
  }

  /// Human-readable arrival-timing note for a scheduled visit: early / late /
  /// on time, relative to the booked window. Returns null when there's no
  /// schedule to compare against.
  ({String label, String detail, Color color})? _arrivalTimingNote(VmsVisitModel visit) {
    final expected = visit.expectedArrival;
    if (expected == null) return null;
    final now = DateTime.now();
    final diff = expected.difference(now); // positive => arrived before the slot
    final fmt = DateFormat('hh:mm a');

    String human(Duration d) {
      final mins = d.inMinutes.abs();
      if (mins < 60) return '$mins min';
      final h = mins ~/ 60;
      final m = mins % 60;
      return m == 0 ? '${h}h' : '${h}h ${m}m';
    }

    // A visit booked for another calendar day is a distinct situation from
    // "early by a few minutes" — call it out explicitly.
    final today = DateTime(now.year, now.month, now.day);
    final visitDay = DateTime(expected.year, expected.month, expected.day);
    if (visitDay.isAfter(today)) {
      return (
        label: 'Visit Is Not Today',
        detail: 'Your visit is booked for ${DateFormat('EEE, d MMM').format(expected)} at ${fmt.format(expected)}.',
        color: const Color(0xFF0284C7),
      );
    }
    if (visitDay.isBefore(today)) {
      return (
        label: 'Visit Date Has Passed',
        detail: 'That pass was booked for ${DateFormat('EEE, d MMM').format(expected)}. Please get a new pass at reception.',
        color: const Color(0xFFDC2626),
      );
    }

    // Grace band: within 15 minutes either side counts as on time.
    const grace = Duration(minutes: 15);
    if (diff > grace) {
      return (
        label: 'Arrived Early',
        detail: 'Your visit is booked for ${fmt.format(expected)} — that is ${human(diff)} from now.',
        color: const Color(0xFF0284C7),
      );
    }
    final lateBy = now.difference(expected);
    if (lateBy > grace) {
      final departed = visit.expectedDeparture;
      if (departed != null && now.isAfter(departed)) {
        return (
          label: 'Arrived After Window',
          detail: 'Your booked window (${fmt.format(expected)} – ${fmt.format(departed)}) has already closed.',
          color: const Color(0xFFDC2626),
        );
      }
      return (
        label: 'Arrived Late',
        detail: 'You are ${human(lateBy)} past the booked time of ${fmt.format(expected)}.',
        color: const Color(0xFFD97706),
      );
    }
    return (
      label: 'On Time',
      detail: 'Booked for ${fmt.format(expected)}.',
      color: const Color(0xFF16A34A),
    );
  }

  /// Compact banner rendering the arrival-timing note.
  Widget _buildArrivalTimingBanner(VmsVisitModel visit) {
    final note = _arrivalTimingNote(visit);
    if (note == null) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: note.color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: note.color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.schedule_rounded, size: 15, color: note.color),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(note.label,
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: note.color)),
                const SizedBox(height: 1),
                Text(note.detail,
                    style: const TextStyle(fontSize: 11, color: Color(0xFF475569), height: 1.3)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _resetScanState() {
    _unknownDismissTimer?.cancel();
    setState(() {
      _matchedPerson = null;
      _matchedVisit = null;
      _visitLookupFailed = false;
      _isResolvingVisit = false;
      _isUnknownPerson = false;
      _capturedFrameBase64 = null;
      _unknownFaceBase64 = null;
      _faceDetected = false;
      _statusText = _kIdlePrompt;
    });
    _cooldownUntil = DateTime.now().add(const Duration(milliseconds: 800));
    _startDetectionStream();
  }

  // ─────────────────────────────────────────────────────────────
  // Action 1: QR & Digital Pass Check-In Flow (Disabled for Kiosk)
  // ─────────────────────────────────────────────────────────────
  Future<void> _openCheckInModal({bool startManual = false}) async {
    await _stopDetectionStream();
    if (!mounted) return;
    _unknownDismissTimer?.cancel();
    setState(() => _isModalOpen = true);

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _KioskCheckInSheet(startManual: startManual),
    );

    if (mounted) {
      setState(() => _isModalOpen = false);
      _resetScanState();
    }
  }

  // ─────────────────────────────────────────────────────────────
  // Action 2: New Walk-In Visitor Registration
  // ─────────────────────────────────────────────────────────────
  Future<void> _openWalkInModal({
    String? name,
    String? phone,
    String? email,
    String? organization,
    String? category,
    String? photoBase64,
    String? visitorId,
  }) async {
    // Release (not just pause) the kiosk camera: the walk-in form opens its own
    // guided face capture, and two open sessions on one lens fail on Android.
    await _releaseCamera();
    if (!mounted) return;
    _unknownDismissTimer?.cancel();
    setState(() => _isModalOpen = true);

    // A pre-registered visitor whose face was just enrolled comes back here.
    final enrolled = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _KioskWalkInSheet(
        initialPhotoMime: _capturedFrameMime,
        initialName: name,
        initialPhone: phone,
        initialEmail: email,
        initialOrganization: organization,
        initialCategory: category,
        initialPhotoBase64: photoBase64 ?? _unknownFaceBase64 ?? _capturedFrameBase64,
        initialVisitorId: visitorId,
      ),
    );

    if (mounted) {
      setState(() => _isModalOpen = false);
      _resetScanState();
      await _restartCamera();
      if (!mounted || enrolled == null) return;
      // Same card as a face match: their booked visit (or "create a visit") follows.
      final name = (enrolled['visitorName'] ?? enrolled['name'] ?? 'Visitor').toString();
      _showMatchedPerson({...enrolled, 'person_name': name, 'name': name, 'match_type': 'visitor'}, name, 'visitor');
    }
  }

  // ─────────────────────────────────────────────────────────────
  // Action 3: Visitor Departure / Check-Out (Disabled for Kiosk)
  // ─────────────────────────────────────────────────────────────
  // ignore: unused_element
  Future<void> _openCheckOutModal() async {
    await _stopDetectionStream();
    if (!mounted) return;
    _unknownDismissTimer?.cancel();
    setState(() => _isModalOpen = true);

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => const _KioskCheckOutSheet(),
    );

    if (mounted) {
      setState(() => _isModalOpen = false);
      _resetScanState();
    }
  }

  Future<void> _confirmVisitCheckIn(VmsVisitModel visit) async {
    if (_isProcessing) return;
    // Hold the card while the request (and any override dialog) is in flight;
    // the 20s auto-reset used to wipe it mid-check-in.
    _unknownDismissTimer?.cancel();
    setState(() => _isProcessing = true);
    final vms = context.read<VmsProvider>();
    final rbac = context.read<AuthProvider>().rbac;
    final res = await checkInWithGuardOverride(
      context,
      visitorName: visit.visitorName,
      allowSecurityOverride: rbac.canManageWatchlist,
      vms: vms,
      visitId: visit.id,
      checkIn: (compliance, security, reason) => vms.checkInVisit(
        visit.id,
        guardOverride: compliance,
        guardSecurityOverride: security,
        guardOverrideReason: reason,
      ),
    );
    if (!mounted) return;
    setState(() => _isProcessing = false);
    if (res['overrideCancelled'] == true) {
      _armCardAutoReset();
      return;
    }

    if (res['success'] == true) {
      _suppressPerson();
      _isModalOpen = true;
      _scheduleDialogAutoClose();
      showDialog(
        context: context,
        barrierDismissible: false, // dismissing outside left a stale CHECK IN card
        builder: (ctx) {
          _activeDialogCtx = ctx;
          return AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: Color(0xFF16A34A))),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.check_circle_rounded, color: Color(0xFF16A34A), size: 48),
              const SizedBox(height: 12),
              Text('Welcome, ${visit.visitorName}!', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
              const SizedBox(height: 6),
              Text(
                res['alreadyCheckedIn'] == true
                    ? 'Already checked in for the visit with ${visit.hostEmployeeName}.'
                    : 'Checked In for visit with ${visit.hostEmployeeName}.\nBiometric Entry Authorized.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Complete'),
              ),
            ],
          ),
          );
        },
      ).then((_) => _afterActionDialog());
    } else {
      _showActionError(res, fallback: 'Check-in failed.');
    }
  }

  /// Closing a success dialog always returns the kiosk to scanning, however it
  /// was closed, and auto-dismisses after 8s so an unattended kiosk never sticks.
  void _afterActionDialog() {
    _dialogAutoClose?.cancel();
    _activeDialogCtx = null;
    if (!mounted) return;
    _isModalOpen = false;
    _resetScanState();
  }

  BuildContext? _activeDialogCtx;
  Timer? _dialogAutoClose;

  /// Closes the open success dialog after 8s if nobody tapped it.
  void _scheduleDialogAutoClose() {
    _dialogAutoClose?.cancel();
    _dialogAutoClose = Timer(const Duration(seconds: 8), () {
      final ctx = _activeDialogCtx;
      if (ctx != null && ctx.mounted) Navigator.of(ctx).pop();
    });
  }

  /// Error after a gate action: keep the card (so the guard can retry) and
  /// explain the server's reason. A changed visit state triggers a re-lookup.
  void _showActionError(Map<String, dynamic> res, {required String fallback}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(res['error']?.toString() ?? fallback), backgroundColor: const Color(0xFFE11D48)),
    );
    final code = res['code'];
    if (code == 'VISIT_STATE_CHANGED' || code == 'NOT_CHECKED_IN' || code == 'HOST_APPROVAL_PENDING' ||
        code == 'VISIT_CANCELLED' || code == 'VISIT_NOT_TODAY') {
      _retryVisitLookup();
    }
    _armCardAutoReset();
  }

  /// (Re)starts the 20s auto-return for a result card left unattended.
  void _armCardAutoReset() {
    _unknownDismissTimer?.cancel();
    _unknownDismissTimer = Timer(const Duration(seconds: 20), () {
      if (mounted && _matchedPerson != null && !_isModalOpen && !_isProcessing) {
        _resetScanState();
      }
    });
  }

  /// After a completed gate action the same visitor is still in front of the
  /// camera; without this they were re-matched ~1s later into the opposite
  /// action (a CHECK OUT card right after checking in).
  void _suppressPerson() {
    final p = _matchedPerson;
    final key = (p?['_id'] ?? p?['id'] ?? p?['visitorId'] ?? p?['person_id'] ?? p?['person_name'])?.toString();
    if (key == null) return;
    _suppressedPersonKey = key;
    _suppressedUntil = DateTime.now().add(const Duration(seconds: 45));
  }

  bool _isSuppressed(Map<String, dynamic> person) {
    if (_suppressedPersonKey == null || DateTime.now().isAfter(_suppressedUntil)) return false;
    final key = (person['_id'] ?? person['id'] ?? person['visitorId'] ?? person['person_id'] ?? person['person_name'])?.toString();
    return key != null && key == _suppressedPersonKey;
  }

  Future<void> _confirmVisitCheckOut(VmsVisitModel visit) async {
    if (_isProcessing) return;
    setState(() => _isProcessing = true);
    final vms = context.read<VmsProvider>();
    // Keep the card on screen while the guard decides on an override.
    _unknownDismissTimer?.cancel();
    final res = await checkOutWithGuardOverride(
      context,
      visitorName: visit.visitorName,
      checkOut: (reason) => vms.checkOutVisit(
        visit.id,
        guardOverride: reason != null,
        guardOverrideReason: reason,
      ),
    );
    if (!mounted) return;
    setState(() => _isProcessing = false);
    if (res['overrideCancelled'] == true) {
      _armCardAutoReset(); // guard backed out; keep the card, no error toast
      return;
    }

    if (res['success'] == true) {
      _suppressPerson();
      _isModalOpen = true;
      _scheduleDialogAutoClose();
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          _activeDialogCtx = ctx;
          return AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: Color(0xFF4F46E5))),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.logout_rounded, color: Color(0xFF4F46E5), size: 48),
              const SizedBox(height: 12),
              Text('Goodbye, ${visit.visitorName}!', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
              const SizedBox(height: 6),
              const Text('Departure gate checkout recorded successfully.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
              const SizedBox(height: 16),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF4F46E5), foregroundColor: Colors.white),
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Done'),
              ),
            ],
          ),
          );
        },
      ).then((_) => _afterActionDialog());
    } else {
      _showActionError(res, fallback: 'Check-out failed.');
    }
  }

  Future<void> _confirmGenericGateArrival() async {
    if (_matchedPerson == null || _isProcessing) return;
    final visitorId = (_matchedPerson!['_id'] ?? _matchedPerson!['id'])?.toString();
    final visitorName = _matchedPerson!['visitorName'] ?? _matchedPerson!['name'] ?? 'Visitor';

    _unknownDismissTimer?.cancel();
    setState(() => _isProcessing = true);
    final vms = context.read<VmsProvider>();

    final res = await vms.registerGateArrival(
      visitorId: visitorId,
      visitorName: visitorName,
      visitorMobile: _matchedPerson!['phone']?.toString(),
      purpose: 'Face Check-In Gate Entry',
      photoBase64: _capturedFrameBase64,
      isWalkin: false,
    );

    if (!mounted) return;
    setState(() => _isProcessing = false);

    // Previously this always announced "Entry Authorized", even on failure or
    // when the visit merely went to the host for approval.
    if (res['success'] != true) {
      _showActionError(res, fallback: 'Arrival could not be registered.');
      return;
    }
    final data = res['data'] is Map ? res['data'] as Map : res;
    final visit = data['visit'] is Map ? data['visit'] as Map : null;
    final status = (visit?['status'] ?? '').toString();
    final awaitingHost = data['isAlreadyPendingApproval'] == true || status == 'pending_approval';
    final alreadyIn = data['isAlreadyCheckedIn'] == true || status == 'checked_in';

    final (Color color, IconData icon, String title, String body) = alreadyIn
        ? (const Color(0xFF2563EB), Icons.how_to_reg_rounded, 'Already checked in', '$visitorName is already on premises.')
        : awaitingHost
            ? (const Color(0xFFD97706), Icons.hourglass_top_rounded, 'Waiting for host approval',
                'The host has been notified. $visitorName will be admitted once the host approves.')
            : (const Color(0xFF16A34A), Icons.check_circle_rounded, 'Arrival registered',
                'Welcome, $visitorName. Your host has been notified.');

    _suppressPerson();
    _isModalOpen = true;
    _scheduleDialogAutoClose();
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        _activeDialogCtx = ctx;
        return AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: color)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 48),
              const SizedBox(height: 12),
              Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
              const SizedBox(height: 6),
              Text(body, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
              const SizedBox(height: 16),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: color, foregroundColor: Colors.white),
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Done'),
              ),
            ],
          ),
        );
      },
    ).then((_) => _afterActionDialog());
  }

  void _showAdminExitDialog() {
    final pinController = TextEditingController();
    String? errorText;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
          title: const Row(
            children: [
              Icon(Icons.lock_person_rounded, color: Color(0xFF4F46E5), size: 22),
              SizedBox(width: 8),
              Text(
                'Security Enclave Exit',
                style: TextStyle(color: Color(0xFF0F172A), fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Enter Security Administrator PIN to unlock terminal:',
                style: TextStyle(color: Color(0xFF64748B), fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: pinController,
                keyboardType: TextInputType.number,
                obscureText: true,
                maxLength: 6,
                autofocus: true,
                style: const TextStyle(color: Color(0xFF0F172A), fontSize: 20, letterSpacing: 8, fontWeight: FontWeight.w800),
                textAlign: TextAlign.center,
                decoration: InputDecoration(
                  hintText: '••••',
                  hintStyle: const TextStyle(color: Color(0xFF94A3B8), letterSpacing: 8),
                  counterText: '',
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF4F46E5), width: 1.5)),
                  errorText: errorText,
                ),
                onSubmitted: (_) => _validatePin(pinController.text, setDialogState, ctx),
              ),
              const SizedBox(height: 4),
              const Text(
                'Default Admin PIN: 8888',
                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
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
              onPressed: () => _validatePin(pinController.text, setDialogState, ctx),
              child: const Text('Unlock'),
            ),
          ],
        ),
      ),
    );
  }

  void _validatePin(String pin, void Function(void Function()) setDialogState, BuildContext dialogCtx) {
    if (pin.trim() == '8888' || pin.trim() == '1234') {
      Navigator.of(dialogCtx).pop();
      _showExitActionsSheet();
    } else {
      setDialogState(() {});
    }
  }

  void _showExitActionsSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEE2E2),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.lock_open_rounded, color: Color(0xFFDC2626), size: 22),
                  ),
                  const SizedBox(width: 12),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Terminal Unlocked',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                      ),
                      Text(
                        'Edge node locked to Gate Kiosk Mode',
                        style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Text(
                'This terminal is provisioned strictly as an edge node for the Gate Kiosk screen. Platform navigation is disabled for edge nodes.\n\nTo release this tablet, decommission the active station session below:',
                style: TextStyle(fontSize: 12.5, color: Color(0xFF475569), height: 1.4),
              ),
              const SizedBox(height: 18),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFE11D48),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  elevation: 0,
                ),
                icon: const Icon(Icons.logout_rounded, size: 18),
                label: const Text(
                  'Decommission Terminal / Logout',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
                onPressed: () async {
                  Navigator.of(ctx).pop();
                  final auth = context.read<AuthProvider>();
                  await auth.logout();
                  if (mounted) {
                    Navigator.of(context).pushAndRemoveUntil(
                      MaterialPageRoute(builder: (_) => const AuthGate()),
                      (route) => false,
                    );
                  }
                },
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  side: const BorderSide(color: Color(0xFFE2E8F0)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Return to Kiosk View', style: TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final user = auth.user;
    final stationName = user?.name ?? 'Gate Kiosk';
    final companyName = user?.companyName ?? 'Enterprise';

    // Status pill accent — derived directly from live state, so it can never
    // show a stale "ready" indicator when nobody is in frame.
    final Color accentColor = _isProcessing
        ? const Color(0xFFF59E0B)
        : (_faceDetected ? const Color(0xFF10B981) : const Color(0xFF4F46E5));
    final IconData statusIcon = _isProcessing
        ? Icons.hourglass_top_rounded
        : (_faceDetected ? Icons.face_retouching_natural_rounded : Icons.person_search_rounded);
    final Color statusIconColor = _isProcessing
        ? const Color(0xFFFDE68A)
        : (_faceDetected ? const Color(0xFF6EE7B7) : Colors.white);

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: const Color(0xFFF8FAFC),
      // Swipe in from the right edge (or tap the header button) for today's board.
      endDrawer: const KioskGateBoard(),
      drawerEdgeDragWidth: 36,
      onEndDrawerChanged: (open) {
        // Pause recognition behind the panel so no result card pops up unseen.
        setState(() => _isModalOpen = open);
        if (open) {
          _stopDetectionStream();
        } else {
          _resumeScanningAfterCooldown();
        }
      },
      body: SafeArea(
        child: Column(
          children: [
            // ── TOP ENTERPRISE HEADER ──
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0), width: 1)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: (user?.companyLogo != null && user!.companyLogo!.isNotEmpty)
                        ? Image.network(
                            user.companyLogo!,
                            headers: ClientPlatform.imageHeaders(AppConfig.appVersion),
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => Center(
                              child: Text(
                                (companyName.isNotEmpty ? companyName[0] : 'K').toUpperCase(),
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF4F46E5)),
                              ),
                            ),
                          )
                        : Center(
                            child: Text(
                              (companyName.isNotEmpty ? companyName[0] : 'K').toUpperCase(),
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF4F46E5)),
                            ),
                          ),
                  ),
                  const SizedBox(width: 10),

                  // Station Title
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          stationName,
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '$companyName · AI Gate Kiosk',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: Color(0xFF64748B)),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),

                  IconButton(
                    tooltip: "Today's visitors · approved / waiting",
                    onPressed: () => _scaffoldKey.currentState?.openEndDrawer(),
                    icon: const Icon(Icons.fact_check_outlined, size: 20, color: Color(0xFF4F46E5)),
                  ),

                  // FR Health Pill
                  Tooltip(
                    message: _frStatusDetail ?? 'FR Inference Engine Status',
                    child: InkWell(
                      onTap: _checkFrHealth,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
                        decoration: BoxDecoration(
                          color: _frStatus == 'online'
                              ? const Color(0xFFDCFCE7)
                              : (_frStatus == 'offline' ? const Color(0xFFFEE2E2) : const Color(0xFFF1F5F9)),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _frStatus == 'online'
                                ? const Color(0xFF86EFAC)
                                : (_frStatus == 'offline' ? const Color(0xFFFECACA) : const Color(0xFFCBD5E1)),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _frStatus == 'online' ? Icons.sensors_rounded : Icons.sensors_off_rounded,
                              size: 12,
                              color: _frStatus == 'online'
                                  ? const Color(0xFF15803D)
                                  : (_frStatus == 'offline' ? const Color(0xFFB91C1C) : const Color(0xFF64748B)),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _frStatus == 'online'
                                  ? (_frRosterSize != null ? 'AI LIVE ($_frRosterSize)' : 'AI LIVE')
                                  : (_frStatus == 'offline' ? 'AI OFFLINE' : 'CHECKING'),
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                color: _frStatus == 'online'
                                    ? const Color(0xFF15803D)
                                    : (_frStatus == 'offline' ? const Color(0xFFB91C1C) : const Color(0xFF64748B)),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(width: 8),

                  // Clock (self-contained; ticks without rebuilding the screen)
                  const _KioskClock(),

                  const SizedBox(width: 4),

                  IconButton(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                    icon: const Icon(Icons.flip_camera_ios_rounded, color: Color(0xFF4F46E5), size: 18),
                    tooltip: 'Switch Camera',
                    onPressed: _switchCamera,
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                    icon: const Icon(Icons.lock_outline_rounded, color: Color(0xFF64748B), size: 18),
                    tooltip: 'Admin Terminal Unlock',
                    onPressed: _showAdminExitDialog,
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                    icon: const Icon(Icons.power_settings_new_rounded, color: Color(0xFFE11D48), size: 18),
                    tooltip: 'Logout Station Session',
                    onPressed: _showLogoutConfirmDialog,
                  ),
                ],
              ),
            ),

            // ── MAIN FULLSCREEN CAMERA VIEWPORT ──
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final isCameraReady = _isCameraInitialized && _cameraController != null && _cameraController!.value.isInitialized;
                    final previewRatio = isCameraReady ? (1.0 / _cameraController!.value.aspectRatio) : (9 / 16);

                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        // Base Live Camera Layer with 100% Full Bleed (No Black Padding)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(20),
                          child: Container(
                            color: Colors.black,
                            width: constraints.maxWidth,
                            height: constraints.maxHeight,
                            child: _cameraError != null
                                ? Center(
                                    child: Padding(
                                      padding: const EdgeInsets.all(20),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.videocam_off_rounded, color: Color(0xFF94A3B8), size: 48),
                                          const SizedBox(height: 12),
                                          Text(_cameraError!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 13)),
                                          const SizedBox(height: 14),
                                          ElevatedButton(
                                            onPressed: () {
                                              setState(() => _cameraError = null);
                                              _initCamera();
                                            },
                                            child: const Text('Retry Camera'),
                                          ),
                                        ],
                                      ),
                                    ),
                                  )
                                : !isCameraReady
                                    ? const Center(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            CircularProgressIndicator(color: Color(0xFF4F46E5)),
                                            SizedBox(height: 12),
                                            Text('Initializing AI Camera...', style: TextStyle(color: Colors.white, fontSize: 13)),
                                          ],
                                        ),
                                      )
                                    : GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        // Detection is fully automatic via the live stream. A tap is
                                        // only a manual recovery: if scanning ever stalls, tapping
                                        // re-kicks the stream (it never blocks the auto path).
                                        onTap: () {
                                          if (!_isProcessing && !_isTakingSnapshot && _matchedPerson == null && !_isUnknownPerson) {
                                            _startDetectionStream();
                                          }
                                        },
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            // Undistorted Full Bleed Live Camera Feed
                                            SizedBox(
                                              width: constraints.maxWidth,
                                              height: constraints.maxHeight,
                                              child: FittedBox(
                                                fit: BoxFit.cover,
                                                clipBehavior: Clip.hardEdge,
                                                child: SizedBox(
                                                  width: previewRatio * 1000,
                                                  height: 1000,
                                                  child: CameraPreview(_cameraController!),
                                                ),
                                              ),
                                            ),

                                            // No alignment oval. It implied a
                                            // positioning requirement that no
                                            // longer exists (any visible face is
                                            // processed) and its colour state went
                                            // stale — showing "ready" on an empty
                                            // frame. The status pill alone conveys
                                            // what the terminal is doing.
                                          ],
                                        ),
                                      ),
                          ),
                        ),

                        // Top Floating Status Pill
                        if (_matchedPerson == null)
                          Positioned(
                            top: 14,
                            left: 16,
                            right: 16,
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.8),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(color: accentColor.withValues(alpha: 0.6), width: 1.2),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: 0.25),
                                      blurRadius: 8,
                                      offset: const Offset(0, 3),
                                    ),
                                  ],
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (_isProcessing)
                                      const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                    else if (_frStatus != 'online')
                                      const Icon(Icons.cloud_off_rounded, color: Color(0xFFFBBF24), size: 14)
                                    else
                                      Icon(statusIcon, color: statusIconColor, size: 14),
                                    const SizedBox(width: 7),
                                    Flexible(
                                      child: Text(
                                        _statusText ?? (_frStatus == 'online' ? _kIdlePrompt : 'Server not online · Scanning paused'),
                                        style: const TextStyle(fontSize: 12, color: Colors.white, fontWeight: FontWeight.w600),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                        // ── OVERLAY 1: MATCHED PERSON (VISITOR / EMPLOYEE) ──
                        if (_matchedPerson != null)
                          Positioned.fill(
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: const Color(0xFFE2E8F0)),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.1),
                                    blurRadius: 20,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                              ),
                              padding: const EdgeInsets.all(16),
                              child: _buildMatchedProfileOverlay(),
                            ),
                          ),

                        // ── OVERLAY 2: UNKNOWN PERSON DETECTED (QUICK WALK-IN PROMPT) ──
                        // Sits cleanly at the bottom without any overlapping elements
                        if (_matchedPerson == null && _isUnknownPerson)
                          Positioned(
                            left: 12,
                            right: 12,
                            bottom: 16,
                            child: Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: const Color(0xFF0284C7), width: 1.5),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.25),
                                    blurRadius: 18,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(8),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF0F9FF),
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                        child: const Icon(Icons.person_search_rounded, color: Color(0xFF0284C7), size: 22),
                                      ),
                                      const SizedBox(width: 10),
                                      const Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              'Face Not Recognized · New Visitor?',
                                              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                                            ),
                                            Text(
                                              'Register walk-in in 30 seconds with captured photo',
                                              style: TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        icon: const Icon(Icons.close_rounded, color: Color(0xFF94A3B8), size: 18),
                                        onPressed: _isProcessing ? null : _resetScanState,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: ElevatedButton.icon(
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: const Color(0xFF0284C7),
                                            foregroundColor: Colors.white,
                                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                            padding: const EdgeInsets.symmetric(vertical: 10),
                                          ),
                                          onPressed: () => _openWalkInModal(photoBase64: _unknownFaceBase64),
                                          icon: const Icon(Icons.person_add_alt_1_rounded, size: 16),
                                          label: const Text(
                                            'Register Walk-In Visit',
                                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      OutlinedButton(
                                        style: OutlinedButton.styleFrom(
                                          side: const BorderSide(color: Color(0xFFCBD5E1)),
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                        ),
                                        onPressed: _isProcessing ? null : _resetScanState,
                                        child: const Text('Scan Again', style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w700)),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMatchedProfileOverlay() {
    final matchType = _matchedPerson!['match_type'] ?? 'visitor';
    final isEmployee = matchType == 'employee';
    final name = _matchedPerson!['visitorName'] ?? _matchedPerson!['employeeName'] ?? _matchedPerson!['person_name'] ?? _matchedPerson!['name'] ?? (isEmployee ? 'Employee' : 'Visitor');
    final org = _matchedPerson!['organization'] ?? _matchedPerson!['department'] ?? (isEmployee ? 'Internal Staff' : 'Enterprise Directory');
    final phone = _matchedPerson!['phone'] ?? _matchedPerson!['mobileNumber'] ?? _matchedPerson!['employeeMobile'] ?? '';
    // Same three flags the server's watchlist gate checks.
    final isWatchlisted = _matchedPerson!['blacklisted'] == true ||
        _matchedPerson!['isWatchlisted'] == true ||
        _matchedPerson!['status'] == 'blacklisted';
    final rawConf = _matchedPerson!['confidence'];
    final confidence = rawConf is num ? '${((rawConf <= 1 ? rawConf * 100 : rawConf)).toStringAsFixed(0)}%' : 'score n/a';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top Header with Close/Dismiss
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: isWatchlisted ? const Color(0xFFFFF1F2) : const Color(0xFFDCFCE7),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: isWatchlisted ? const Color(0xFFFECDD3) : const Color(0xFFBBF7D0)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isWatchlisted ? Icons.warning_rounded : Icons.verified_user_rounded,
                    size: 13,
                    color: isWatchlisted ? const Color(0xFF9F1239) : const Color(0xFF15803D),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    isWatchlisted ? 'Watchlist Alert' : 'Verified $matchType ($confidence)',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: isWatchlisted ? const Color(0xFF9F1239) : const Color(0xFF15803D)),
                  ),
                ],
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Dismiss',
              icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
              // Disabled mid-request: closing then let a late reply pop a
              // Welcome/Goodbye for someone no longer on screen.
              onPressed: _isProcessing ? null : _resetScanState,
            ),
          ],
        ),
        const SizedBox(height: 8),

        Expanded(
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              // Avatar & Basic Info
              Center(
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: isEmployee ? const Color(0xFFF0FDF4) : const Color(0xFFEEF2FF),
                    shape: BoxShape.circle,
                    border: Border.all(color: isEmployee ? const Color(0xFF16A34A) : const Color(0xFF4F46E5), width: 2),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: _capturedFrameBase64 != null
                      ? Image.memory(base64Decode(_capturedFrameBase64!), fit: BoxFit.cover, errorBuilder: (_, __, ___) => Icon(isEmployee ? Icons.badge_rounded : Icons.person_rounded, size: 36, color: isEmployee ? const Color(0xFF16A34A) : const Color(0xFF4F46E5)))
                      : Icon(isEmployee ? Icons.badge_rounded : Icons.person_rounded, size: 36, color: isEmployee ? const Color(0xFF16A34A) : const Color(0xFF4F46E5)),
                ),
              ),
              const SizedBox(height: 6),
              Text(name, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
              Text(
                isEmployee ? 'Staff Employee · $org' : org,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
              ),
              if (phone.isNotEmpty)
                Text(phone, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),

              const SizedBox(height: 12),

              // ── CASE 1: EMPLOYEE ──
              if (isEmployee) ...[
                Builder(
                  builder: (context) {
                    final empList = context.read<EmployeeProvider>().employees;
                    final pName = name.toLowerCase().trim();
                    final pCode = (_matchedPerson!['employeeCode'] ?? _matchedPerson!['employeeId'] ?? _matchedPerson!['code'])?.toString().trim();
                    final pPhone = phone.trim();

                    final matchedEmp = empList.where((e) {
                      if (pCode != null && pCode.isNotEmpty && e.employeeCode.toLowerCase() == pCode.toLowerCase()) return true;
                      if (e.name.toLowerCase().trim() == pName) return true;
                      if (pPhone.isNotEmpty && e.phone.replaceAll(RegExp(r'\D'), '') == pPhone.replaceAll(RegExp(r'\D'), '')) return true;
                      return false;
                    }).firstOrNull;

                    final empCode = matchedEmp?.employeeCode ?? _matchedPerson!['employeeCode'] ?? _matchedPerson!['employeeId'] ?? 'EMP-SYNC';
                    final empDesignation = matchedEmp?.designation ?? _matchedPerson!['designation'] ?? 'Staff Employee';
                    final empDepartment = matchedEmp?.department ?? org;
                    final rawStatus = (matchedEmp?.status ?? _matchedPerson!['status'] ?? 'active').toString().toLowerCase();
                    final isEmpActive = rawStatus == 'active' || rawStatus.isEmpty;

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: isEmpActive ? const Color(0xFFF0FDF4) : const Color(0xFFFEF2F2),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: isEmpActive ? const Color(0xFFBBF7D0) : const Color(0xFFFECACA)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(isEmpActive ? Icons.badge_rounded : Icons.gpp_bad_rounded, color: isEmpActive ? const Color(0xFF16A34A) : const Color(0xFFDC2626), size: 18),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      isEmpActive ? 'Internal Staff Member' : 'Access Restricted · Inactive Profile',
                                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: isEmpActive ? const Color(0xFF166534) : const Color(0xFF991B1B)),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                isEmpActive
                                    ? 'Internal employees do not require a visitor pass. Please proceed directly through the staff entrance or attendance terminal.'
                                    : 'Employee account is inactive in HRMS. Please report to Security / HR desk.',
                                style: TextStyle(fontSize: 11.5, color: isEmpActive ? const Color(0xFF15803D) : const Color(0xFF991B1B), height: 1.4),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFE2E8F0))),
                          child: Column(
                            children: [
                              _buildDetailRow(Icons.pin_rounded, 'Employee Code', empCode),
                              const SizedBox(height: 4),
                              _buildDetailRow(Icons.business_rounded, 'Department', empDepartment),
                              const SizedBox(height: 4),
                              _buildDetailRow(Icons.work_outline_rounded, 'Designation', empDesignation),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          height: 44,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: isEmpActive ? const Color(0xFF16A34A) : const Color(0xFFE11D48),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            onPressed: _resetScanState,
                            child: Text(isEmpActive ? 'ACKNOWLEDGE & PROCEED' : 'CLOSE', style: const TextStyle(fontWeight: FontWeight.w800)),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ]

              // ── CASE 2: VISITOR WITH ACTIVE / SCHEDULED VISIT ──
              else if (_matchedVisit != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _matchedVisit!.isCheckedIn ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _matchedVisit!.isCheckedIn ? const Color(0xFFBFDBFE) : const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            _matchedVisit!.isCheckedIn
                                ? Icons.login_rounded
                                : (_matchedVisit!.isCheckedOut
                                    ? Icons.task_alt_rounded
                                    : (_matchedVisit!.isRejected || _matchedVisit!.isExpired
                                        ? Icons.cancel_outlined
                                        : Icons.event_available_rounded)),
                            color: _matchedVisit!.isCheckedIn
                                ? const Color(0xFF2563EB)
                                : (_matchedVisit!.isCheckedOut
                                    ? const Color(0xFF64748B)
                                    : (_matchedVisit!.isRejected || _matchedVisit!.isExpired
                                        ? const Color(0xFFDC2626)
                                        : const Color(0xFF4F46E5))),
                            size: 16,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _matchedVisit!.isCheckedIn
                                  ? 'Active On-Premise Visit'
                                  : (_matchedVisit!.isPendingApproval
                                      ? 'Visit Awaiting Host Approval'
                                      : (_matchedVisit!.isCheckedOut
                                          ? 'Completed Visit'
                                          : (_matchedVisit!.isExpired
                                              ? 'Expired Visit'
                                              : (_matchedVisit!.isRejected
                                                  ? 'Declined Visit'
                                                  : 'Scheduled Visit Found')))),
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: _matchedVisit!.isCheckedIn
                                    ? const Color(0xFF1E40AF)
                                    : (_matchedVisit!.isCheckedOut
                                        ? const Color(0xFF475569)
                                        : (_matchedVisit!.isRejected || _matchedVisit!.isExpired
                                            ? const Color(0xFF991B1B)
                                            : const Color(0xFF0F172A))),
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                            decoration: BoxDecoration(
                              color: _matchedVisit!.isCheckedIn
                                  ? const Color(0xFFDBEAFE)
                                  : (_matchedVisit!.isPendingApproval
                                      ? const Color(0xFFFEF3C7)
                                      : (_matchedVisit!.isCheckedOut
                                          ? const Color(0xFFF1F5F9)
                                          : (_matchedVisit!.isRejected || _matchedVisit!.isExpired
                                              ? const Color(0xFFFEE2E2)
                                              : const Color(0xFFDCFCE7)))),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              _matchedVisit!.status.toUpperCase(),
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                color: _matchedVisit!.isCheckedIn
                                    ? const Color(0xFF1D4ED8)
                                    : (_matchedVisit!.isPendingApproval
                                        ? const Color(0xFFB45309)
                                        : (_matchedVisit!.isCheckedOut
                                            ? const Color(0xFF64748B)
                                            : (_matchedVisit!.isRejected || _matchedVisit!.isExpired
                                                ? const Color(0xFFB91C1C)
                                                : const Color(0xFF15803D)))),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const Divider(color: Color(0xFFE2E8F0), height: 14),
                      _buildDetailRow(Icons.person_outline, 'Host Employee', '${_matchedVisit!.hostEmployeeName} (${_matchedVisit!.hostDepartment ?? 'Staff'})'),
                      const SizedBox(height: 4),
                      _buildDetailRow(Icons.assignment_outlined, 'Visit Purpose', _matchedVisit!.purpose),
                      const SizedBox(height: 4),
                      _buildDetailRow(
                        Icons.schedule_rounded,
                        'Schedule',
                        _matchedVisit!.expectedArrival != null ? DateFormat('hh:mm a, dd MMM').format(_matchedVisit!.expectedArrival!) : 'Today',
                      ),
                      // Early / late / on-time vs the booked window.
                      if (!_matchedVisit!.isCheckedIn && !_matchedVisit!.isCheckedOut)
                        _buildArrivalTimingBanner(_matchedVisit!),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                if (_matchedVisit!.isCheckedOut)
                  Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFE2E8F0))),
                        child: const Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.logout_rounded, color: Color(0xFF64748B), size: 18),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'This visit is already completed — you were checked out. Start a new visit request below to re-enter.',
                                style: TextStyle(fontSize: 11.5, color: Color(0xFF475569), height: 1.35),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      _buildNewVisitCta(),
                    ],
                  )
                else if (_matchedVisit!.isRejected)
                  Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFFECACA))),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.block_rounded, color: Color(0xFFDC2626), size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text('Previous Request Declined',
                                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF991B1B))),
                                  const SizedBox(height: 2),
                                  Text(
                                    _matchedVisit!.rejectionReason?.trim().isNotEmpty == true
                                        ? _matchedVisit!.rejectionReason!
                                        : 'Your earlier visit request was declined. You can raise a fresh request for the host to approve.',
                                    style: const TextStyle(fontSize: 11.5, color: Color(0xFF991B1B), height: 1.35),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      _buildNewVisitCta(label: 'RAISE A NEW VISIT REQUEST'),
                    ],
                  )
                else if (_matchedVisit!.isExpired)
                  Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: const Color(0xFFFFFBEB), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFFDE68A))),
                        child: const Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.timer_off_rounded, color: Color(0xFFD97706), size: 18),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Your booked visit window has expired. Start a new visit request below to re-enter.',
                                style: TextStyle(fontSize: 11.5, color: Color(0xFF92400E), height: 1.35),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      _buildNewVisitCta(),
                    ],
                  )
                else if (_matchedVisit!.isCheckedIn)
                  SizedBox(
                    height: 44,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48), foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                      onPressed: _isProcessing ? null : () => _confirmVisitCheckOut(_matchedVisit!),
                      icon: const Icon(Icons.logout_rounded, size: 18),
                      label: _isProcessing
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Text('CONFIRM DEPARTURE & CHECK OUT', style: TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  )
                else if (_matchedVisit!.isCancelled)
                  _buildBlockedNotice(
                    icon: Icons.event_busy_rounded,
                    color: const Color(0xFFDC2626),
                    title: 'Visit Cancelled',
                    body: 'This visit was cancelled. Raise a new request below if you still need to enter.',
                    trailing: _buildNewVisitCta(label: 'RAISE A NEW VISIT REQUEST'),
                  )
                else if (_matchedVisit!.isForFutureDay)
                  _buildBlockedNotice(
                    icon: Icons.event_rounded,
                    color: const Color(0xFF0284C7),
                    title: 'Visit Is Not Today',
                    body: 'This pass is valid on ${_matchedVisit!.expectedArrival != null ? DateFormat('EEE, d MMM').format(_matchedVisit!.expectedArrival!) : 'another day'}. '
                        'It cannot be checked in today — ask your host to reschedule, or raise a new request.',
                    trailing: _buildNewVisitCta(label: 'RAISE A REQUEST FOR TODAY'),
                  )
                else if (_matchedVisit!.isPendingApproval)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: const Color(0xFFFFFBEB), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFFDE68A))),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.hourglass_top_rounded, color: Color(0xFFD97706), size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('Not Yet Approved by Host',
                                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF92400E))),
                              const SizedBox(height: 2),
                              Text(
                                'This visit is awaiting approval from ${_matchedVisit!.hostEmployeeName}. Entry cannot be granted until the host approves. Please wait for clearance.',
                                style: const TextStyle(fontSize: 11.5, color: Color(0xFF78350F), height: 1.35),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  SizedBox(
                    height: 44,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                      onPressed: _isProcessing ? null : () => _confirmVisitCheckIn(_matchedVisit!),
                      icon: const Icon(Icons.check_circle_rounded, size: 18),
                      label: _isProcessing
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Text('CONFIRM ARRIVAL & CHECK IN', style: TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ),
              ]

              // ── CASE 3-pre: STILL CHECKING (never claim "no visit" too early) ──
              else if (_isResolvingVisit) ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: const Row(
                    children: [
                      SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF0284C7))),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text('Checking your visit records…',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF475569))),
                      ),
                    ],
                  ),
                ),
              ]

              // ── CASE 3a: COULD NOT VERIFY (network) — NOT the same as "no visit" ──
              else if (_visitLookupFailed) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFECACA)),
                  ),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.cloud_off_rounded, color: Color(0xFFDC2626), size: 16),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text('Could Not Verify Your Visit',
                                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFF991B1B))),
                          ),
                        ],
                      ),
                      SizedBox(height: 4),
                      Text(
                        'The gate terminal could not reach the server, so we cannot confirm whether you have a booked visit. '
                        'Please retry — do not create a duplicate walk-in unless reception asks you to.',
                        style: TextStyle(fontSize: 11.5, color: Color(0xFF991B1B), height: 1.4),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  height: 44,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7), foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                    onPressed: _isProcessing ? null : _retryVisitLookup,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: _isProcessing
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Text('RETRY VISIT VERIFICATION', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(side: const BorderSide(color: Color(0xFFCBD5E1)), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                  onPressed: _resetScanState,
                  child: const Text('Close', style: TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
                ),
              ]

              // ── CASE 3b: SERVER CONFIRMED NO VISIT TODAY ──
              else ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.info_outline_rounded, color: Color(0xFFD97706), size: 16),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text('No Pre-Scheduled Visit Found Today',
                                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFF92400E))),
                          ),
                        ],
                      ),
                      SizedBox(height: 4),
                      Text(
                        'This profile has no visit today. If the visitor was invited, find the invite first — it may be under another name or phone. Otherwise create a walk-in pass.',
                        style: TextStyle(fontSize: 11.5, color: Color(0xFF78350F), height: 1.4),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                _buildFindBookedVisitButton(),
                const SizedBox(height: 8),
                SizedBox(
                  height: 44,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0284C7), foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                    onPressed: () => _openWalkInModal(
                      name: name,
                      phone: phone,
                      email: _matchedPerson!['email']?.toString(),
                      organization: org,
                      category: _matchedPerson!['visitorCategory']?.toString(),
                      photoBase64: _capturedFrameBase64,
                      visitorId: (_matchedPerson!['_id'] ?? _matchedPerson!['id'])?.toString(),
                    ),
                    icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                    label: const Text('CREATE WALK-IN VISIT & CHECK IN', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(side: const BorderSide(color: Color(0xFFCBD5E1)), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                  onPressed: _isProcessing ? null : _confirmGenericGateArrival,
                  child: const Text('Record Fast Gate Arrival Only', style: TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDetailRow(IconData icon, String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 13, color: const Color(0xFF64748B)),
        const SizedBox(width: 6),
        SizedBox(
          width: 95,
          child: Text(
            label,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
          ),
        ),
        Expanded(
          child: Text(
            value.isNotEmpty ? value : '—',
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────
// KIOSK SHEET 2: QR CODE / PASS CHECK-IN (WHITE THEME)
// ─────────────────────────────────────────────────────────────
class _KioskCheckInSheet extends StatefulWidget {
  /// Open on the typed search (pass code, name or phone) instead of the camera.
  final bool startManual;
  const _KioskCheckInSheet({this.startManual = false});

  @override
  State<_KioskCheckInSheet> createState() => _KioskCheckInSheetState();
}

class _KioskCheckInSheetState extends State<_KioskCheckInSheet> {
  final TextEditingController _codeController = TextEditingController();
  final MobileScannerController _cameraController = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    facing: CameraFacing.back,
  );

  late bool _isScanning = !widget.startManual;
  bool _isLoading = false;
  Map<String, dynamic>? _resolvedResult;
  String? _errorMessage;

  @override
  void dispose() {
    _cameraController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _handleScan(String rawCode) async {
    if (_isLoading) return;
    final vms = context.read<VmsProvider>();

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      await _cameraController.stop();
    } catch (_) {}

    final result = await vms.scanPassCode(rawCode);

    if (!mounted) return;

    if (result['matched'] == true) {
      setState(() {
        _isLoading = false;
        _isScanning = false;
        _resolvedResult = result;
      });
    } else {
      setState(() {
        _isLoading = false;
        _errorMessage = result['error']?.toString() ?? 'No active pass found for this code.';
      });
    }
  }

  Future<void> _submitCheckIn() async {
    final visit = _resolvedResult?['visit'];
    final visitId = (visit?['_id'] ?? visit?['id'])?.toString();

    if (visitId == null || visitId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cannot check in: Visit record is missing ID.')),
      );
      return;
    }

    if (_isLoading) return;
    setState(() => _isLoading = true);
    final vms = context.read<VmsProvider>();
    final passCode = _resolvedResult?['passCode']?.toString();
    final rbac = context.read<AuthProvider>().rbac;

    // Same compliance / watchlist override path as the face-recognition card.
    final res = await checkInWithGuardOverride(
      context,
      visitorName: visit?['visitorName']?.toString(),
      allowSecurityOverride: rbac.canManageWatchlist,
      vms: vms,
      visitId: visitId,
      checkIn: (compliance, security, reason) => vms.checkInVisit(
        visitId,
        passCode: passCode,
        guardOverride: compliance,
        guardSecurityOverride: security,
        guardOverrideReason: reason,
      ),
    );

    if (!mounted) return;
    setState(() => _isLoading = false);
    if (res['overrideCancelled'] == true) return;

    if (res['success'] == true) {
      Navigator.of(context).pop();
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: Color(0xFF16A34A))),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.check_circle_rounded, color: Color(0xFF16A34A), size: 50),
              const SizedBox(height: 12),
              const Text('Check-In Approved!', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
              const SizedBox(height: 6),
              const Text('Please collect your visitor badge at the gate counter.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
              const SizedBox(height: 16),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Complete & Close'),
              ),
            ],
          ),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['error']?.toString() ?? 'Check-in failed.'),
          backgroundColor: const Color(0xFFE11D48),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        height: MediaQuery.of(context).size.height * 0.85,
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(color: const Color(0xFFF0FDF4), borderRadius: BorderRadius.circular(8)),
                  child: const Icon(Icons.qr_code_scanner_rounded, color: Color(0xFF16A34A), size: 20),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Gate Pass Scanner & Check-In',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const Divider(color: Color(0xFFE2E8F0), height: 20),

            if (_errorMessage != null)
              Container(
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(color: const Color(0xFFFFF1F2), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFFFECDD3))),
                child: Text(_errorMessage!, style: const TextStyle(color: Color(0xFF9F1239), fontSize: 12, fontWeight: FontWeight.w600)),
              ),

            Expanded(
              child: _resolvedResult != null
                  ? _buildResolvedPassView()
                  : (_isScanning ? _buildScannerView() : _buildManualCodeView()),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScannerView() {
    return Column(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Stack(
              alignment: Alignment.center,
              children: [
                MobileScanner(
                  controller: _cameraController,
                  onDetect: (cap) {
                    final b = cap.barcodes;
                    if (b.isNotEmpty && b.first.rawValue != null) {
                      _handleScan(b.first.rawValue!);
                    }
                  },
                ),
                Container(
                  width: 210,
                  height: 210,
                  decoration: BoxDecoration(
                    border: Border.all(color: const Color(0xFF16A34A), width: 2),
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: const Color(0xFF4F46E5)),
          onPressed: () {
            _cameraController.stop();
            setState(() => _isScanning = false);
          },
          icon: const Icon(Icons.keyboard_outlined, size: 16),
          label: const Text('Type pass code, name or mobile'),
        ),
      ],
    );
  }

  Widget _buildManualCodeView() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Icon(Icons.dialpad_rounded, size: 36, color: Color(0xFF16A34A)),
        const SizedBox(height: 10),
        const Text('Find a booked visit', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
        const SizedBox(height: 4),
        const Text('Pass code, visitor name or mobile number', style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
        const SizedBox(height: 16),
        TextField(
          controller: _codeController,
          autofocus: true,
          style: const TextStyle(color: Color(0xFF0F172A), fontSize: 16, fontWeight: FontWeight.w700),
          textAlign: TextAlign.center,
          decoration: InputDecoration(
            hintText: 'Pass code, name or mobile',
            filled: true,
            fillColor: const Color(0xFFF8FAFC),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF16A34A), width: 1.5)),
          ),
          onSubmitted: (v) {
            if (v.trim().isNotEmpty) _handleScan(v.trim());
          },
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () {
                  setState(() => _isScanning = true);
                  _cameraController.start();
                },
                child: const Text('Back to Scanner'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                onPressed: () {
                  final v = _codeController.text.trim();
                  if (v.isNotEmpty) _handleScan(v);
                },
                child: const Text('Verify Pass'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildNoVisitTodayView(String visitorName) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(Icons.event_busy_rounded, size: 36, color: Color(0xFFD97706)),
        const SizedBox(height: 10),
        const Text('No visit booked for today', textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
        const SizedBox(height: 6),
        Text(
          '$visitorName is registered, but has no visit to check in today. '
          'Try their pass code or phone in case the invite is under another name. '
          'Otherwise close this and create a walk-in visit.',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B), height: 1.4),
        ),
        const SizedBox(height: 16),
        OutlinedButton(
          onPressed: () => setState(() {
            _resolvedResult = null;
            _isScanning = false;
            _codeController.clear();
          }),
          child: const Text('Search again'),
        ),
      ],
    );
  }

  Widget _buildResolvedPassView() {
    final visitor = _resolvedResult!['visitor'] ?? {};
    final visit = _resolvedResult!['visit'] ?? {};
    final passCode = _resolvedResult!['passCode'] ?? 'PASS-VALIDATED';

    final visitorName = visitor['visitorName'] ?? visitor['fullName'] ?? visit['visitorName'] ?? 'Visitor';
    final org = visitor['organization'] ?? visit['organization'] ?? 'Guest';
    final hostName = visit['hostEmployeeName'] ?? visit['hostName'] ?? 'Staff Host';
    final purpose = visit['purpose'] ?? 'Official Visit';

    // A visitor profile matched but there is no visit for today (previously this
    // showed a made-up pass and a check-in button that failed with "missing ID").
    if (visit is! Map || (visit['_id'] ?? visit['id']) == null) {
      return _buildNoVisitTodayView(visitorName.toString());
    }

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(passCode, style: const TextStyle(color: Color(0xFF4F46E5), fontWeight: FontWeight.w800, fontSize: 13)),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(color: const Color(0xFFDCFCE7), borderRadius: BorderRadius.circular(6)),
                      child: const Text('SCHEDULED', style: TextStyle(color: Color(0xFF15803D), fontWeight: FontWeight.w800, fontSize: 10.5)),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(visitorName, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                Text(org, style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
                const Divider(color: Color(0xFFE2E8F0), height: 20),
                Row(
                  children: [
                    Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('HOST EMPLOYEE', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: Color(0xFF94A3B8))),
                        Text(hostName, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF0F172A))),
                      ],
                    )),
                    Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('PURPOSE', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: Color(0xFF94A3B8))),
                        Text(purpose, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF0F172A))),
                      ],
                    )),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          const SizedBox(height: 16),
          SizedBox(
            height: 46,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
              onPressed: _isLoading ? null : _submitCheckIn,
              child: _isLoading
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('CONFIRM GATE CHECK-IN', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () {
              setState(() {
                _resolvedResult = null;
                _isScanning = true;
              });
              _cameraController.start();
            },
            child: const Text('Scan Another Pass', style: TextStyle(color: Color(0xFF64748B))),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────
// KIOSK SHEET 3: WALK-IN VISITOR WITH SEARCHABLE HOST PICKER
// ─────────────────────────────────────────────────────────────
class _KioskWalkInSheet extends StatefulWidget {
  final String? initialName;
  final String? initialPhone;
  final String? initialEmail;
  final String? initialOrganization;
  final String? initialCategory;
  final String? initialPhotoBase64;
  final String initialPhotoMime;
  final String? initialVisitorId;

  const _KioskWalkInSheet({
    this.initialPhotoMime = 'image/jpeg',
    this.initialName,
    this.initialPhone,
    this.initialEmail,
    this.initialOrganization,
    this.initialCategory,
    this.initialPhotoBase64,
    this.initialVisitorId,
  });

  @override
  State<_KioskWalkInSheet> createState() => _KioskWalkInSheetState();
}

class _KioskWalkInSheetState extends State<_KioskWalkInSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _phoneController;
  late final TextEditingController _emailController;
  late final TextEditingController _orgController;
  final _purposeController = TextEditingController(text: 'Business Meeting');
  final _vehicleController = TextEditingController();

  // ── Structured assets / belongings ──
  final List<_BelongingItem> _belongingItems = [];
  final List<String> _assetTypes = const [
    'Laptop',
    'Mobile Phone',
    'Tablet',
    'Camera',
    'Toolkit',
    'Hard Drive / USB',
    'Documents / Files',
    'Bag / Backpack',
    'Power Tools',
    'Sample / Material',
    'Other',
  ];

  // ── Visitor signature (NDA acceptance) ──
  final GlobalKey _signatureBoundaryKey = GlobalKey();
  final List<List<Offset>> _signatureStrokes = [];
  String? _signatureDataUrl; // captured data:image/png;base64,... on confirm
  bool _signing = false; // finger down on the pad → form scrolling locked

  // ── NDA (served from company settings in DB) ──
  Map<String, dynamic>? _ndaConfig; // { title, version, content, imageUrl, ... }
  bool _ndaOpened = false;   // visitor actually opened/read the document
  bool _ndaAccepted = false; // visitor explicitly ticked "I have read & accept"

  String _category = 'Client / Business Guest';
  double _durationHours = 2.0;
  String _lunchPreference = 'none';

  String? _selectedHostId;
  String? _selectedHostName;
  String? _selectedHostDept;
  bool _isSubmitting = false;

  /// Guided, quality-checked face photo (required for new walk-ins; the kiosk
  /// recognition frame is unguided and not reliable enough to enroll).
  VisitorFaceCapture? _face;

  Future<bool> _captureFace() async {
    final c = await captureVisitorFace(context, name: _nameController.text);
    if (c == null || !mounted) return false;
    setState(() => _face = c);
    return true;
  }

  /// The number belongs to a profile someone already filled in (e.g. a host's
  /// invite the visitor never completed). Only the face is missing: enroll it
  /// and hand the profile back to the kiosk, which shows their booked visit.
  Future<void> _continueWithProfile(Map<String, dynamic> match) async {
    final id = (match['_id'] ?? match['id'])?.toString();
    if (id == null || id.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isSubmitting = true);
    final full = await context.read<VmsProvider>().fetchVisitorProfile(id);
    if (!mounted) return;
    setState(() => _isSubmitting = false);
    if (full == null) {
      messenger.showSnackBar(const SnackBar(content: Text('Could not load the visitor profile. Check the connection and try again.')));
      return;
    }
    final emb = full.remove('embedding_arcface');
    if (emb is List && emb.isNotEmpty) {
      // Never overwrite a stored face from the gate: that would let anyone
      // take over a profile by typing its phone number.
      messenger.showSnackBar(const SnackBar(
        content: Text('This visitor already has a face on file. Ask them to face the camera again, or security can update the photo from the visitor profile.'),
        backgroundColor: Color(0xFFD97706),
      ));
      return;
    }
    final name = (full['visitorName'] ?? match['visitorName'] ?? 'Visitor').toString();
    // Enrolls the face to this profile (server face gate + duplicate check).
    final c = await captureVisitorFace(context, name: name, visitor: full);
    if (c == null || !mounted) return;
    Navigator.of(context).pop(<String, dynamic>{...full, '_id': id, 'hasFaceEmbedding': true});
  }

  /// True when this form was pre-filled from a RECOGNIZED visitor profile
  /// (identity resolved by the server). Those identity fields must be shown
  /// read-only — the operator can't edit server-owned data, and a matched
  /// visitor is expected, so we also never flag those fields as an error.
  bool get _lockProfileFields =>
      widget.initialVisitorId != null && widget.initialVisitorId!.trim().isNotEmpty;

  /// Locked (server-sourced) field decoration: neutral grey, a small lock icon,
  /// never red. Distinct from the editable/error states.
  InputDecoration _lockedDeco(IconData icon, {bool showLock = true}) {
    return InputDecoration(
      prefixIcon: Icon(icon, color: const Color(0xFF94A3B8), size: 18),
      suffixIcon: showLock ? const Icon(Icons.lock_outline_rounded, color: Color(0xFF94A3B8), size: 15) : null,
      filled: true,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      fillColor: const Color(0xFFF1F5F9),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
      disabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
    );
  }

  // ── Duplicate-phone detection (mirrors the web Visitor Directory) ──
  Timer? _phoneLookupDebounce;
  bool _isCheckingPhone = false;
  Map<String, dynamic>? _existingVisitorMatch; // resolved existing visitor, if any
  String _lastCheckedPhone = '';

  // ── Duplicate-email detection ──
  Timer? _emailLookupDebounce;
  bool _isCheckingEmail = false;
  Map<String, dynamic>? _existingEmailMatch;
  String _lastCheckedEmail = '';

  // ── Organization autocomplete ──
  final FocusNode _orgFocusNode = FocusNode();
  List<String> _orgSuggestionCache = const [];
  bool _orgSuggestionsLoaded = false;

  final List<String> _categories = const [
    'Client / Business Guest',
    'Vendor / Contractor',
    'Interview Candidate',
    'Auditor / Inspector',
    'Maintenance / Engineer',
    'Delivery / Logistics',
    'VIP / Dignitary',
    'Personal Visitor',
  ];

  final List<String> _commonPurposes = const [
    'Business Meeting',
    'Vendor Delivery / Material Inward',
    'Maintenance & Equipment Service',
    'Job Interview',
    'Audit & Compliance Review',
    'Site Visit / Project Discussion',
    'Personal Visit',
  ];

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialName ?? '');
    _phoneController = TextEditingController(text: widget.initialPhone ?? '');
    _emailController = TextEditingController(text: widget.initialEmail ?? '');
    _orgController = TextEditingController(text: widget.initialOrganization ?? '');
    if (widget.initialCategory != null && _categories.contains(widget.initialCategory)) {
      _category = widget.initialCategory!;
    }

    // Duplicate-contact detection only applies to NEW, editable entries. For a
    // recognized visitor the identity is already resolved from the server, so we
    // skip the lookups/banners entirely (their contact matching is expected).
    if (!_lockProfileFields) {
      _phoneController.addListener(_onPhoneChanged);
      _emailController.addListener(_onEmailChanged);
      if (_phoneController.text.trim().isNotEmpty) {
        _onPhoneChanged();
      }
      if (_emailController.text.trim().isNotEmpty) {
        _onEmailChanged();
      }
    }

    // Warm the organization suggestion cache so the very first keystroke can
    // already offer existing companies from the DB.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _preloadOrgSuggestions();
      _loadNdaConfig();
    });
  }

  /// Loads the company's active NDA (title/version/content) from VMS settings so
  /// the walk-in visitor can actually read the agreement served from the DB
  /// before accepting it. Never auto-accepts.
  Future<void> _loadNdaConfig() async {
    if (!mounted) return;
    final vms = context.read<VmsProvider>();
    final nda = await vms.fetchNdaConfig();
    if (!mounted) return;
    setState(() => _ndaConfig = nda);
  }

  Future<void> _preloadOrgSuggestions() async {
    if (!mounted) return;
    final vms = context.read<VmsProvider>();
    final list = await vms.fetchOrganizationSuggestions(limit: 50);
    if (!mounted) return;
    setState(() {
      _orgSuggestionCache = list;
      _orgSuggestionsLoaded = true;
    });
  }

  @override
  void dispose() {
    _phoneLookupDebounce?.cancel();
    _emailLookupDebounce?.cancel();
    _phoneController.removeListener(_onPhoneChanged);
    _emailController.removeListener(_onEmailChanged);
    _orgFocusNode.dispose();
    _nameController.dispose();
    _phoneController.dispose();
    _emailController.dispose();
    _orgController.dispose();
    _purposeController.dispose();
    _vehicleController.dispose();
    for (final item in _belongingItems) {
      item.dispose();
    }
    super.dispose();
  }

  void _openSearchableHostPicker() {
    final empProv = context.read<EmployeeProvider>();
    final allEmployees = empProv.allEmployees;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (sheetCtx) => _SearchableHostPickerModal(
        employees: allEmployees,
        onSelected: (emp) {
          setState(() {
            _selectedHostId = emp.id;
            _selectedHostName = emp.name;
            _selectedHostDept = emp.department;
          });
        },
      ),
    );
  }

  /// Debounced reaction to phone-field edits. Once the operator has typed a
  /// plausibly complete number we ask the server whether it already belongs to
  /// a registered visitor, then surface an inline banner if so.
  void _onPhoneChanged() {
    final raw = _phoneController.text.trim();
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');

    _phoneLookupDebounce?.cancel();

    // Clear any stale match as soon as the number changes.
    if (_existingVisitorMatch != null) {
      setState(() => _existingVisitorMatch = null);
    }

    // Only look up once we have enough digits to be a real number.
    if (digits.length < 10) {
      _lastCheckedPhone = '';
      return;
    }

    _phoneLookupDebounce = Timer(const Duration(milliseconds: 450), () {
      _runPhoneDuplicateCheck(raw);
    });
  }

  Future<void> _runPhoneDuplicateCheck(String phone) async {
    final normalized = phone.replaceAll(RegExp(r'[^0-9]'), '');
    if (normalized == _lastCheckedPhone && _existingVisitorMatch != null) return;
    _lastCheckedPhone = normalized;

    // Prefer the pre-loaded directory for an instant hit; fall back to server.
    final vms = context.read<VmsProvider>();
    final localHit = vms.findRegisteredVisitorByPhone(phone);
    if (localHit != null) {
      if (!mounted) return;
      setState(() {
        _existingVisitorMatch = localHit;
        _isCheckingPhone = false;
      });
      return;
    }

    if (!mounted) return;
    setState(() => _isCheckingPhone = true);

    final result = await vms.lookupVisitorByContact(phone: phone);

    if (!mounted) return;
    // Ignore a stale response if the operator kept typing.
    final currentDigits = _phoneController.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (currentDigits != normalized) {
      setState(() => _isCheckingPhone = false);
      return;
    }

    setState(() {
      _isCheckingPhone = false;
      _existingVisitorMatch =
          (result['exists'] == true && result['visitor'] is Map) ? result['visitor'] as Map<String, dynamic> : null;
    });
  }

  /// Debounced reaction to email edits — checks whether the email already
  /// belongs to a registered visitor (server-side, directory-wide).
  void _onEmailChanged() {
    final email = _emailController.text.trim();
    _emailLookupDebounce?.cancel();

    if (_existingEmailMatch != null) {
      setState(() => _existingEmailMatch = null);
    }

    // Only look up once it looks like a complete email.
    if (!RegExp(r'^[\w.+-]+@[\w-]+\.[\w.-]+$').hasMatch(email)) {
      _lastCheckedEmail = '';
      return;
    }

    _emailLookupDebounce = Timer(const Duration(milliseconds: 500), () {
      _runEmailDuplicateCheck(email);
    });
  }

  Future<void> _runEmailDuplicateCheck(String email) async {
    final normalized = email.toLowerCase();
    if (normalized == _lastCheckedEmail && _existingEmailMatch != null) return;
    _lastCheckedEmail = normalized;

    if (!mounted) return;
    setState(() => _isCheckingEmail = true);

    final vms = context.read<VmsProvider>();
    final result = await vms.lookupVisitorByContact(email: email);

    if (!mounted) return;
    // Ignore stale response if the operator kept editing.
    if (_emailController.text.trim().toLowerCase() != normalized) {
      setState(() => _isCheckingEmail = false);
      return;
    }

    setState(() {
      _isCheckingEmail = false;
      _existingEmailMatch =
          (result['exists'] == true && result['visitor'] is Map) ? result['visitor'] as Map<String, dynamic> : null;
    });
  }

  /// Compact inline notice for an email that already belongs to a visitor.
  /// Suppressed when the phone match already points to the SAME visitor (to
  /// avoid showing two banners that say the same thing).
  Widget _buildDuplicateEmailBanner() {
    if (_isCheckingEmail) {
      return const Padding(
        padding: EdgeInsets.only(top: 6),
        child: Row(
          children: [
            SizedBox(width: 11, height: 11, child: CircularProgressIndicator(strokeWidth: 1.6, color: Color(0xFF64748B))),
            SizedBox(width: 6),
            Text('Checking email…', style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
          ],
        ),
      );
    }

    final match = _existingEmailMatch;
    if (match == null) return const SizedBox.shrink();

    // If the phone already resolved to the same visitor, the phone banner covers it.
    final phoneMatch = _existingVisitorMatch;
    if (phoneMatch != null) {
      final a = (match['_id'] ?? match['id'])?.toString();
      final b = (phoneMatch['_id'] ?? phoneMatch['id'])?.toString();
      if (a != null && a == b) return const SizedBox.shrink();
    }

    final name = (match['visitorName'] ?? match['name'] ?? 'Registered Guest').toString();
    final org = (match['organization'] ?? match['company'] ?? '').toString();
    final subtitle = org.isNotEmpty ? '$name · $org' : name;
    const Color fg = Color(0xFF9A3412);

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF7ED),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFFED7AA)),
        ),
        child: Row(
          children: [
            const Icon(Icons.alternate_email_rounded, size: 15, color: fg),
            const SizedBox(width: 6),
            Expanded(
              child: RichText(
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                text: TextSpan(
                  style: const TextStyle(fontSize: 11, color: fg, height: 1.25),
                  children: [
                    const TextSpan(text: 'Email already registered — ', style: TextStyle(fontWeight: FontWeight.w700)),
                    TextSpan(text: subtitle),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Company/organization field with typeahead against existing companies in the
  /// DB. The operator can pick an existing company or simply type a brand-new
  /// one (free text is preserved — this is add-or-select, like the web modal).
  Widget _buildOrgAutocomplete() {
    return RawAutocomplete<String>(
      textEditingController: _orgController,
      focusNode: _orgFocusNode,
      // Collapse the options overlay after a pick by dropping focus.
      onSelected: (_) => _orgFocusNode.unfocus(),
      optionsBuilder: (TextEditingValue value) async {
        final query = value.text.trim();
        // Capture the provider BEFORE any async gap (no context use after await).
        final vms = context.read<VmsProvider>();
        // If the warm cache never loaded (e.g. offline at open), try once now.
        if (!_orgSuggestionsLoaded) {
          await _preloadOrgSuggestions();
        }
        // Empty query → offer the most frequent companies from the warm cache.
        if (query.isEmpty) {
          return _orgSuggestionCache.take(8);
        }
        // Filter the cache instantly for responsiveness…
        final lower = query.toLowerCase();
        final local = _orgSuggestionCache
            .where((o) => o.toLowerCase().contains(lower))
            .toList();
        if (local.isNotEmpty) return local.take(8);
        // …then fall back to a server query for anything outside the warm set.
        final remote = await vms.fetchOrganizationSuggestions(q: query, limit: 8);
        return remote;
      },
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
        return TextFormField(
          controller: controller,
          focusNode: focusNode,
          style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
          decoration: _inputDeco('e.g. Acme Corp', Icons.business_outlined),
          textCapitalization: TextCapitalization.words,
          validator: _validateOrg,
          onFieldSubmitted: (_) => onFieldSubmitted(),
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        final items = options.toList();
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(10),
            child: ConstrainedBox(
              // Match the field width roughly (half the row) and cap height.
              constraints: const BoxConstraints(maxHeight: 220, maxWidth: 320),
              child: ListView.separated(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: items.length,
                separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                itemBuilder: (context, i) {
                  final option = items[i];
                  return InkWell(
                    onTap: () => onSelected(option),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      child: Row(
                        children: [
                          const Icon(Icons.business_rounded, size: 15, color: Color(0xFF64748B)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              option,
                              style: const TextStyle(fontSize: 12.5, color: Color(0xFF0F172A)),
                              overflow: TextOverflow.ellipsis,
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
        );
      },
    );
  }

  // ── Structured assets / belongings ──

  void _addBelongingItem() {
    setState(() => _belongingItems.add(_BelongingItem(type: _assetTypes.first)));
  }

  void _removeBelongingItem(int index) {
    setState(() {
      final removed = _belongingItems.removeAt(index);
      removed.dispose();
    });
  }

  Widget _buildBelongingRow(int index) {
    final item = _belongingItems[index];
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Item type dropdown (~42%)
          Expanded(
            flex: 42,
            child: DropdownButtonFormField<String>(
              initialValue: item.type,
              isExpanded: true,
              style: const TextStyle(color: Color(0xFF0F172A), fontSize: 12.5),
              decoration: _inputDeco('', Icons.inventory_2_outlined),
              items: _assetTypes
                  .map((t) => DropdownMenuItem(value: t, child: Text(t, overflow: TextOverflow.ellipsis)))
                  .toList(),
              onChanged: (val) {
                if (val != null) setState(() => item.type = val);
              },
            ),
          ),
          const SizedBox(width: 8),
          // Model / serial number (~50%)
          Expanded(
            flex: 50,
            child: TextFormField(
              controller: item.modelController,
              style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
              decoration: _inputDeco('Model / Serial no.', Icons.tag_rounded),
            ),
          ),
          // Remove button
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            icon: const Icon(Icons.remove_circle_outline_rounded, size: 20, color: Color(0xFFDC2626)),
            onPressed: () => _removeBelongingItem(index),
          ),
        ],
      ),
    );
  }

  /// Serializes declared assets into a human-readable string for the API's
  /// `belongings` field, e.g. "Laptop (SN: DL-9F2), Toolkit".
  String _belongingsAsString() {
    final parts = <String>[];
    for (final item in _belongingItems) {
      final type = item.type.trim();
      if (type.isEmpty) continue;
      final model = item.modelController.text.trim();
      parts.add(model.isEmpty ? type : '$type (SN: $model)');
    }
    return parts.join(', ');
  }

  /// Structured list for the API's `belongingsItems`, mirroring the web schema.
  List<Map<String, String>> _belongingsAsItems() {
    final items = <Map<String, String>>[];
    for (final item in _belongingItems) {
      final type = item.type.trim();
      if (type.isEmpty) continue;
      items.add({'itemType': type, 'modelNumber': item.modelController.text.trim()});
    }
    return items;
  }

  // ── NDA (read from DB) + acceptance + signature ──

  String get _ndaTitle => (_ndaConfig?['title'] ?? 'Non-Disclosure & Safety Agreement').toString();
  String get _ndaVersion => (_ndaConfig?['version'] ?? '').toString();
  String get _ndaContent => (_ndaConfig?['content'] ?? _ndaConfig?['text'] ?? '').toString();

  Widget _buildNdaSection() {
    final versionLabel = _ndaVersion.isNotEmpty ? ' ($_ndaVersion)' : '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Document card — tap to open & read the full agreement served from DB.
        InkWell(
          onTap: _openNdaReader,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              children: [
                const Icon(Icons.description_outlined, size: 18, color: Color(0xFF0284C7)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$_ndaTitle$versionLabel',
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        _ndaOpened ? 'Document read' : 'Tap to read the full agreement',
                        style: TextStyle(
                          fontSize: 11,
                          color: _ndaOpened ? const Color(0xFF16A34A) : const Color(0xFF64748B),
                          fontWeight: _ndaOpened ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.open_in_full_rounded, size: 15, color: Color(0xFF64748B)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),

        // Explicit accept — the ONLY thing that marks the NDA as accepted.
        // Enabled only after the visitor has opened/read the document.
        Opacity(
          opacity: _ndaOpened ? 1.0 : 0.5,
          child: InkWell(
            onTap: _ndaOpened
                ? () => setState(() {
                      _ndaAccepted = !_ndaAccepted;
                      if (!_ndaAccepted) {
                        // Withdrawing acceptance invalidates any captured signature.
                        _signatureDataUrl = null;
                      }
                    })
                : null,
            borderRadius: BorderRadius.circular(10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Checkbox(
                  value: _ndaAccepted,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  activeColor: const Color(0xFF16A34A),
                  onChanged: _ndaOpened
                      ? (v) => setState(() {
                            _ndaAccepted = v ?? false;
                            if (!_ndaAccepted) _signatureDataUrl = null;
                          })
                      : null,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      _ndaOpened
                          ? 'I have read and accept the $_ndaTitle$versionLabel.'
                          : 'Open and read the agreement above to enable acceptance.',
                      style: const TextStyle(fontSize: 11.5, color: Color(0xFF334155), height: 1.3),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Signature only after explicit acceptance.
        if (_ndaAccepted) ...[
          const SizedBox(height: 10),
          const Text('SIGNATURE', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
          const SizedBox(height: 6),
          _buildSignaturePad(),
        ],
      ],
    );
  }

  /// Opens the full NDA document (served from DB) in a scrollable reader.
  /// Marks the document as "opened/read" so acceptance can be enabled.
  void _openNdaReader() {
    setState(() => _ndaOpened = true);
    final content = _ndaContent.trim();
    final imageUrl = (_ndaConfig?['imageUrl'] ?? '').toString().trim();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        // SafeArea keeps the accept button above the system navigation bar.
        return SafeArea(
          top: false,
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.8,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 8, 8),
                  child: Row(
                    children: [
                      const Icon(Icons.description_rounded, color: Color(0xFF0284C7), size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _ndaVersion.isNotEmpty ? '$_ndaTitle ($_ndaVersion)' : _ndaTitle,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                        onPressed: () => Navigator.of(ctx).pop(),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: Color(0xFFE2E8F0)),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (imageUrl.isNotEmpty) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.network(
                              AppUi.absoluteUrl(imageUrl) ?? imageUrl,
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        Text(
                          content.isNotEmpty
                              ? content
                              : 'The agreement document is currently unavailable. Please ask reception for a copy before signing.',
                          style: const TextStyle(fontSize: 12.5, color: Color(0xFF334155), height: 1.5),
                        ),
                      ],
                    ),
                  ),
                ),
                const Divider(height: 1, color: Color(0xFFE2E8F0)),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF16A34A),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: () {
                        setState(() => _ndaAccepted = true);
                        Navigator.of(ctx).pop();
                      },
                      child: const Text('I HAVE READ & ACCEPT', style: TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ── Signature pad ──

  Widget _buildSignaturePad() {
    final hasStrokes = _signatureStrokes.any((s) => s.isNotEmpty);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RepaintBoundary(
          key: _signatureBoundaryKey,
          child: Container(
            height: 170,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: _signatureDataUrl != null ? const Color(0xFF16A34A) : const Color(0xFFCBD5E1),
                width: _signatureDataUrl != null ? 1.5 : 1.0,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              // Use raw pointer events (Listener) instead of GestureDetector's
              // pan gestures. Pointer events don't compete in the gesture arena,
              // so the surrounding scrollable form can't "steal" the drag — this
              // is what made signing feel unresponsive. We convert the global
              // pointer position to the pad's local coordinates ourselves.
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) {
                  final local = _toSignatureLocal(e.position);
                  if (local == null) return;
                  setState(() {
                    _signing = true;
                    _signatureDataUrl = null; // editing invalidates any prior capture
                    _signatureStrokes.add([local]);
                  });
                },
                onPointerUp: (_) => setState(() => _signing = false),
                onPointerCancel: (_) => setState(() => _signing = false),
                onPointerMove: (e) {
                  final local = _toSignatureLocal(e.position);
                  if (local == null) return;
                  setState(() {
                    if (_signatureStrokes.isEmpty) _signatureStrokes.add(<Offset>[]);
                    _signatureStrokes.last.add(local);
                  });
                },
                // Claims drags on the pad so the parent list never wins the gesture arena.
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragUpdate: (_) {},
                  onHorizontalDragUpdate: (_) {},
                  child: CustomPaint(
                  painter: _SignaturePainter(_signatureStrokes),
                  child: hasStrokes
                      ? const SizedBox.expand()
                      : const Center(
                          child: Text(
                            'Sign here with your finger',
                            style: TextStyle(fontSize: 12.5, color: Color(0xFFCBD5E1)),
                          ),
                        ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            if (_signatureDataUrl != null)
              const Row(
                children: [
                  Icon(Icons.check_circle_rounded, size: 15, color: Color(0xFF16A34A)),
                  SizedBox(width: 4),
                  Text('Signature captured', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF16A34A))),
                ],
              )
            else
              const Text('Optional — speeds up gate approval', style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
            const Spacer(),
            if (hasStrokes)
              TextButton.icon(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: _clearSignature,
                icon: const Icon(Icons.refresh_rounded, size: 15, color: Color(0xFF64748B)),
                label: const Text('Clear', style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
              ),
          ],
        ),
      ],
    );
  }

  /// Converts a global pointer position to the signature pad's local coordinate
  /// space, clamped to the pad bounds. Returns null if the box isn't laid out yet.
  Offset? _toSignatureLocal(Offset globalPos) {
    final box = _signatureBoundaryKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final local = box.globalToLocal(globalPos);
    final size = box.size;
    // Ignore points outside the pad (e.g. finger slid past the edge).
    if (local.dx < 0 || local.dy < 0 || local.dx > size.width || local.dy > size.height) {
      return null;
    }
    return local;
  }

  void _clearSignature() {
    setState(() {
      _signatureStrokes.clear();
      _signatureDataUrl = null;
    });
  }

  /// Rasterizes the signature strokes to a PNG data URL. Returns null if empty.
  Future<String?> _captureSignatureDataUrl() async {
    if (!_signatureStrokes.any((s) => s.isNotEmpty)) return null;
    try {
      final boundary = _signatureBoundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return null;
      final image = await boundary.toImage(pixelRatio: 2.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return null;
      final pngBytes = byteData.buffer.asUint8List();
      final b64 = await encodeBase64Async(pngBytes);
      return 'data:image/png;base64,$b64';
    } catch (e) {
      debugPrint('[Kiosk] signature capture error: $e');
      return null;
    }
  }

  /// Compact, full-width inline notice shown BELOW the phone/email row so it
  /// never distorts the two-column layout. Single tight line while checking;
  /// two tight lines when a duplicate is found (headline + name · org).
  Widget _buildDuplicatePhoneBanner() {
    if (_isCheckingPhone) {
      return const Padding(
        padding: EdgeInsets.only(top: 6),
        child: Row(
          children: [
            SizedBox(width: 11, height: 11, child: CircularProgressIndicator(strokeWidth: 1.6, color: Color(0xFF64748B))),
            SizedBox(width: 6),
            Text('Checking directory…', style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
          ],
        ),
      );
    }

    final match = _existingVisitorMatch;
    if (match == null) return const SizedBox.shrink();

    final name = (match['visitorName'] ?? match['name'] ?? 'Registered Guest').toString();
    final org = (match['organization'] ?? match['company'] ?? '').toString();
    final isWatchlisted = match['isWatchlisted'] == true || match['blacklisted'] == true;

    final Color fg = isWatchlisted ? const Color(0xFF991B1B) : const Color(0xFF9A3412);
    final Color bg = isWatchlisted ? const Color(0xFFFEF2F2) : const Color(0xFFFFF7ED);
    final Color border = isWatchlisted ? const Color(0xFFFECACA) : const Color(0xFFFED7AA);
    final subtitle = org.isNotEmpty ? '$name · $org' : name;

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: border),
        ),
        child: Row(
          children: [
            Icon(isWatchlisted ? Icons.gpp_bad_rounded : Icons.error_outline_rounded, size: 15, color: fg),
            const SizedBox(width: 6),
            Expanded(
              child: RichText(
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                text: TextSpan(
                  style: TextStyle(fontSize: 11, color: fg, height: 1.25),
                  children: [
                    TextSpan(
                      text: isWatchlisted ? 'Already registered · watchlisted — ' : 'Already registered — ',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    TextSpan(text: subtitle),
                  ],
                ),
              ),
            ),
            if (!isWatchlisted)
              TextButton.icon(
                onPressed: _isSubmitting ? null : () => _continueWithProfile(match),
                style: TextButton.styleFrom(
                  foregroundColor: fg,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 36),
                ),
                icon: const Icon(Icons.camera_alt_rounded, size: 16),
                label: const Text('Take photo', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
              ),
          ],
        ),
      ),
    );
  }

  // ── Field validators (shared across the walk-in form) ──

  String? _validateName(String? v) {
    final s = (v ?? '').trim();
    if (s.isEmpty) return 'Full name is required';
    if (s.length < 3) return 'Enter the full name';
    if (!RegExp(r"^[A-Za-z][A-Za-z .'-]*$").hasMatch(s)) return 'Letters, spaces & . - only';
    return null;
  }

  String? _validatePhone(String? v) {
    final digits = (v ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return 'Mobile number is required';
    if (digits.length != 10) return 'Enter a 10-digit mobile number';
    if (!RegExp(r'^[6-9]\d{9}$').hasMatch(digits)) return 'Must start with 6, 7, 8 or 9';
    return null;
  }

  String? _validateEmail(String? v) {
    final s = (v ?? '').trim();
    if (s.isEmpty) return null; // optional
    if (!RegExp(r'^[\w.+-]+@[\w-]+\.[\w.-]+$').hasMatch(s)) return 'Enter a valid email';
    return null;
  }

  String? _validateOrg(String? v) {
    final s = (v ?? '').trim();
    if (s.isEmpty) return 'Company / organization is required';
    if (s.length < 2) return 'Enter a valid organization';
    if (s.length > 100) return 'Max 100 characters';
    return null;
  }

  String? _validatePurpose(String? v) {
    final s = (v ?? '').trim();
    if (s.isEmpty) return 'Purpose is required';
    if (s.length < 3) return 'Describe the purpose';
    return null;
  }

  String? _validateVehicle(String? v) {
    final s = (v ?? '').trim();
    if (s.isEmpty) return null; // optional
    if (!RegExp(r'^[A-Za-z0-9 -]{4,15}$').hasMatch(s)) return 'Invalid vehicle number';
    return null;
  }

  Future<void> _submitWalkIn() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedHostName == null || _selectedHostName!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select the employee host you are visiting.')),
      );
      return;
    }

    final phone = _phoneController.text.trim();
    final name = _nameController.text.trim();

    if (!_lockProfileFields && _face == null) {
      if (!await _captureFace() || !mounted) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('A verified face photo is required to register a walk-in.')),
          );
        }
        return;
      }
    }
    final face = _face;
    final photoBase64 = face?.base64 ?? widget.initialPhotoBase64;
    final photoMime = face != null ? 'image/jpeg' : widget.initialPhotoMime;

    setState(() => _isSubmitting = true);
    final vms = context.read<VmsProvider>();

    try {
    // NDA is accepted ONLY if the visitor explicitly ticked acceptance after
    // opening the document. Signature is captured only when accepted.
    final ndaAccepted = _ndaAccepted;
    final signatureDataUrl = ndaAccepted
        ? (_signatureDataUrl ?? await _captureSignatureDataUrl())
        : null;
    if (!mounted) return;
    final ndaVersion = _ndaVersion.isNotEmpty ? _ndaVersion : null;
    final belongingsStr = _belongingsAsString();
    final belongingsItems = _belongingsAsItems();

    // Resolve the visitor identity BEFORE recording an arrival, so we never log
    // a visit that is orphaned from any visitor record, and never silently
    // create a duplicate profile for a phone number that already exists.
    String? visitorId = widget.initialVisitorId;
    bool reusedExisting = false;
    Map<String, dynamic>? lookupMatch;

    // The face matched a registered visitor and the operator chose that profile.
    final faceMatch = face?.existingVisitor;
    if ((visitorId == null || visitorId.isEmpty) && faceMatch != null) {
      visitorId = faceMatch['_id']?.toString();
      reusedExisting = visitorId != null && visitorId.isNotEmpty;
    }

    if (visitorId == null || visitorId.isEmpty) {
      // If the phone already belongs to a registered visitor, reuse it. The
      // server lookup covers the whole directory and skips deleted profiles.
      final lookup = await vms.lookupVisitorByContact(phone: phone);
      if (!mounted) return;
      final existing = lookup['exists'] == true && lookup['visitor'] is Map
          ? Map<String, dynamic>.from(lookup['visitor'] as Map)
          : null;
      lookupMatch = existing;
      // The lookup only carries a photo, which is not proof of a face template:
      // ask the full profile whether an embedding really exists.
      var hasFace = VmsProvider.visitorHasFace(existing);
      if (existing != null && face != null && hasFace) {
        final full = await vms.fetchVisitorProfile((existing['_id'] ?? existing['id']).toString());
        if (!mounted) return;
        final emb = full?['embedding_arcface'];
        if (full != null) hasFace = emb is List && emb.isNotEmpty;
      }
      // If that visitor already has a face on file, don't adopt the identity on
      // the phone number alone: POST /visitors below compares the faces and
      // answers "same person" (reusable) or an identity conflict.
      if (existing != null && (face == null || !hasFace)) {
        visitorId = (existing['_id'] ?? existing['id'])?.toString();
        reusedExisting = visitorId != null && visitorId.isNotEmpty;
        // Returning visitor without an enrolled face: enroll the fresh photo.
        // Best effort — the arrival still proceeds if this fails.
        if (reusedExisting && face != null) {
          final enrolled = await vms.enrollVisitorFace(existing, face.bytes);
          if (!mounted) return;
          if (enrolled['success'] != true) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('Arrival will be logged, but the face was not saved: '
                  '${enrolled['error'] ?? 'try again from the visitor profile'}. Face entry won\'t work until it is.'),
              backgroundColor: const Color(0xFFD97706),
            ));
          }
        }
      }
    }

    if (visitorId == null || visitorId.isEmpty) {
      final regResult = await vms.registerVisitorProfile(
        visitorName: name,
        visitorMobile: phone,
        visitorEmail: _emailController.text.trim(),
        organization: _orgController.text.trim(),
        visitorCategory: _category,
        purpose: _purposeController.text.trim(),
        hostEmployeeId: _selectedHostId,
        hostEmployeeName: _selectedHostName,
        photoBase64: photoBase64,
        photoMime: photoMime,
        signatureData: signatureDataUrl,
        ndaAccepted: ndaAccepted,
        ndaVersion: ndaVersion,
      );

      if (regResult['success'] == true) {
        visitorId = regResult['visitorId']?.toString();
      } else if (regResult['isDuplicate'] == true) {
        // Same phone/email as an existing visitor: log the arrival on that record.
        // A name, photo or face match is a different record: stop and explain.
        // Some 409s (e.g. the unique-contact index) carry no record; the lookup above found it.
        final existing = regResult['existingVisitor'] ?? lookupMatch;
        if (VmsProvider.isReusableDuplicate(regResult) && existing is Map) {
          visitorId = (existing['_id'] ?? existing['id'])?.toString();
        }
        reusedExisting = visitorId != null && visitorId.isNotEmpty;

        if (!reusedExisting) {
          // Stop rather than create a decoupled arrival.
          if (!mounted) return;
          setState(() => _isSubmitting = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(regResult['error']?.toString() ??
                  'A visitor with this phone number already exists. Please search the directory.'),
              backgroundColor: const Color(0xFFE11D48),
            ),
          );
          return;
        }
      } else {
        // Profile registration failed for another reason — abort so we don't
        // log an arrival with no registration behind it.
        if (!mounted) return;
        setState(() => _isSubmitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(regResult['error']?.toString() ?? 'Visitor registration failed. Please try again.'),
            backgroundColor: const Color(0xFFE11D48),
          ),
        );
        return;
      }
    }

    if (visitorId == null || visitorId.isEmpty) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not establish a visitor record. Arrival not logged.'),
          backgroundColor: Color(0xFFE11D48),
        ),
      );
      return;
    }

    final arrivalResult = await vms.registerGateArrival(
      visitorId: visitorId,
      visitorName: name,
      visitorMobile: phone,
      visitorEmail: _emailController.text.trim(),
      organization: _orgController.text.trim(),
      visitorCategory: _category,
      hostEmployeeId: _selectedHostId,
      hostEmployeeName: _selectedHostName,
      hostDepartment: _selectedHostDept,
      purpose: _purposeController.text.trim(),
      vehicleNumber: _vehicleController.text.trim(),
      belongings: belongingsStr,
      belongingsItems: belongingsItems,
      signatureData: signatureDataUrl,
      ndaAccepted: ndaAccepted,
      ndaVersion: ndaVersion,
      lunchPreference: _lunchPreference,
      durationHours: _durationHours,
      photoBase64: photoBase64,
      photoMime: photoMime,
      isWalkin: true,
    );

    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (arrivalResult['success'] == true) {
      Navigator.of(context).pop();
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: Color(0xFF16A34A))),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.check_circle_rounded, color: Color(0xFF16A34A), size: 50),
              const SizedBox(height: 12),
              Text(reusedExisting ? 'Walk-In Logged!' : 'Walk-In Registered!', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
              const SizedBox(height: 6),
              Text(
                reusedExisting
                    ? 'Existing visitor matched. Host $_selectedHostName has been alerted for arrival & entry approval.'
                    : 'Host $_selectedHostName has been alerted for arrival & entry approval.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Done'),
              ),
            ],
          ),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(arrivalResult['error']?.toString() ?? 'Registration failed.'),
          backgroundColor: const Color(0xFFE11D48),
        ),
      );
    }
    } catch (e) {
      // Any unexpected failure must surface an error, not hang on "Submitting…".
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not submit: ${_friendlySubmitError(e)}'),
            backgroundColor: const Color(0xFFE11D48),
          ),
        );
      }
    } finally {
      // Safety net: the button must NEVER get stuck on "Submitting…".
      if (mounted && _isSubmitting) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  String _friendlySubmitError(Object e) {
    final s = e.toString();
    if (s.contains('entity too large') || s.contains('413') || s.contains('PayloadTooLarge')) {
      return 'the captured photo is too large. Please retake and try again.';
    }
    return 'please check your connection and try again.';
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        height: MediaQuery.of(context).size.height * 0.90,
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(color: const Color(0xFFF0F9FF), borderRadius: BorderRadius.circular(8)),
                  child: const Icon(Icons.person_add_alt_1_rounded, color: Color(0xFF0284C7), size: 20),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Walk-In Visitor Registration', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                      if (widget.initialName != null && widget.initialName!.isNotEmpty)
                        const Text('Pre-filled from Recognized Face Profile', style: TextStyle(fontSize: 11, color: Color(0xFF0284C7), fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const Divider(color: Color(0xFFE2E8F0), height: 16),

            // New walk-ins: guided, quality-checked face capture.
            if (!_lockProfileFields) ...[
              VisitorFaceTile(
                bytes: _face?.bytes,
                required: true,
                busy: _isSubmitting,
                onCapture: _isSubmitting ? null : _captureFace,
              ),
              if (_face?.existingVisitor != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Matched registered visitor ${_face!.existingVisitor!['visitorName']}. This arrival will be logged on that profile.',
                    style: const TextStyle(fontSize: 11.5, color: Color(0xFF4338CA), fontWeight: FontWeight.w600),
                  ),
                ),
              const SizedBox(height: 12),
            ]
            // Biometric Face Photo Attachment Banner (recognized visitor)
            else if (widget.initialPhotoBase64 != null && widget.initialPhotoBase64!.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF0FDF4),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFBBF7D0)),
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 42,
                        height: 42,
                        child: Image.memory(
                          base64Decode(widget.initialPhotoBase64!),
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Icon(Icons.face_rounded, color: Color(0xFF16A34A)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('Biometric Face Photo Attached', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF166534))),
                          Text('Captured at Kiosk · Auto-enrolled for gate access', style: TextStyle(fontSize: 10.5, color: Color(0xFF15803D))),
                        ],
                      ),
                    ),
                    const Icon(Icons.check_circle_rounded, color: Color(0xFF16A34A), size: 18),
                  ],
                ),
              ),
            ],

            Expanded(
              child: Form(
                key: _formKey,
                child: ListView(
                  // Frozen while a finger is on the signature pad, so the form doesn't drag under the pen.
                  physics: _signing ? const NeverScrollableScrollPhysics() : null,
                  children: [
                    // ── SECTION 1: VISITOR PROFILE ──
                    _buildSectionHeader(Icons.person_rounded, 'VISITOR DETAILS'),
                    const SizedBox(height: 8),

                    const Text('VISITOR FULL NAME *', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                    const SizedBox(height: 4),
                    TextFormField(
                      controller: _nameController,
                      readOnly: _lockProfileFields,
                      enableInteractiveSelection: !_lockProfileFields,
                      style: TextStyle(color: _lockProfileFields ? const Color(0xFF475569) : const Color(0xFF0F172A), fontSize: 13),
                      decoration: _lockProfileFields
                          ? _lockedDeco(Icons.person_outline)
                          : _inputDeco('e.g. Rahul Sharma', Icons.person_outline),
                      textCapitalization: TextCapitalization.words,
                      validator: _validateName,
                    ),
                    const SizedBox(height: 12),

                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('MOBILE NUMBER *', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                              const SizedBox(height: 4),
                              TextFormField(
                                controller: _phoneController,
                                readOnly: _lockProfileFields,
                                enableInteractiveSelection: !_lockProfileFields,
                                keyboardType: TextInputType.phone,
                                style: TextStyle(color: _lockProfileFields ? const Color(0xFF475569) : const Color(0xFF0F172A), fontSize: 13),
                                inputFormatters: [
                                  FilteringTextInputFormatter.digitsOnly,
                                  LengthLimitingTextInputFormatter(10),
                                ],
                                decoration: _lockProfileFields
                                    ? _lockedDeco(Icons.phone_outlined)
                                    // Only flag red for a duplicate when this is a NEW, editable entry.
                                    : _inputDeco('e.g. 9876543210', Icons.phone_outlined,
                                        isError: _existingVisitorMatch != null),
                                autovalidateMode: AutovalidateMode.onUserInteraction,
                                validator: _validatePhone,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('EMAIL ADDRESS', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                              const SizedBox(height: 4),
                              TextFormField(
                                controller: _emailController,
                                readOnly: _lockProfileFields,
                                enableInteractiveSelection: !_lockProfileFields,
                                keyboardType: TextInputType.emailAddress,
                                style: TextStyle(color: _lockProfileFields ? const Color(0xFF475569) : const Color(0xFF0F172A), fontSize: 13),
                                decoration: _lockProfileFields
                                    ? _lockedDeco(Icons.alternate_email_rounded)
                                    : _inputDeco('e.g. guest@company.com', Icons.alternate_email_rounded,
                                        isError: _existingEmailMatch != null),
                                autovalidateMode: AutovalidateMode.onUserInteraction,
                                validator: _validateEmail,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),

                    // Full-width duplicate notices — sit below the row so they never
                    // distort the two-column phone/email layout. Suppressed for a
                    // recognized visitor (their contact matching an existing record
                    // is expected, not an error to flag in red).
                    if (!_lockProfileFields) ...[
                      _buildDuplicatePhoneBanner(),
                      _buildDuplicateEmailBanner(),
                    ],

                    const SizedBox(height: 12),

                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('COMPANY / ORGANIZATION *', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                              const SizedBox(height: 4),
                              _lockProfileFields
                                  ? TextFormField(
                                      controller: _orgController,
                                      readOnly: true,
                                      enableInteractiveSelection: false,
                                      style: const TextStyle(color: Color(0xFF475569), fontSize: 13),
                                      decoration: _lockedDeco(Icons.business_outlined),
                                    )
                                  : _buildOrgAutocomplete(),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('VISITOR CATEGORY *', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                              const SizedBox(height: 4),
                              DropdownButtonFormField<String>(
                                initialValue: _category,
                                isExpanded: true,
                                style: TextStyle(color: _lockProfileFields ? const Color(0xFF475569) : const Color(0xFF0F172A), fontSize: 12.5),
                                decoration: _lockProfileFields
                                    ? _lockedDeco(Icons.category_outlined, showLock: false)
                                    : _inputDeco('', Icons.category_outlined),
                                items: _categories
                                    .map((c) => DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis)))
                                    .toList(),
                                // Disable changing category for a server-owned profile.
                                onChanged: _lockProfileFields
                                    ? null
                                    : (val) {
                                        if (val != null) setState(() => _category = val);
                                      },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // ── SECTION 2: VISIT & HOST DETAILS ──
                    _buildSectionHeader(Icons.meeting_room_rounded, 'VISIT & HOST DETAILS'),
                    const SizedBox(height: 8),

                    // SEARCHABLE HOST SELECTOR
                    const Text('PERSON TO VISIT (HOST EMPLOYEE) *', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                    const SizedBox(height: 4),
                    GestureDetector(
                      onTap: _openSearchableHostPicker,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: _selectedHostName != null ? const Color(0xFF0284C7) : const Color(0xFFCBD5E1), width: 1.2),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.badge_outlined, color: _selectedHostName != null ? const Color(0xFF0284C7) : const Color(0xFF64748B), size: 18),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _selectedHostName != null
                                  ? Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          _selectedHostName!,
                                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                                        ),
                                        if (_selectedHostDept != null && _selectedHostDept!.isNotEmpty)
                                          Text(
                                            _selectedHostDept!,
                                            style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                          ),
                                      ],
                                    )
                                  : const Text(
                                      'Search & Select Host Employee...',
                                      style: TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
                                    ),
                            ),
                            const Icon(Icons.search_rounded, color: Color(0xFF64748B), size: 18),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    const Text('PURPOSE OF VISIT *', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                    const SizedBox(height: 4),
                    TextFormField(
                      controller: _purposeController,
                      style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
                      decoration: _inputDeco('e.g. Business Meeting', Icons.assignment_outlined),
                      validator: _validatePurpose,
                    ),
                    const SizedBox(height: 6),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: _commonPurposes.map((p) {
                          final isSelected = _purposeController.text == p;
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(p, style: TextStyle(fontSize: 11, color: isSelected ? Colors.white : const Color(0xFF475569))),
                              selected: isSelected,
                              selectedColor: const Color(0xFF0284C7),
                              backgroundColor: const Color(0xFFF1F5F9),
                              onSelected: (_) => setState(() => _purposeController.text = p),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Expected Duration Chips
                    const Text('EXPECTED DURATION', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        _buildDurationChip(1.0, '1 Hour'),
                        const SizedBox(width: 8),
                        _buildDurationChip(2.0, '2 Hours'),
                        const SizedBox(width: 8),
                        _buildDurationChip(4.0, '4 Hours'),
                        const SizedBox(width: 8),
                        _buildDurationChip(8.0, 'Full Day'),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // ── SECTION 3: SECURITY & MATERIALS LOG ──
                    _buildSectionHeader(Icons.security_rounded, 'SECURITY & ASSETS LOG'),
                    const SizedBox(height: 8),

                    const Text('VEHICLE REG NUMBER', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                    const SizedBox(height: 4),
                    TextFormField(
                      controller: _vehicleController,
                      style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
                      decoration: _inputDeco('e.g. DL 01 AB 1234', Icons.directions_car_outlined),
                      textCapitalization: TextCapitalization.characters,
                      autovalidateMode: AutovalidateMode.onUserInteraction,
                      validator: _validateVehicle,
                    ),
                    const SizedBox(height: 14),

                    // ── Structured assets / belongings list ──
                    Row(
                      children: [
                        const Text('ASSETS / BELONGINGS CARRIED', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                        const Spacer(),
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            minimumSize: const Size(0, 30),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: _addBelongingItem,
                          icon: const Icon(Icons.add_circle_outline_rounded, size: 16, color: Color(0xFF0284C7)),
                          label: const Text('Add item', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF0284C7))),
                        ),
                      ],
                    ),
                    if (_belongingItems.isEmpty)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: const Text(
                          'No assets declared. Tap "Add item" to log a laptop, toolkit, etc. with its model / serial number.',
                          style: TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8)),
                        ),
                      )
                    else
                      Column(
                        children: [
                          for (int i = 0; i < _belongingItems.length; i++) _buildBelongingRow(i),
                        ],
                      ),
                    const SizedBox(height: 12),

                    // Lunch Preference Chips
                    const Text('LUNCH / REFRESHMENT PREFERENCE', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        _buildLunchChip('none', 'None'),
                        const SizedBox(width: 8),
                        _buildLunchChip('veg', 'Veg Lunch'),
                        const SizedBox(width: 8),
                        _buildLunchChip('non-veg', 'Non-Veg'),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // ── SECTION 4: NDA / VISITOR SIGNATURE ──
                    _buildSectionHeader(Icons.draw_rounded, 'NON-DISCLOSURE AGREEMENT'),
                    const SizedBox(height: 8),
                    _buildNdaSection(),
                    const SizedBox(height: 20),

                    // Submit Button
                    SizedBox(
                      height: 48,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0284C7),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: _isSubmitting ? null : _submitWalkIn,
                        icon: _isSubmitting
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.check_circle_rounded, size: 20),
                        label: Text(
                          _isSubmitting ? 'Submitting...' : 'SUBMIT ARRIVAL & NOTIFY HOST',
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader(IconData icon, String title) {
    return Row(
      children: [
        Icon(icon, size: 14, color: const Color(0xFF0284C7)),
        const SizedBox(width: 6),
        Text(
          title,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: Color(0xFF0284C7),
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(width: 8),
        const Expanded(child: Divider(color: Color(0xFFE2E8F0))),
      ],
    );
  }

  Widget _buildDurationChip(double hours, String label) {
    final isSelected = _durationHours == hours;
    return ChoiceChip(
      label: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: isSelected ? Colors.white : const Color(0xFF475569))),
      selected: isSelected,
      selectedColor: const Color(0xFF0284C7),
      backgroundColor: const Color(0xFFF1F5F9),
      onSelected: (_) => setState(() => _durationHours = hours),
    );
  }

  Widget _buildLunchChip(String pref, String label) {
    final isSelected = _lunchPreference == pref;
    return ChoiceChip(
      label: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: isSelected ? Colors.white : const Color(0xFF475569))),
      selected: isSelected,
      selectedColor: const Color(0xFF0284C7),
      backgroundColor: const Color(0xFFF1F5F9),
      onSelected: (_) => setState(() => _lunchPreference = pref),
    );
  }

  InputDecoration _inputDeco(String hint, IconData icon, {bool isError = false}) {
    const Color errRed = Color(0xFFDC2626);
    final Color idleBorder = isError ? errRed : const Color(0xFFCBD5E1);
    final Color focusBorder = isError ? errRed : const Color(0xFF0284C7);
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
      prefixIcon: Icon(icon, color: isError ? errRed : const Color(0xFF64748B), size: 18),
      filled: true,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      fillColor: isError ? const Color(0xFFFEF2F2) : const Color(0xFFF8FAFC),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: idleBorder)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: idleBorder, width: isError ? 1.5 : 1.0)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: focusBorder, width: 1.5)),
      errorStyle: const TextStyle(fontSize: 10.5, height: 0.9, color: errRed),
      errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: errRed, width: 1.5)),
      focusedErrorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: errRed, width: 1.5)),
    );
  }
}

/// A single declared asset/belonging row (type + model/serial number).
class _BelongingItem {
  String type;
  final TextEditingController modelController;

  _BelongingItem({required this.type, String model = ''})
      : modelController = TextEditingController(text: model);

  void dispose() => modelController.dispose();
}

/// Paints freehand signature strokes onto the signature pad.
class _SignaturePainter extends CustomPainter {
  final List<List<Offset>> strokes;
  _SignaturePainter(this.strokes);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF0F172A)
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    for (final stroke in strokes) {
      if (stroke.length < 2) {
        if (stroke.length == 1) {
          canvas.drawPoints(ui.PointMode.points, stroke, paint);
        }
        continue;
      }
      final path = Path()..moveTo(stroke.first.dx, stroke.first.dy);
      for (int i = 1; i < stroke.length; i++) {
        path.lineTo(stroke[i].dx, stroke[i].dy);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SignaturePainter oldDelegate) => true;
}

// ─────────────────────────────────────────────────────────────
// SEARCHABLE HOST PICKER MODAL (Searches all 600+ employees)
// ─────────────────────────────────────────────────────────────
class _SearchableHostPickerModal extends StatefulWidget {
  final List<EmployeeModel> employees;
  final ValueChanged<EmployeeModel> onSelected;

  const _SearchableHostPickerModal({
    required this.employees,
    required this.onSelected,
  });

  @override
  State<_SearchableHostPickerModal> createState() => _SearchableHostPickerModalState();
}

class _SearchableHostPickerModalState extends State<_SearchableHostPickerModal> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _filter = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _filter.trim().toLowerCase();
    final filtered = query.isEmpty
        ? widget.employees
        : widget.employees.where((e) {
            final nameMatch = e.name.toLowerCase().contains(query);
            final codeMatch = e.employeeCode.toLowerCase().contains(query);
            final deptMatch = e.department.toLowerCase().contains(query);
            final desigMatch = e.designation.toLowerCase().contains(query);
            return nameMatch || codeMatch || deptMatch || desigMatch;
          }).toList();

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        height: MediaQuery.of(context).size.height * 0.75,
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.people_alt_rounded, color: Color(0xFF4F46E5), size: 20),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('Select Host Employee', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                ),
                Text('${widget.employees.length} Staff', style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
                const SizedBox(width: 6),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // Live Search Bar — do NOT autofocus so the long staff list is
            // visible/scrollable first; the keyboard appears when the field is tapped.
            TextField(
              controller: _searchCtrl,
              autofocus: false,
              style: const TextStyle(fontSize: 13, color: Color(0xFF0F172A)),
              decoration: InputDecoration(
                hintText: 'Search by name, code (e.g. 151), or department...',
                hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                prefixIcon: const Icon(Icons.search_rounded, size: 18, color: Color(0xFF64748B)),
                suffixIcon: _filter.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_rounded, size: 16),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _filter = '');
                        },
                      )
                    : null,
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF4F46E5), width: 1.5)),
              ),
              onChanged: (v) => setState(() => _filter = v),
            ),
            const SizedBox(height: 10),

            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.search_off_rounded, size: 36, color: Color(0xFF94A3B8)),
                          const SizedBox(height: 8),
                          Text('No employees found matching "$_filter"', style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
                        ],
                      ),
                    )
                  : ListView.separated(
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => const Divider(color: Color(0xFFF1F5F9), height: 1),
                      itemBuilder: (ctx, idx) {
                        final emp = filtered[idx];
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          leading: CircleAvatar(
                            backgroundColor: const Color(0xFFEEF2FF),
                            child: Text(
                              emp.name.isNotEmpty ? emp.name[0].toUpperCase() : 'E',
                              style: const TextStyle(color: Color(0xFF4F46E5), fontWeight: FontWeight.w700, fontSize: 13),
                            ),
                          ),
                          title: Text(emp.name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF0F172A))),
                          subtitle: Text(
                            '${emp.designation} · ${emp.department}',
                            style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                          ),
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(4)),
                            child: Text(emp.employeeCode, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF475569))),
                          ),
                          onTap: () {
                            widget.onSelected(emp);
                            Navigator.of(context).pop();
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────
// KIOSK SHEET 4: VISITOR DEPARTURE / CHECK-OUT (AI FACE + PASS CODE)
// ─────────────────────────────────────────────────────────────
class _KioskCheckOutSheet extends StatefulWidget {
  const _KioskCheckOutSheet();

  @override
  State<_KioskCheckOutSheet> createState() => _KioskCheckOutSheetState();
}

class _KioskCheckOutSheetState extends State<_KioskCheckOutSheet> with WidgetsBindingObserver {
  int _tabIndex = 0; // 0 = AI Face Exit, 1 = Pass Code / Phone

  // Camera & Face Detection
  final KioskPerfProfile _perf = detectKioskPerfProfile();
  CameraController? _cameraController;
  List<CameraDescription> _cameras = [];
  int _cameraIndex = -1;
  bool _isCameraInitialized = false;
  String? _cameraError;
  bool _isStreaming = false;
  bool _detectingFrame = false;
  DateTime _lastDetectionAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _cooldownUntil = DateTime.fromMillisecondsSinceEpoch(0);
  bool _isProcessing = false;
  _FaceQualityState _faceQuality = _FaceQualityState.idle;
  String? _statusText;

  late final FaceDetector _faceDetector = FaceDetector(
    options: FaceDetectorOptions(
      enableLandmarks: false,
      enableContours: false,
      enableClassification: false,
      enableTracking: false,
      performanceMode: FaceDetectorMode.fast,
      minFaceSize: _perf.minFaceSize,
    ),
  );

  // Resolved Visitor & Visit
  Map<String, dynamic>? _matchedPerson;
  VmsVisitModel? _matchedVisit;
  String? _statusNotice;

  // Pass Code Mode
  final TextEditingController _codeController = TextEditingController();
  bool _isPassSearching = false;
  String? _passErrorMessage;
  Map<String, dynamic>? _resolvedPassResult;

  bool _disposed = false;
  Future<void>? _cameraStarting;
  bool _releasedForLifecycle = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initCamera();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed) return;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      // Release the camera in background (the OS revokes it anyway) and stop
      // ML Kit work; recreate on resume.
      if (_cameraController != null) {
        _releasedForLifecycle = true;
        _releaseCamera();
      }
    } else if (state == AppLifecycleState.resumed && _releasedForLifecycle) {
      _releasedForLifecycle = false;
      if (_cameras.isNotEmpty && _cameraIndex >= 0) _startCamera(_cameras[_cameraIndex]);
    }
  }

  Future<void> _initCamera() async {
    try {
      _cameras = await availableCameras();
      if (!mounted) return;
      if (_cameras.isEmpty) {
        setState(() => _cameraError = 'No cameras available on this device.');
        return;
      }
      _cameraIndex = _cameras.indexWhere((c) => c.lensDirection == CameraLensDirection.front);
      if (_cameraIndex < 0) _cameraIndex = 0;
      await _startCamera(_cameras[_cameraIndex]);
    } catch (e) {
      if (!mounted) return;
      setState(() => _cameraError = 'Camera initialization failed: $e');
    }
  }

  /// Detach the controller from the tree before disposing it, so a rebuild
  /// can never render CameraPreview on a disposed controller.
  Future<void> _releaseCamera() async {
    final old = _cameraController;
    if (old == null) return;
    _cameraController = null;
    _isStreaming = false;
    if (mounted && !_disposed) setState(() => _isCameraInitialized = false);
    try {
      if (old.value.isStreamingImages) await old.stopImageStream();
    } catch (_) {}
    try {
      await old.dispose();
    } catch (_) {}
  }

  /// Single-flight camera start.
  Future<void> _startCamera(CameraDescription camera) {
    if (_disposed) return Future.value();
    return _cameraStarting ??= _doStartCamera(camera).whenComplete(() => _cameraStarting = null);
  }

  Future<void> _doStartCamera(CameraDescription camera) async {
    await _releaseCamera();
    if (!mounted || _disposed) return;
    final controller = CameraController(
      camera,
      _perf.cameraResolution,
      enableAudio: false,
      imageFormatGroup:
          Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888,
    );

    try {
      await controller.initialize();
      if (!mounted || _disposed) {
        await controller.dispose();
        return;
      }
      _cameraController = controller;
      setState(() {
        _isCameraInitialized = true;
        _cameraError = null;
        _statusText = 'Align your face for departure exit';
      });
      _startPeriodicScan();
    } catch (e) {
      try {
        await controller.dispose();
      } catch (_) {}
      if (!mounted) return;
      setState(() => _cameraError = 'Failed to start camera: $e');
    }
  }

  void _startPeriodicScan() {
    // Continuous image stream for cheap on-device detection; server exit lookup
    // is gated behind a quality face plus cooldown (no per-frame disk writes).
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return;
    if (_isStreaming || controller.value.isStreamingImages) return;
    try {
      controller.startImageStream(_onCameraFrame);
      _isStreaming = true;
    } catch (_) {}
  }

  Future<void> _stopDetectionStream() async {
    final controller = _cameraController;
    _isStreaming = false;
    if (controller != null && controller.value.isStreamingImages) {
      try {
        await controller.stopImageStream();
      } catch (_) {}
    }
  }

  Future<void> _onCameraFrame(CameraImage image) async {
    if (_disposed ||
        !mounted ||
        _detectingFrame ||
        _isProcessing ||
        _matchedVisit != null ||
        _matchedPerson != null ||
        _tabIndex != 0) {
      return;
    }
    final now = DateTime.now();
    if (now.difference(_lastDetectionAt) < _perf.detectionThrottle) return;
    if (now.isBefore(_cooldownUntil)) return;
    _lastDetectionAt = now;

    final controller = _cameraController;
    if (controller == null) return;
    // Use the controller's real device orientation: MediaQuery can't tell
    // landscapeLeft from landscapeRight (or portrait from upside-down), which
    // flips the frame 180° and makes ML Kit find zero faces.
    final inputImage = inputImageFromCameraImage(
      image,
      controller.description,
      deviceOrientationDegreesFor(controller),
    );
    if (inputImage == null) return;

    _detectingFrame = true;
    try {
      final faces = await _faceDetector.processImage(inputImage);
      if (!mounted) return;

      if (faces.isEmpty) {
        if (_faceQuality != _FaceQualityState.noFace) {
          setState(() {
            _faceQuality = _FaceQualityState.noFace;
            _statusText = 'Align your face within the oval';
          });
        }
        return;
      }
      if (faces.length > 1) {
        if (_faceQuality != _FaceQualityState.multipleFaces) {
          setState(() {
            _faceQuality = _FaceQualityState.multipleFaces;
            _statusText = '1 person at a time in frame';
          });
        }
        return;
      }

      final face = faces.first;
      final yaw = face.headEulerAngleY ?? 0.0;
      final roll = face.headEulerAngleZ ?? 0.0;
      final pitch = face.headEulerAngleX ?? 0.0;
      final box = face.boundingBox;
      final minSide = image.width < image.height ? image.width : image.height;
      final faceFraction = box.width / minSide;

      if (yaw.abs() > 20.0 || roll.abs() > 18.0 || pitch.abs() > 25.0) {
        if (_faceQuality != _FaceQualityState.poorAlignment) {
          setState(() {
            _faceQuality = _FaceQualityState.poorAlignment;
            _statusText = 'Please face the camera directly';
          });
        }
        return;
      }
      if (faceFraction < 0.24) {
        if (_faceQuality != _FaceQualityState.tooFar) {
          setState(() {
            _faceQuality = _FaceQualityState.tooFar;
            _statusText = 'Move closer to camera';
          });
        }
        return;
      }

      if (_faceQuality != _FaceQualityState.validFace) {
        setState(() => _faceQuality = _FaceQualityState.validFace);
      }
      await _captureAndCheckExit();
    } catch (_) {
      // Ignore transient detection errors.
    } finally {
      _detectingFrame = false;
    }
  }

  Future<void> _captureAndCheckExit() async {
    if (_isProcessing || _matchedVisit != null) return;
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized || controller.value.isTakingPicture) return;

    await _stopDetectionStream();

    try {
      // Quality already validated by the streamed detection pass; grab one
      // still and identify for exit.
      setState(() {
        _isProcessing = true;
        _faceQuality = _FaceQualityState.validFace;
        _statusText = 'Identifying for gate exit...';
      });

      final xFile = await controller.takePicture().timeout(
        const Duration(seconds: 4),
        onTimeout: () => throw TimeoutException('Camera capture timeout'),
      );

      final bytes = await xFile.readAsBytes();
      final base64Image = await encodeBase64Async(bytes);

      if (!mounted) return;
      final vms = context.read<VmsProvider>();
      final result = await vms.identifyFace(frameBase64: base64Image).timeout(
        const Duration(seconds: 8),
        onTimeout: () => {'matched': false, 'error': 'Server request timeout'},
      );

      if (!mounted) return;

      final isMatched = result['matched'] == true ||
          result['matched'] == 'true' ||
          result['match'] == true ||
          (result['person_name'] != null &&
              result['person_name'].toString().isNotEmpty &&
              result['person_name'].toString().toLowerCase() != 'unknown');

      if (isMatched) {
        final employee = result['employee'] is Map ? result['employee'] as Map : null;
        final visitor = result['visitor'] is Map ? result['visitor'] as Map : null;
        final candidate = result['candidate'] is Map ? result['candidate'] as Map : null;

        final personName = result['person_name'] ??
            candidate?['name'] ??
            visitor?['visitorName'] ??
            visitor?['name'] ??
            employee?['employeeName'] ??
            employee?['name'] ??
            'Visitor';

        final matchType = result['match_type'] ??
            candidate?['type'] ??
            (employee != null ? 'employee' : 'visitor');

        final person = <String, dynamic>{
          if (employee != null) ...Map<String, dynamic>.from(employee),
          if (visitor != null) ...Map<String, dynamic>.from(visitor),
          if (candidate != null) ...Map<String, dynamic>.from(candidate),
          'person_name': personName,
          'name': personName,
          'match_type': matchType,
        };

        if (matchType == 'employee') {
          setState(() {
            _isProcessing = false;
            _matchedPerson = person;
            _statusNotice = 'Employee Recognized: Internal company employees do not require visitor exit clearance.';
          });
          return;
        }

        final visId = (person['_id'] ?? person['id'] ?? person['visitorId'])?.toString();
        final visPhone = (person['phone'] ?? person['visitorMobile'] ?? person['mobile'])?.toString();
        final activeVisit = vms.findActiveVisitForVisitor(visitorId: visId, phone: visPhone, name: personName);

        setState(() {
          _isProcessing = false;
          _matchedPerson = person;
          _matchedVisit = activeVisit;
          if (activeVisit == null || activeVisit.status != 'checked_in') {
            _statusNotice = 'Visitor is not currently checked in on premise (Status: ${activeVisit?.status ?? 'No Active Visit'}).';
          }
        });
      } else {
        setState(() {
          _isProcessing = false;
          _statusText = 'Face not recognized · Align in frame';
        });
        _cooldownUntil = DateTime.now().add(_perf.scanInterval);
        if (_tabIndex == 0) _startPeriodicScan();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _statusText = 'Align face in frame';
        });
        _cooldownUntil = DateTime.now().add(const Duration(milliseconds: 1500));
        if (_tabIndex == 0) _startPeriodicScan();
      }
    }
  }

  Future<void> _verifyPass(String code) async {
    if (code.trim().isEmpty) return;
    setState(() {
      _isPassSearching = true;
      _passErrorMessage = null;
    });

    final vms = context.read<VmsProvider>();
    final result = await vms.scanPassCode(code.trim());

    if (!mounted) return;
    setState(() => _isPassSearching = false);

    if (result['matched'] == true) {
      setState(() => _resolvedPassResult = result);
    } else {
      setState(() => _passErrorMessage = result['error']?.toString() ?? 'No active visit found.');
    }
  }

  Future<void> _confirmCheckOutVisit(String visitId, String visitorName) async {
    setState(() => _isProcessing = true);
    final vms = context.read<VmsProvider>();
    // Previously this always sent guardOverride:true, silently bypassing the
    // departure cooldown with no recorded reason. Now the cooldown applies and
    // the guard must confirm an override reason, same as every other surface.
    final res = await checkOutWithGuardOverride(
      context,
      visitorName: visitorName,
      checkOut: (reason) => vms.checkOutVisit(
        visitId,
        guardOverride: reason != null,
        guardOverrideReason: reason,
      ),
    );

    if (!mounted) return;
    setState(() => _isProcessing = false);
    if (res['overrideCancelled'] == true) return;

    if (res['success'] == true) {
      Navigator.of(context).pop();
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: Color(0xFF16A34A))),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.check_circle_rounded, color: Color(0xFF16A34A), size: 50),
              const SizedBox(height: 12),
              Text('Goodbye, $visitorName!', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
              const SizedBox(height: 6),
              const Text('Departure gate clearance recorded. Safe travels!', textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
              const SizedBox(height: 16),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white),
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Complete'),
              ),
            ],
          ),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['error']?.toString() ?? 'Check-out failed.'),
          backgroundColor: const Color(0xFFE11D48),
        ),
      );
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    final c = _cameraController;
    _cameraController = null;
    _isStreaming = false;
    // Stop the stream before closing the detector so no in-flight frame lands
    // on a closed detector.
    () async {
      try {
        if (c != null && c.value.isStreamingImages) await c.stopImageStream();
      } catch (_) {}
      try {
        await c?.dispose();
      } catch (_) {}
      await _faceDetector.close();
    }();
    _codeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        height: MediaQuery.of(context).size.height * 0.85,
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header Row
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(color: const Color(0xFFFFF1F2), borderRadius: BorderRadius.circular(8)),
                  child: const Icon(Icons.exit_to_app_rounded, color: Color(0xFFE11D48), size: 20),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text('Visitor Departure Clearance', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // Tab Selector: AI Face Exit vs Pass Code
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(10),
              ),
              padding: const EdgeInsets.all(3),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () {
                        setState(() => _tabIndex = 0);
                        _startPeriodicScan();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: _tabIndex == 0 ? Colors.white : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                          boxShadow: _tabIndex == 0
                              ? [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 4)]
                              : null,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.face_retouching_natural_rounded, size: 16, color: _tabIndex == 0 ? const Color(0xFFE11D48) : const Color(0xFF64748B)),
                            const SizedBox(width: 6),
                            Text('AI Face Exit', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: _tabIndex == 0 ? const Color(0xFF0F172A) : const Color(0xFF64748B))),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: InkWell(
                      onTap: () {
                        setState(() => _tabIndex = 1);
                        _stopDetectionStream();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: _tabIndex == 1 ? Colors.white : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                          boxShadow: _tabIndex == 1
                              ? [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 4)]
                              : null,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.pin_outlined, size: 16, color: _tabIndex == 1 ? const Color(0xFFE11D48) : const Color(0xFF64748B)),
                            const SizedBox(width: 6),
                            Text('Pass Code / Phone', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: _tabIndex == 1 ? const Color(0xFF0F172A) : const Color(0xFF64748B))),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            Expanded(
              child: _tabIndex == 0
                  ? _buildFaceExitView()
                  : _buildPassCodeExitView(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFaceExitView() {
    if (_matchedPerson != null) {
      final personName = _matchedPerson!['person_name'] ?? _matchedPerson!['name'] ?? 'Visitor';
      final isEmployee = _matchedPerson!['match_type'] == 'employee';

      if (isEmployee) {
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.badge_rounded, color: Color(0xFF4F46E5), size: 48),
              const SizedBox(height: 12),
              Text(personName, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: const Color(0xFFEEF2FF), borderRadius: BorderRadius.circular(6)),
                child: const Text('ACTIVE EMPLOYEE', style: TextStyle(color: Color(0xFF4F46E5), fontSize: 11, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(height: 14),
              const Text(
                'Internal company employees do not require visitor exit clearance. Please use staff biometric attendance.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 20),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF4F46E5), foregroundColor: Colors.white),
                onPressed: () {
                  setState(() {
                    _matchedPerson = null;
                    _matchedVisit = null;
                    _statusNotice = null;
                  });
                  _startPeriodicScan();
                },
                child: const Text('Scan Next Visitor'),
              ),
            ],
          ),
        );
      }

      if (_matchedVisit != null && _matchedVisit!.status == 'checked_in') {
        final visit = _matchedVisit!;
        final arrival = visit.actualArrival ?? visit.expectedArrival;
        final checkInStr = arrival != null
            ? DateFormat('hh:mm a').format(arrival)
            : 'Earlier today';
        final durationStr = arrival != null
            ? '${DateTime.now().difference(arrival).inHours}h ${DateTime.now().difference(arrival).inMinutes % 60}m'
            : 'Active';

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFF0FDF4),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFBBF7D0)),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 26,
                        backgroundColor: const Color(0xFFDCFCE7),
                        child: Text(
                          personName.isNotEmpty ? personName[0].toUpperCase() : 'V',
                          style: const TextStyle(color: Color(0xFF15803D), fontWeight: FontWeight.w800, fontSize: 18),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(personName, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                            const SizedBox(height: 2),
                            Text('Host: ${visit.hostEmployeeName}', style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569))),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(color: const Color(0xFF16A34A), borderRadius: BorderRadius.circular(6)),
                        child: const Text('CHECKED IN', style: TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800)),
                      ),
                    ],
                  ),
                  const Divider(color: Color(0xFFDCFCE7), height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      Column(
                        children: [
                          const Text('Entry Time', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                          const SizedBox(height: 2),
                          Text(checkInStr, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF0F172A))),
                        ],
                      ),
                      Column(
                        children: [
                          const Text('Stay Duration', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                          const SizedBox(height: 2),
                          Text(durationStr, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF15803D))),
                        ],
                      ),
                      Column(
                        children: [
                          const Text('Department', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                          const SizedBox(height: 2),
                          Text(visit.hostDepartment ?? 'Huber', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF0F172A))),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Spacer(),
            SizedBox(
              height: 48,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFE11D48),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: _isProcessing ? null : () => _confirmCheckOutVisit(visit.id, personName),
                icon: const Icon(Icons.exit_to_app_rounded, size: 20),
                label: _isProcessing
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('CONFIRM DEPARTURE & CLEAR EXIT', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
              ),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () {
                setState(() {
                  _matchedPerson = null;
                  _matchedVisit = null;
                  _statusNotice = null;
                });
                _startPeriodicScan();
              },
              child: const Text('Scan Next Visitor', style: TextStyle(color: Color(0xFF64748B))),
            ),
          ],
        );
      }

      // Visitor recognized but NOT checked in
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFFFFFBEB),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFFDE68A)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.warning_amber_rounded, color: Color(0xFFF59E0B), size: 48),
            const SizedBox(height: 12),
            Text(personName, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
            const SizedBox(height: 6),
            Text(
              _statusNotice ?? 'No active checked-in visit found for this visitor. Entry may not have been recorded or already checked out.',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12.5, color: Color(0xFF92400E)),
            ),
            const SizedBox(height: 20),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF59E0B), foregroundColor: Colors.white),
              onPressed: () {
                setState(() {
                  _matchedPerson = null;
                  _matchedVisit = null;
                  _statusNotice = null;
                });
                _startPeriodicScan();
              },
              child: const Text('Scan Again'),
            ),
          ],
        ),
      );
    }

    if (_cameraError != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.camera_front_rounded, color: Color(0xFF94A3B8), size: 44),
            const SizedBox(height: 10),
            Text(_cameraError!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF64748B), fontSize: 13)),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _initCamera, child: const Text('Retry Camera')),
          ],
        ),
      );
    }

    if (!_isCameraInitialized || _cameraController == null) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: Color(0xFFE11D48)),
            SizedBox(height: 10),
            Text('Starting camera for exit scan...', style: TextStyle(color: Color(0xFF64748B), fontSize: 13)),
          ],
        ),
      );
    }

    Color ovalColor;
    switch (_faceQuality) {
      case _FaceQualityState.multipleFaces:
        ovalColor = const Color(0xFFE11D48);
        break;
      case _FaceQualityState.poorAlignment:
      case _FaceQualityState.tooFar:
        ovalColor = const Color(0xFFF59E0B);
        break;
      case _FaceQualityState.validFace:
        ovalColor = const Color(0xFF10B981);
        break;
      default:
        ovalColor = const Color(0xFFE11D48);
    }

    return Column(
      children: [
        Expanded(
          child: Stack(
            alignment: Alignment.center,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: CameraPreview(_cameraController!),
              ),
              AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                width: 200,
                height: 250,
                decoration: BoxDecoration(
                  border: Border.all(color: ovalColor, width: _faceQuality == _FaceQualityState.validFace ? 3.0 : 2.2),
                  borderRadius: const BorderRadius.all(Radius.elliptical(100, 125)),
                  boxShadow: [
                    BoxShadow(
                      color: ovalColor.withValues(alpha: 0.3),
                      blurRadius: 20,
                      spreadRadius: 2,
                    ),
                  ],
                ),
              ),
              Positioned(
                bottom: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.8),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: ovalColor.withValues(alpha: 0.5)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_isProcessing)
                        const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      else
                        Icon(
                          _faceQuality == _FaceQualityState.validFace ? Icons.check_circle_rounded : Icons.exit_to_app_rounded,
                          color: Colors.white,
                          size: 14,
                        ),
                      const SizedBox(width: 6),
                      Text(
                        _statusText ?? 'Align your face for departure exit',
                        style: const TextStyle(fontSize: 11.5, color: Colors.white, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 44,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFE11D48),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: _isProcessing ? null : _captureAndCheckExit,
            icon: const Icon(Icons.camera_rounded, size: 18),
            label: Text(
              _isProcessing ? 'Verifying Exit...' : 'Scan Face for Exit',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPassCodeExitView() {
    if (_resolvedPassResult != null) {
      final visit = _resolvedPassResult!['visit'];
      final visitor = _resolvedPassResult!['visitor'];
      final visitorName = visitor?['visitorName'] ?? visitor?['name'] ?? 'Visitor';
      final visitId = (visit?['_id'] ?? visit?['id'])?.toString() ?? '';
      final status = (visit?['status'] ?? '').toString().toLowerCase();
      // Only a visitor who is on site can be checked out. Previously a profile with
      // no visit showed "Status: Active" and sent an empty visit id to the server.
      final canCheckOut = visitId.isNotEmpty && status == 'checked_in';
      final statusText = visit == null
          ? 'No visit on record for today'
          : (status == 'checked_in' ? 'On site' : 'Not on site (${visit['status'] ?? 'unknown'})');

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDF4),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFBBF7D0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(visitorName, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                const SizedBox(height: 4),
                Text(
                  visit == null ? statusText : 'Host: ${visit['hostEmployeeName'] ?? 'Host'} · $statusText',
                  style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569)),
                ),
              ],
            ),
          ),
          const Spacer(),
          SizedBox(
            height: 48,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFE11D48),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: (_isProcessing || !canCheckOut) ? null : () => _confirmCheckOutVisit(visitId, visitorName),
              child: _isProcessing
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('CONFIRM DEPARTURE & CHECK OUT', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => setState(() => _resolvedPassResult = null),
            child: const Text('Lookup Another Pass', style: TextStyle(color: Color(0xFF64748B))),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_passErrorMessage != null)
          Container(
            padding: const EdgeInsets.all(10),
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(color: const Color(0xFFFFF1F2), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFFFECDD3))),
            child: Text(_passErrorMessage!, style: const TextStyle(color: Color(0xFF9F1239), fontSize: 12, fontWeight: FontWeight.w600)),
          ),

        const Text('Pass code, visitor name or mobile:', style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        TextField(
          controller: _codeController,
          autofocus: true,
          style: const TextStyle(color: Color(0xFF0F172A), fontSize: 15),
          decoration: InputDecoration(
            hintText: 'Pass code, name or mobile',
            filled: true,
            fillColor: const Color(0xFFF8FAFC),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFE11D48), width: 1.5)),
          ),
          onSubmitted: (v) => _verifyPass(v),
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 44,
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFE11D48),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: _isPassSearching ? null : () => _verifyPass(_codeController.text),
            child: _isPassSearching
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Text('Find Active Visit', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ),
      ],
    );
  }
}

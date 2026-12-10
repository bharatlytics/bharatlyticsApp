import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart' show Geolocator;
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:provider/provider.dart';

import '../../../../models/employee_model.dart';
import '../../../../providers/employee_provider.dart';
import '../../../vms/presentation/screens/kiosk_camera_utils.dart';
import 'face_enrollment_guidance.dart';

/// Employee entry point: guided multi-angle capture, then photos-multi upload.
class EmployeeBiometricCaptureSheet {
  static Future<bool?> show(BuildContext context, EmployeeModel employee) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final provider = context.read<EmployeeProvider>();
    final ok = await FaceEnrollmentCaptureSheet.show(
      context,
      title: employee.name,
      subtitle: 'Face enrollment • #${employee.employeeCode}',
      selfPersonId: employee.id,
      onSubmit: (_, r) async {
        final res = await provider.uploadEmployeeMultiAnglePhotos(
          employee.id,
          centerBytes: r.center,
          leftBytes: r.left,
          rightBytes: r.right,
        );
        return res['success'] == true ? null : (res['error']?.toString() ?? 'Upload failed. Please try again.');
      },
    );
    if (ok == true) {
      messenger?.showSnackBar(SnackBar(
        content: Text(
          'Face enrolled for ${employee.name} (#${employee.employeeCode}). '
          'Recognition activates once processing completes.',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        backgroundColor: _kGreen,
        behavior: SnackBarBehavior.floating,
      ));
    }
    return ok;
  }
}

/// Photos accepted by [FaceEnrollmentCaptureSheet].
class FaceCaptureResult {
  final Uint8List center;
  final Uint8List? left;
  final Uint8List? right;
  final bool serverVerified;

  /// Raw `/check-duplicate` response for the front photo (null if it didn't finish).
  final Map<String, dynamic>? duplicate;

  const FaceCaptureResult({
    required this.center,
    this.left,
    this.right,
    required this.serverVerified,
    this.duplicate,
  });
}

/// Saves the photos. Returns null on success, or a message shown on the review screen.
typedef FaceCaptureSubmit = Future<String?> Function(BuildContext sheetContext, FaceCaptureResult result);

/// Guided, face-detection-driven enrollment capture (employees and visitors).
///
/// Flow: Front → Side 1 → Side 2 → Review → [onSubmit]. Sides are optional.
/// * Each shot is taken automatically only when ML Kit confirms one centred,
///   well-sized, level, well-lit face in the right pose, held steady.
/// * The still photo is re-checked on-device, then by the server's
///   registration gate (same InsightFace checks used for enrollment).
/// * Side shots accept either direction first; the second must be the other way.
/// * Front-face duplicates (already enrolled for someone else) are checked
///   before submit.
class FaceEnrollmentCaptureSheet extends StatefulWidget {
  final String title;
  final String subtitle;

  /// Id of the person being enrolled, so re-enrolling them isn't a "duplicate".
  final String? selfPersonId;
  final bool captureSides;

  /// Show the built-in "already enrolled" warning. Turn off when [onSubmit]
  /// handles `result.duplicate` itself.
  final bool confirmForeignDuplicate;
  final String submitLabel;
  final FaceCaptureSubmit onSubmit;

  const FaceEnrollmentCaptureSheet({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onSubmit,
    this.selfPersonId,
    this.captureSides = true,
    this.confirmForeignDuplicate = true,
    this.submitLabel = 'Enroll face',
  });

  static Future<bool?> show(
    BuildContext context, {
    required String title,
    required String subtitle,
    required FaceCaptureSubmit onSubmit,
    String? selfPersonId,
    bool captureSides = true,
    bool confirmForeignDuplicate = true,
    String submitLabel = 'Enroll face',
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      useSafeArea: true,
      // Head turns are easily mistaken for a swipe-down; close via the X.
      enableDrag: false,
      builder: (_) => FaceEnrollmentCaptureSheet(
        title: title,
        subtitle: subtitle,
        onSubmit: onSubmit,
        selfPersonId: selfPersonId,
        captureSides: captureSides,
        confirmForeignDuplicate: confirmForeignDuplicate,
        submitLabel: submitLabel,
      ),
    );
  }

  @override
  State<FaceEnrollmentCaptureSheet> createState() => _FaceEnrollmentCaptureSheetState();
}

enum _Phase { scanning, capturing, verifying, accepted, review, uploading }

class _Shot {
  final Uint8List bytes;
  final double yaw;
  final bool serverVerified;
  const _Shot(this.bytes, this.yaw, this.serverVerified);
}

const _kIndigo = Color(0xFF4338CA);
const _kGreen = Color(0xFF059669);
const _kAmber = Color(0xFFF59E0B);
const _kRed = Color(0xFFDC2626);
const _kInk = Color(0xFF0F172A);
const _kMuted = Color(0xFF475569);

class _FaceEnrollmentCaptureSheetState extends State<FaceEnrollmentCaptureSheet>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  // ── Camera ────────────────────────────────────────────────────────────────
  CameraController? _controller;
  List<CameraDescription> _cameras = const [];
  int _cameraIndex = 0;
  String? _cameraError;
  bool _cameraPermissionDenied = false;
  Future<void>? _cameraStarting;
  bool _disposed = false;
  bool _releasedForLifecycle = false;

  // ── Detection ─────────────────────────────────────────────────────────────
  late final FaceDetector _streamDetector = FaceDetector(
    options: FaceDetectorOptions(
      performanceMode: FaceDetectorMode.fast,
      enableClassification: true, // eyes-open probabilities
      enableTracking: true,
      minFaceSize: 0.12,
    ),
  );
  late final FaceDetector _stillDetector = FaceDetector(
    options: FaceDetectorOptions(
      performanceMode: FaceDetectorMode.accurate,
      minFaceSize: 0.08,
    ),
  );
  late final Duration _frameInterval =
      detectKioskPerfProfile().tier == KioskDeviceTier.low
          ? const Duration(milliseconds: 220)
          : const Duration(milliseconds: 120);
  bool _frameBusy = false;
  DateTime _lastFrameAt = DateTime.fromMillisecondsSinceEpoch(0);

  // Rotation auto-probe: some devices report sensor orientation in a
  // different convention; cycle candidates until a face is seen, then lock.
  int? _rotationOverride;
  bool _rotationLocked = false;
  int _emptyFrames = 0;
  int _probeIndex = 0;

  // ── Guidance state ────────────────────────────────────────────────────────
  _Phase _phase = _Phase.scanning;
  EnrollPose _pose = EnrollPose.center;
  final Map<EnrollPose, _Shot> _shots = {};
  bool _sidesSkipped = false;

  FaceIssue _issue = FaceIssue.noFace;
  FaceIssue? _pendingIssue;
  int _pendingIssueFrames = 0;
  double? _liveYaw;
  ({double x, double y})? _prevCenter;
  int? _trackingId;
  DateTime? _holdStart;
  DateTime? _lastOkAt;
  double _holdProgress = 0;

  String? _feedback; // transient error after a rejected shot
  Timer? _feedbackTimer;
  bool _showManual = false;
  Timer? _manualTimer;
  int _stillMisses = 0;
  String? _deviceOnlyNote;

  // ── Duplicate / upload ────────────────────────────────────────────────────
  Future<Map<String, dynamic>>? _dupFuture;
  Map<String, dynamic>? _dupResult;
  String? _uploadError;

  late final AnimationController _shutter =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 280));
  late final AnimationController _pulse =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat(reverse: true);

  EmployeeProvider get _provider => context.read<EmployeeProvider>();

  // ══════════════════════════════════════════════════════════════════════════
  // Lifecycle
  // ══════════════════════════════════════════════════════════════════════════

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _enterPose(EnrollPose.center);
    _startCamera();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed) return;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      // The OS revokes the camera in background; release it cleanly and
      // re-create on resume (recommended by the camera plugin).
      if (_controller != null) {
        _releasedForLifecycle = true;
        _releaseCamera();
      }
    } else if (state == AppLifecycleState.resumed && _releasedForLifecycle) {
      _releasedForLifecycle = false;
      if (_phase == _Phase.capturing || _phase == _Phase.verifying) {
        _phase = _Phase.scanning;
      }
      _startCamera();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _feedbackTimer?.cancel();
    _manualTimer?.cancel();
    _shutter.dispose();
    _pulse.dispose();
    final c = _controller;
    _controller = null;
    // Stop stream before closing detectors so no frame lands on a closed one.
    () async {
      try {
        if (c != null && c.value.isStreamingImages) await c.stopImageStream();
      } catch (_) {}
      await c?.dispose();
      await _streamDetector.close();
      await _stillDetector.close();
    }();
    super.dispose();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // Camera management (single-flight start, safe release)
  // ══════════════════════════════════════════════════════════════════════════

  Future<void> _startCamera() {
    if (_disposed) return Future.value();
    return _cameraStarting ??= _doStartCamera().whenComplete(() => _cameraStarting = null);
  }

  Future<void> _doStartCamera() async {
    await _releaseCamera();
    try {
      if (_cameras.isEmpty) {
        _cameras = await availableCameras();
        final front = _cameras.indexWhere((c) => c.lensDirection == CameraLensDirection.front);
        _cameraIndex = front >= 0 ? front : 0;
      }
    } catch (e) {
      _setCameraError('Could not list cameras on this device.');
      return;
    }
    if (_cameras.isEmpty) {
      _setCameraError('No camera available on this device.');
      return;
    }
    if (_disposed) return;

    final c = CameraController(
      _cameras[_cameraIndex],
      // 720p: faces land ~200–450 px wide, ideal for ArcFace (112 px aligned),
      // while keeping uploads well under server limits.
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888,
    );
    try {
      await c.initialize();
    } on CameraException catch (e) {
      await c.dispose();
      final denied = e.code.startsWith('CameraAccessDenied') || e.code == 'CameraAccessRestricted';
      _setCameraError(
        denied ? 'Camera permission is off. Allow camera access to enroll faces.' : 'Camera error: ${e.description ?? e.code}',
        permissionDenied: denied,
      );
      return;
    } catch (e) {
      await c.dispose();
      _setCameraError('Camera error: $e');
      return;
    }
    if (_disposed || !mounted) {
      await c.dispose();
      return;
    }

    // Best effort: meter and focus on the face area; keep photos upright.
    try {
      await c.lockCaptureOrientation(DeviceOrientation.portraitUp);
    } catch (_) {}
    try {
      if (c.value.focusPointSupported) await c.setFocusPoint(const Offset(0.5, 0.45));
    } catch (_) {}
    try {
      if (c.value.exposurePointSupported) await c.setExposurePoint(const Offset(0.5, 0.45));
    } catch (_) {}

    setState(() {
      _controller = c;
      _cameraError = null;
      _cameraPermissionDenied = false;
    });
    if (_phase == _Phase.scanning) await _startStream();
  }

  Future<void> _releaseCamera() async {
    final c = _controller;
    if (c == null) return;
    _controller = null;
    if (mounted && !_disposed) setState(() {});
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
    } catch (_) {}
    try {
      await c.dispose();
    } catch (_) {}
  }

  void _setCameraError(String msg, {bool permissionDenied = false}) {
    if (!mounted || _disposed) return;
    setState(() {
      _cameraError = msg;
      _cameraPermissionDenied = permissionDenied;
    });
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2 || _phase != _Phase.scanning) return;
    _cameraIndex = (_cameraIndex + 1) % _cameras.length;
    _rotationLocked = false;
    _rotationOverride = null;
    _probeIndex = 0;
    _emptyFrames = 0;
    await _startCamera();
  }

  Future<void> _startStream() async {
    final c = _controller;
    if (_disposed || c == null || !c.value.isInitialized || c.value.isStreamingImages) return;
    _resetHold();
    _prevCenter = null;
    try {
      await c.startImageStream(_onFrame);
    } catch (e) {
      debugPrint('[Enroll] startImageStream failed: $e');
    }
  }

  Future<void> _stopStream() async {
    final c = _controller;
    if (c == null) return;
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
    } catch (_) {}
  }

  // ══════════════════════════════════════════════════════════════════════════
  // Live frame analysis
  // ══════════════════════════════════════════════════════════════════════════

  void _onFrame(CameraImage image) {
    if (_disposed || _frameBusy || _phase != _Phase.scanning) return;
    final now = DateTime.now();
    if (now.difference(_lastFrameAt) < _frameInterval) return;
    _lastFrameAt = now;
    _frameBusy = true;
    _processFrame(image).whenComplete(() => _frameBusy = false);
  }

  int _baseRotation(CameraDescription d, int deviceDeg) =>
      d.lensDirection == CameraLensDirection.front
          ? (d.sensorOrientation + deviceDeg) % 360
          : (d.sensorOrientation - deviceDeg + 360) % 360;

  Future<void> _processFrame(CameraImage image) async {
    final c = _controller;
    if (c == null) return;
    final deviceDeg = deviceOrientationDegreesFor(c);
    final rotation = _rotationOverride ?? _baseRotation(c.description, deviceDeg);
    final input = inputImageFromCameraImage(image, c.description, deviceDeg,
        rotationOverrideDegrees: _rotationOverride);
    if (input == null) return;

    final y = image.planes.first;
    final brightness = centralBrightness(
      bytes: y.bytes,
      width: image.width,
      height: image.height,
      bytesPerRow: y.bytesPerRow,
      isNv21: Platform.isAndroid,
    );

    List<Face> faces;
    try {
      faces = await _streamDetector.processImage(input);
    } catch (e) {
      debugPrint('[Enroll] face detection error: $e');
      return;
    }
    if (_disposed || !mounted || _phase != _Phase.scanning || c != _controller) return;

    _updateRotationProbe(faces.isNotEmpty, c.description, deviceDeg);

    final upright = (rotation == 90 || rotation == 270)
        ? Size(image.height.toDouble(), image.width.toDouble())
        : Size(image.width.toDouble(), image.height.toDouble());

    final a = assessFrame(
      faces: faces,
      uprightSize: upright,
      pose: _pose,
      brightness: brightness,
      avoidYawSign: _avoidYawSignFor(_pose),
      previousCenter: _prevCenter,
    );
    _prevCenter = a.face != null ? faceCenter(a.face!, upright) : null;
    _handleAssessment(a);
  }

  void _updateRotationProbe(bool found, CameraDescription d, int deviceDeg) {
    if (found) {
      _rotationLocked = true;
      _emptyFrames = 0;
      return;
    }
    if (_rotationLocked) return;
    if (++_emptyFrames < 18) return;
    _emptyFrames = 0;
    const offsets = [0, 180, 90, 270];
    _probeIndex = (_probeIndex + 1) % offsets.length;
    _rotationOverride =
        _probeIndex == 0 ? null : (_baseRotation(d, deviceDeg) + offsets[_probeIndex]) % 360;
  }

  int? _avoidYawSignFor(EnrollPose pose) {
    if (pose == EnrollPose.center) return null;
    final other = _shots[pose == EnrollPose.firstSide ? EnrollPose.secondSide : EnrollPose.firstSide];
    return other?.yaw.sign.toInt();
  }

  Duration get _holdDuration =>
      _pose == EnrollPose.center ? const Duration(milliseconds: 700) : const Duration(milliseconds: 450);

  void _handleAssessment(FrameAssessment a) {
    final now = DateTime.now();
    _liveYaw = a.yaw;

    // A different person stepping in restarts the hold.
    final tid = a.face?.trackingId;
    if (tid != null && _trackingId != null && tid != _trackingId) _resetHold();
    _trackingId = tid;

    if (a.ok) {
      _lastOkAt = now;
      _holdStart ??= now;
      _holdProgress =
          (now.difference(_holdStart!).inMilliseconds / _holdDuration.inMilliseconds).clamp(0.0, 1.0);
      if (_issue != FaceIssue.none) HapticFeedback.selectionClick();
      _issue = FaceIssue.none;
      _pendingIssue = null;
      setState(() {});
      if (_holdProgress >= 1.0) _capture();
      return;
    }

    // Tolerate a single noisy frame right after a good one.
    final inGrace = _lastOkAt != null && now.difference(_lastOkAt!) < const Duration(milliseconds: 260);
    if (!inGrace) _resetHold();

    // Debounce instruction changes so text doesn't flicker.
    if (a.issue == _pendingIssue) {
      _pendingIssueFrames++;
    } else {
      _pendingIssue = a.issue;
      _pendingIssueFrames = 1;
    }
    if (_pendingIssueFrames >= 2 || (_issue == FaceIssue.none && !inGrace)) {
      _issue = a.issue;
    }
    setState(() {});
  }

  void _resetHold() {
    _holdStart = null;
    _lastOkAt = null;
    _holdProgress = 0;
  }

  // ══════════════════════════════════════════════════════════════════════════
  // Capture → on-device still check → server quality gate
  // ══════════════════════════════════════════════════════════════════════════

  Future<void> _capture() async {
    final c = _controller;
    if (_phase != _Phase.scanning || c == null || !c.value.isInitialized) return;
    final pose = _pose;
    final streamYaw = _liveYaw ?? 0;

    _manualTimer?.cancel();
    setState(() {
      _phase = _Phase.capturing;
      _feedback = null;
    });
    HapticFeedback.mediumImpact();

    XFile? file;
    try {
      await _stopStream();
      _shutter.forward(from: 0);
      file = await c.takePicture().timeout(const Duration(seconds: 8));
      final bytes = await file.readAsBytes();
      if (!mounted || _disposed) return;

      final stillProblem = await _checkStill(file.path, pose);
      if (!mounted || _disposed) return;
      if (stillProblem != null) {
        _rejectShot(stillProblem);
        return;
      }

      setState(() => _phase = _Phase.verifying);
      final v = await _provider
          .validateFaceRegistration(bytes, requireStraight: pose == EnrollPose.center)
          .timeout(const Duration(seconds: 25),
              onTimeout: () => {'valid': false, 'unavailable': true, 'error': 'timeout'});
      if (!mounted || _disposed) return;

      final unavailable = v['unavailable'] == true || v['code'] == 'MODEL_NOT_LOADED';
      if (v['valid'] != true && !unavailable) {
        _rejectShot(serverCodeMessage(v['code']?.toString(), v['error']?.toString()));
        return;
      }
      if (unavailable) {
        _deviceOnlyNote = 'Server quality check unavailable. Photos were checked on this device only.';
      }
      _acceptShot(pose, bytes, streamYaw, serverVerified: !unavailable);
    } on TimeoutException {
      _rejectShot('Camera took too long. Please try again.');
    } catch (e) {
      debugPrint('[Enroll] capture failed: $e');
      _rejectShot('Could not take the photo. Please try again.');
    } finally {
      final path = file?.path;
      if (path != null) {
        File(path).delete().catchError((_) => File(path));
      }
    }
  }

  /// Confirms the actual still (not just the preview frame) has one face in
  /// the right pose. Returns a user message on failure, null when acceptable.
  Future<String?> _checkStill(String path, EnrollPose pose) async {
    List<Face> faces;
    try {
      faces = await _stillDetector.processImage(InputImage.fromFilePath(path));
    } catch (e) {
      debugPrint('[Enroll] still detection unavailable: $e');
      return null; // can't check on-device; the server gate still applies
    }
    if (faces.isEmpty) {
      // If still-image detection repeatedly fails on this device, defer to
      // the server rather than trapping the user in a retry loop.
      if (++_stillMisses >= 2) return null;
      return 'Face moved out of view. Hold still and try again.';
    }
    _stillMisses = 0;
    faces.sort((a, b) => b.boundingBox.width.compareTo(a.boundingBox.width));
    final pw = faces.first.boundingBox.width;
    if (faces.skip(1).any((f) => f.boundingBox.width >= pw * 0.2)) {
      return 'Another face was in the photo. Only one person should be in view.';
    }
    final yaw = (faces.first.headEulerAngleY ?? 0).abs();
    if (pose == EnrollPose.center && yaw > 14) return 'Head turned during the photo. Look straight and hold.';
    if (pose != EnrollPose.center && yaw < 10) return 'Head turned back before the photo. Hold the turn.';
    return null;
  }

  void _rejectShot(String message) {
    if (!mounted || _disposed) return;
    HapticFeedback.heavyImpact();
    _feedbackTimer?.cancel();
    setState(() {
      _phase = _Phase.scanning;
      _feedback = message;
      _issue = FaceIssue.noFace;
    });
    _feedbackTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _feedback = null);
    });
    _armManualTimer();
    _startStream();
  }

  void _acceptShot(EnrollPose pose, Uint8List bytes, double yaw, {required bool serverVerified}) {
    HapticFeedback.lightImpact();
    setState(() {
      _shots[pose] = _Shot(bytes, yaw, serverVerified);
      _phase = _Phase.accepted;
      _uploadError = null;
    });
    if (pose == EnrollPose.center) {
      _dupResult = null;
      _dupFuture = _provider.checkDuplicateFace(bytes)
        ..then((r) {
          if (mounted) setState(() => _dupResult = r);
        });
    }
    // Brief "got it" confirmation before moving on.
    Future.delayed(const Duration(milliseconds: 650), () {
      if (!mounted || _disposed || _phase != _Phase.accepted) return;
      _advance();
    });
  }

  EnrollPose? get _nextMissingPose {
    if (!_shots.containsKey(EnrollPose.center)) return EnrollPose.center;
    if (_sidesSkipped || !widget.captureSides) return null;
    if (!_shots.containsKey(EnrollPose.firstSide)) return EnrollPose.firstSide;
    if (!_shots.containsKey(EnrollPose.secondSide)) return EnrollPose.secondSide;
    return null;
  }

  void _advance() {
    final next = _nextMissingPose;
    if (next == null) {
      _goToReview();
    } else {
      _enterPose(next);
      _startStream();
    }
  }

  void _enterPose(EnrollPose pose) {
    _pose = pose;
    _phase = _Phase.scanning;
    _issue = FaceIssue.noFace;
    _pendingIssue = null;
    _stillMisses = 0;
    _liveYaw = null;
    _resetHold();
    _armManualTimer();
    if (mounted) setState(() {});
  }

  void _armManualTimer() {
    _manualTimer?.cancel();
    _showManual = false;
    _manualTimer = Timer(const Duration(seconds: 7), () {
      if (mounted && _phase == _Phase.scanning) setState(() => _showManual = true);
    });
  }

  void _goToReview() {
    _manualTimer?.cancel();
    _stopStream();
    setState(() => _phase = _Phase.review);
  }

  void _retake(EnrollPose pose) {
    if (_phase == _Phase.uploading || _phase == _Phase.capturing || _phase == _Phase.verifying) return;
    if (pose != EnrollPose.center) _sidesSkipped = false;
    _shots.remove(pose);
    _enterPose(pose);
    if (_controller == null) {
      _startCamera();
    } else {
      _startStream();
    }
  }

  void _skipSides() {
    _sidesSkipped = true;
    _shots.remove(EnrollPose.firstSide);
    _shots.remove(EnrollPose.secondSide);
    _goToReview();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // Enroll
  // ══════════════════════════════════════════════════════════════════════════

  bool _isForeignDuplicate(Map<String, dynamic>? r) {
    if (r == null || r['exists'] != true) return false;
    final pid = r['person_id']?.toString();
    // Re-enrolling the same person is not a duplicate.
    return pid == null || pid != widget.selfPersonId;
  }

  Future<void> _enroll() async {
    final center = _shots[EnrollPose.center];
    if (center == null || _phase == _Phase.uploading) return;
    setState(() {
      _phase = _Phase.uploading;
      _uploadError = null;
    });

    // Wait briefly for the duplicate check if it's still running.
    if (_dupResult == null && _dupFuture != null) {
      try {
        _dupResult = await _dupFuture!.timeout(const Duration(seconds: 10));
      } catch (_) {}
    }
    if (!mounted) return;
    if (widget.confirmForeignDuplicate && _isForeignDuplicate(_dupResult)) {
      final proceed = await _confirmDuplicate(_dupResult!);
      if (!mounted) return;
      if (proceed != true) {
        setState(() => _phase = _Phase.review);
        return;
      }
    }

    // ML Kit: positive yaw = face turned toward the image's right, i.e. the
    // subject's left. Slot names are informational; the server fuses all.
    final sides = [_shots[EnrollPose.firstSide], _shots[EnrollPose.secondSide]].whereType<_Shot>();
    Uint8List? left;
    Uint8List? right;
    for (final s in sides) {
      if (s.yaw >= 0 && left == null) {
        left = s.bytes;
      } else if (right == null) {
        right = s.bytes;
      } else {
        left ??= s.bytes;
      }
    }

    final navigator = Navigator.of(context);
    String? error;
    try {
      error = await widget.onSubmit(
        context,
        FaceCaptureResult(
          center: center.bytes,
          left: left,
          right: right,
          serverVerified: _shots.values.every((s) => s.serverVerified),
          duplicate: _dupResult,
        ),
      );
    } catch (e) {
      debugPrint('[Enroll] submit failed: $e');
      error = 'Could not save. Please try again.';
    }
    if (!mounted) return;

    if (error == null) {
      navigator.pop(true);
    } else {
      setState(() {
        _phase = _Phase.review;
        _uploadError = error;
      });
    }
  }

  Future<bool?> _confirmDuplicate(Map<String, dynamic> r) {
    final name = r['person_name']?.toString() ?? 'another person';
    final conf = r['confidence'];
    final pct = conf is num ? ' (${(conf * 100).round()}% match)' : '';
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.warning_amber_rounded, color: _kAmber, size: 32),
        title: const Text('Face already enrolled'),
        content: Text(
          'This face matches $name$pct. Enrolling it for ${widget.title} '
          'may cause wrong check-ins at gates and attendance.\n\nOnly continue if you are sure.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: _kRed),
            child: const Text('Enroll anyway'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmClose() async {
    if (_shots.isEmpty || _phase == _Phase.uploading) {
      if (_phase != _Phase.uploading) Navigator.of(context).pop(false);
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard captured photos?'),
        content: const Text('The face photos taken so far will be lost.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep going')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Discard')),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop(false);
  }

  // ══════════════════════════════════════════════════════════════════════════
  // UI
  // ══════════════════════════════════════════════════════════════════════════

  String get _poseTitle {
    switch (_pose) {
      case EnrollPose.center:
        return 'Look straight at the camera';
      case EnrollPose.firstSide:
        return 'Turn your head slowly to one side';
      case EnrollPose.secondSide:
        return 'Now turn to the other side';
    }
  }

  String get _instruction {
    switch (_phase) {
      case _Phase.capturing:
        return 'Capturing…';
      case _Phase.verifying:
        return 'Checking photo quality…';
      case _Phase.accepted:
        return 'Got it';
      case _Phase.review:
      case _Phase.uploading:
        return '';
      case _Phase.scanning:
        return issueMessage(_issue, _pose);
    }
  }

  Color get _stateColor {
    if (_phase == _Phase.accepted) return _kGreen;
    if (_phase == _Phase.capturing || _phase == _Phase.verifying) return _kIndigo;
    if (_issue == FaceIssue.none) return _kGreen;
    if (_issue == FaceIssue.noFace) return Colors.white;
    return _kAmber;
  }

  @override
  Widget build(BuildContext context) {
    final screenH = MediaQuery.sizeOf(context).height;
    return PopScope(
      canPop: _shots.isEmpty && _phase != _Phase.uploading,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmClose();
      },
      child: Container(
        height: screenH * 0.94,
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(),
                const SizedBox(height: 10),
                if (widget.captureSides) ...[
                  _buildStepper(),
                  const SizedBox(height: 10),
                ],
                Expanded(child: _phase == _Phase.review || _phase == _Phase.uploading ? _buildReview() : _buildCapture()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      children: [
        const Icon(Icons.face_retouching_natural_rounded, color: _kIndigo, size: 26),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _kInk)),
              Text(widget.subtitle,
                  style: const TextStyle(fontSize: 12.5, color: _kMuted, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close_rounded, color: _kMuted),
          onPressed: _confirmClose,
        ),
      ],
    );
  }

  Widget _buildStepper() {
    Widget step(EnrollPose p, String label) {
      final done = _shots.containsKey(p);
      final skipped = p != EnrollPose.center && _sidesSkipped;
      final active = _pose == p && _phase != _Phase.review && _phase != _Phase.uploading;
      final color = done ? _kGreen : (active ? _kIndigo : const Color(0xFF94A3B8));
      return Expanded(
        child: Semantics(
          label: '$label: ${done ? 'captured' : skipped ? 'skipped' : active ? 'in progress' : 'pending'}',
          child: Column(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                height: 5,
                decoration: BoxDecoration(
                  color: done || active ? color : const Color(0xFFE2E8F0),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              const SizedBox(height: 5),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(done ? Icons.check_circle_rounded : (skipped ? Icons.remove_circle_outline : Icons.circle_outlined),
                      size: 14, color: color),
                  const SizedBox(width: 4),
                  Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color)),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return Row(children: [
      step(EnrollPose.center, 'Front'),
      const SizedBox(width: 8),
      step(EnrollPose.firstSide, 'Side 1'),
      const SizedBox(width: 8),
      step(EnrollPose.secondSide, 'Side 2'),
    ]);
  }

  Widget _buildCapture() {
    final busy = _phase == _Phase.capturing || _phase == _Phase.verifying;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(_poseTitle,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: _kInk)),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: LayoutBuilder(builder: (context, box) {
            // Portrait 3:4 viewport, as large as the space allows.
            var w = box.maxWidth;
            var h = w * 4 / 3;
            if (h > box.maxHeight) {
              h = box.maxHeight;
              w = h * 3 / 4;
            }
            return Center(child: SizedBox(width: w, height: h, child: _buildViewport(w, h)));
          }),
        ),
        const SizedBox(height: 10),
        if (_feedback != null)
          _Banner(icon: Icons.error_outline_rounded, color: _kRed, text: _feedback!)
        else if (_deviceOnlyNote != null && _pose != EnrollPose.center)
          _Banner(icon: Icons.info_outline_rounded, color: _kAmber, text: _deviceOnlyNote!),
        const SizedBox(height: 8),
        Row(
          children: [
            if (_pose != EnrollPose.center && _shots.containsKey(EnrollPose.center))
              Expanded(
                child: OutlinedButton(
                  onPressed: busy ? null : _skipSides,
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                  child: const Text('Skip side photos'),
                ),
              ),
            if (_pose != EnrollPose.center && _shots.containsKey(EnrollPose.center) && _showManual)
              const SizedBox(width: 8),
            if (_showManual)
              Expanded(
                child: FilledButton.icon(
                  onPressed: busy || _controller == null ? null : _capture,
                  style: FilledButton.styleFrom(backgroundColor: _kIndigo, minimumSize: const Size(0, 48)),
                  icon: const Icon(Icons.camera_alt_rounded, size: 18),
                  label: const Text('Capture now'),
                ),
              ),
          ],
        ),
        if (!_showManual && _pose == EnrollPose.center)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'The photo is taken automatically when your face is in position.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: _kMuted),
            ),
          ),
      ],
    );
  }

  Widget _buildViewport(double w, double h) {
    final c = _controller;
    final busy = _phase == _Phase.capturing || _phase == _Phase.verifying;
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          if (c != null && c.value.isInitialized)
            _CoverPreview(controller: c)
          else if (_cameraError != null)
            _buildCameraError()
          else
            const Center(child: CircularProgressIndicator(color: Colors.white)),

          // Oval guide, dimmed surround, hold-progress ring.
          IgnorePointer(
            child: AnimatedBuilder(
              animation: _pulse,
              builder: (_, __) => CustomPaint(
                painter: _OvalGuidePainter(
                  color: _stateColor,
                  progress: _phase == _Phase.scanning ? _holdProgress : (busy || _phase == _Phase.accepted ? 1 : 0),
                  pulse: _issue == FaceIssue.none || busy ? 0 : _pulse.value,
                  sideHint: _phase == _Phase.scanning && _pose != EnrollPose.center,
                ),
              ),
            ),
          ),

          // Live instruction pill.
          if (c != null && _cameraError == null)
            Positioned(
              left: 12,
              right: 12,
              bottom: 14,
              child: Center(
                child: Semantics(
                  liveRegion: true,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: _stateColor.withValues(alpha: 0.9), width: 1.4),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (busy)
                          const Padding(
                            padding: EdgeInsets.only(right: 8),
                            child: SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
                          )
                        else if (_phase == _Phase.accepted)
                          const Padding(
                            padding: EdgeInsets.only(right: 6),
                            child: Icon(Icons.check_circle_rounded, color: _kGreen, size: 18),
                          ),
                        Flexible(
                          child: Text(_instruction,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // Head-turn meter for side poses.
          if (_phase == _Phase.scanning && _pose != EnrollPose.center && c != null)
            Positioned(
              top: 14,
              left: 0,
              right: 0,
              child: Center(
                child: _YawMeter(
                  yaw: _liveYaw,
                  mirrored: c.description.lensDirection == CameraLensDirection.front,
                ),
              ),
            ),

          if (_cameras.length > 1 && _phase == _Phase.scanning)
            Positioned(
              top: 8,
              right: 8,
              child: IconButton.filled(
                tooltip: 'Switch camera',
                style: IconButton.styleFrom(backgroundColor: Colors.black54),
                onPressed: _switchCamera,
                icon: const Icon(Icons.flip_camera_ios_rounded, color: Colors.white, size: 20),
              ),
            ),

          // Shutter flash.
          IgnorePointer(
            child: AnimatedBuilder(
              animation: _shutter,
              builder: (_, __) {
                final o = (1 - _shutter.value) * 0.75;
                if (!_shutter.isAnimating || o <= 0.01) return const SizedBox.shrink();
                return ColoredBox(color: Colors.white.withValues(alpha: o));
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCameraError() {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.videocam_off_rounded, size: 40, color: Color(0xFFF87171)),
          const SizedBox(height: 12),
          Text(_cameraError!,
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, color: Colors.white)),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            alignment: WrapAlignment.center,
            children: [
              if (_cameraPermissionDenied)
                FilledButton(onPressed: () => Geolocator.openAppSettings(), child: const Text('Open settings')),
              OutlinedButton(
                style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                onPressed: () {
                  setState(() => _cameraError = null);
                  _startCamera();
                },
                child: const Text('Retry'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildReview() {
    final uploading = _phase == _Phase.uploading;
    final dupForeign = _isForeignDuplicate(_dupResult);
    final allServerVerified = _shots.values.every((s) => s.serverVerified);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Review photos',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: _kInk)),
        const SizedBox(height: 4),
        const Text('Tap a photo to retake it.',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: _kMuted)),
        const SizedBox(height: 12),
        Expanded(
          child: Column(
            children: [
              Expanded(
                flex: 3,
                child: _ReviewTile(
                  label: 'Front',
                  shot: _shots[EnrollPose.center],
                  onTap: uploading ? null : () => _retake(EnrollPose.center),
                ),
              ),
              if (widget.captureSides) const SizedBox(height: 8),
              if (widget.captureSides) Expanded(
                flex: 2,
                child: Row(
                  children: [
                    Expanded(
                      child: _ReviewTile(
                        label: 'Side 1',
                        shot: _shots[EnrollPose.firstSide],
                        skipped: _sidesSkipped,
                        onTap: uploading ? null : () => _retake(EnrollPose.firstSide),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _ReviewTile(
                        label: 'Side 2',
                        shot: _shots[EnrollPose.secondSide],
                        skipped: _sidesSkipped,
                        onTap: uploading ? null : () => _retake(EnrollPose.secondSide),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (dupForeign)
          _Banner(
            icon: Icons.warning_amber_rounded,
            color: _kAmber,
            text: 'This face may already be enrolled as ${_dupResult?['person_name'] ?? 'someone else'}.',
          )
        else if (_sidesSkipped)
          const _Banner(
            icon: Icons.info_outline_rounded,
            color: _kIndigo,
            text: 'Side photos improve recognition at gates when people are not facing the camera.',
          )
        else if (!allServerVerified)
          const _Banner(
            icon: Icons.info_outline_rounded,
            color: _kAmber,
            text: 'Some photos were only checked on this device (server check unavailable).',
          ),
        if (_uploadError != null) ...[
          const SizedBox(height: 6),
          _Banner(icon: Icons.error_outline_rounded, color: _kRed, text: _uploadError!),
        ],
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: uploading || !_shots.containsKey(EnrollPose.center) ? null : _enroll,
          style: FilledButton.styleFrom(backgroundColor: _kGreen, minimumSize: const Size(0, 52)),
          icon: uploading
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.verified_user_rounded),
          label: Text(uploading ? 'Please wait…' : (_uploadError != null ? 'Try again' : widget.submitLabel),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }
}

// ════════════════════════════════════════════════════════════════════════════
// Widgets & painters
// ════════════════════════════════════════════════════════════════════════════

/// Fills the viewport with the preview (BoxFit.cover) without distortion.
class _CoverPreview extends StatelessWidget {
  final CameraController controller;
  const _CoverPreview({required this.controller});

  @override
  Widget build(BuildContext context) {
    final ps = controller.value.previewSize;
    if (ps == null) return CameraPreview(controller);
    // previewSize is reported in sensor (landscape) orientation.
    final portraitW = ps.shortestSide;
    final portraitH = ps.longestSide;
    return FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(width: portraitW, height: portraitH, child: CameraPreview(controller)),
    );
  }
}

class _OvalGuidePainter extends CustomPainter {
  final Color color;
  final double progress;
  final double pulse;
  final bool sideHint;

  _OvalGuidePainter({required this.color, required this.progress, required this.pulse, required this.sideHint});

  static Rect ovalFor(Size s) {
    final w = s.width * 0.64;
    final h = w * 1.32;
    return Rect.fromCenter(center: Offset(s.width / 2, s.height * 0.46), width: w, height: h);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final oval = ovalFor(size).inflate(pulse * 3);

    // Dim everything outside the oval so the target is obvious.
    final dim = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addOval(oval);
    canvas.drawPath(dim, Paint()..color = Colors.black.withValues(alpha: 0.45));

    canvas.drawOval(
      oval,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = color.withValues(alpha: 0.85),
    );

    if (progress > 0) {
      canvas.drawArc(
        oval.inflate(7),
        -1.5708,
        6.28318 * progress,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..strokeCap = StrokeCap.round
          ..color = const Color(0xFF10B981),
      );
    }

    if (sideHint) {
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withValues(alpha: 0.55 + 0.45 * pulse);
      final cy = oval.center.dy;
      for (final dir in [-1.0, 1.0]) {
        final x = oval.center.dx + dir * (oval.width / 2 + 16);
        final path = Path()
          ..moveTo(x - dir * 8, cy - 14)
          ..lineTo(x + dir * 4, cy)
          ..lineTo(x - dir * 8, cy + 14);
        canvas.drawPath(path, p);
      }
    }
  }

  @override
  bool shouldRepaint(_OvalGuidePainter o) =>
      o.color != color || o.progress != progress || o.pulse != pulse || o.sideHint != sideHint;
}

/// Shows current head turn against the accepted side-pose band.
class _YawMeter extends StatelessWidget {
  final double? yaw;
  final bool mirrored;
  const _YawMeter({required this.yaw, required this.mirrored});

  @override
  Widget build(BuildContext context) {
    const t = EnrollmentThresholds();
    const width = 190.0;
    const range = 50.0; // ±50° shown
    double toX(double deg) => (deg.clamp(-range, range) / range) * (width / 2) + width / 2;
    final y = yaw;
    // Front preview is mirrored, so flip to match what the user sees.
    final shown = y == null ? null : (mirrored ? -y : y);
    final inBand = y != null && y.abs() >= t.minSideYaw && y.abs() <= t.maxSideYaw;

    return ExcludeSemantics(
      child: Container(
        width: width + 16,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
        child: SizedBox(
          width: width,
          height: 14,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                top: 5,
                bottom: 5,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              for (final s in [-1.0, 1.0])
                Positioned(
                  left: s < 0 ? toX(-t.maxSideYaw) : toX(t.minSideYaw),
                  width: toX(t.maxSideYaw) - toX(t.minSideYaw),
                  top: 4,
                  bottom: 4,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              Positioned(
                left: width / 2 - 1,
                top: 2,
                bottom: 2,
                child: Container(width: 2, color: Colors.white54),
              ),
              if (shown != null)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 120),
                  left: toX(shown) - 7,
                  top: 0,
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: inBand ? const Color(0xFF10B981) : Colors.white,
                      border: Border.all(color: Colors.black26),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReviewTile extends StatelessWidget {
  final String label;
  final _Shot? shot;
  final bool skipped;
  final VoidCallback? onTap;
  const _ReviewTile({required this.label, required this.shot, this.skipped = false, this.onTap});

  @override
  Widget build(BuildContext context) {
    final s = shot;
    return Semantics(
      button: onTap != null,
      label: '$label photo, ${s != null ? 'captured. Double tap to retake' : skipped ? 'skipped. Double tap to capture' : 'missing'}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Ink(
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: s != null ? const Color(0xFF10B981) : const Color(0xFFCBD5E1), width: 1.5),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(13),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (s != null)
                  Image.memory(s.bytes, fit: BoxFit.cover, cacheWidth: 480, gaplessPlayback: true)
                else
                  Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(skipped ? Icons.add_a_photo_outlined : Icons.photo_camera_outlined,
                            color: const Color(0xFF64748B)),
                        const SizedBox(height: 4),
                        Text(skipped ? 'Skipped • tap to add' : 'Not captured',
                            style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                      ],
                    ),
                  ),
                Positioned(
                  left: 6,
                  bottom: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.65), borderRadius: BorderRadius.circular(8)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(label, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                        if (s != null) ...[
                          const SizedBox(width: 4),
                          Icon(s.serverVerified ? Icons.verified_rounded : Icons.phone_android_rounded,
                              size: 13, color: s.serverVerified ? const Color(0xFF34D399) : _kAmber),
                        ],
                      ],
                    ),
                  ),
                ),
                if (s != null)
                  const Positioned(
                    right: 6,
                    top: 6,
                    child: CircleAvatar(
                      radius: 14,
                      backgroundColor: Colors.black54,
                      child: Icon(Icons.refresh_rounded, size: 16, color: Colors.white),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String text;
  const _Banner({required this.icon, required this.color, required this.text});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 13.5, color: _kInk, fontWeight: FontWeight.w600))),
          ],
        ),
      ),
    );
  }
}

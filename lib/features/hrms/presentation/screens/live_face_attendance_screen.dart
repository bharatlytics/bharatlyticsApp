import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:camera/camera.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:geolocator/geolocator.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/config/app_config.dart';
import '../../../../models/employee_model.dart';
import '../../../../providers/attendance_provider.dart';
import '../../../../providers/auth_provider.dart';
import '../../../../providers/employee_provider.dart';
import '../../../vms/presentation/screens/kiosk_camera_utils.dart';

class LiveFaceAttendanceScreen extends StatefulWidget {
  final String initialDirection; // 'AUTO', 'IN', 'OUT'
  final EmployeeModel? initialTargetEmployee;

  const LiveFaceAttendanceScreen({
    super.key,
    this.initialDirection = 'AUTO',
    this.initialTargetEmployee,
  });

  @override
  State<LiveFaceAttendanceScreen> createState() => _LiveFaceAttendanceScreenState();
}

enum FaceScanState {
  searching,
  faceDetected,
  multipleFaces,
  capturing,
  verified,
  error,
}

enum PunchTargetMode {
  personal, // Self attendance: punches for the authenticated employee account
  anyStaff, // Shared/Kiosk: AI matches any employee in the company roster
  proxy, // Supervisor mode: punches for a specifically chosen employee
}

class _LiveFaceAttendanceScreenState extends State<LiveFaceAttendanceScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  List<CameraDescription> _cameras = [];
  CameraController? _cameraController;
  int _currentCameraIndex = 0;
  bool _isCameraInitialized = false;
  String? _cameraErrorMessage;

  late final FaceDetector _faceDetector;
  bool _isStreaming = false;
  bool _isDetecting = false;
  bool _isProcessingPunch = false;
  DateTime _lastDetectionTime = DateTime.fromMillisecondsSinceEpoch(0);

  FaceScanState _scanState = FaceScanState.searching;
  String _statusMessage = 'Align your face inside the oval frame';

  int _missingFaceFrames = 0;

  // Camera lifecycle guards: single-flight start, background release.
  bool _disposed = false;
  Future<void>? _cameraStarting;
  bool _releasedForLifecycle = false;

  late String _selectedDirection;
  Map<String, dynamic>? _punchResult;
  EmployeeModel? _targetEmployee;
  PunchTargetMode _targetMode = PunchTargetMode.personal;
  bool _isFrOnline = true;
  int _frTemplatesCount = 1;
  bool _isFieldDutyMode = false;
  Position? _prewarmedPosition;

  // Scanline laser animation
  late AnimationController _scanlineAnimController;
  late Animation<double> _scanlineAnim;

  // Hands-free lock progress controller (0.0 to 1.0)
  late AnimationController _lockProgressController;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _selectedDirection = widget.initialDirection;
    _targetEmployee = widget.initialTargetEmployee;

    if (_targetEmployee != null) {
      _targetMode = PunchTargetMode.proxy;
    } else {
      _targetMode = PunchTargetMode.personal;
    }

    _checkFrServiceHealth();
    _checkDeviceGpsStatus();

    _faceDetector = FaceDetector(
      options: FaceDetectorOptions(
        performanceMode: FaceDetectorMode.fast,
        minFaceSize: 0.15,
      ),
    );

    // Scanline laser sweeps smoothly
    _scanlineAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat(reverse: true);

    _scanlineAnim = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _scanlineAnimController, curve: Curves.easeInOut),
    );

    // Hands-free lock progress sweeps from 0 to 1 in 450ms for steady, accurate face lock
    _lockProgressController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    );

    _lockProgressController.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        if (mounted && !_isProcessingPunch && _scanState == FaceScanState.faceDetected) {
          HapticFeedback.mediumImpact();
          _triggerBiometricPunch();
        }
      }
    });

    _initializeCameras();
  }

  Future<void> _checkDeviceGpsStatus() async {
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted && !_isFieldDutyMode) {
          debugPrint('[LiveFace] Notice: Device GPS location service is currently disabled.');
        }
        return;
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        return;
      }

      // Pre-warm location immediately in background so it is ready with 0ms delay at punch time
      Geolocator.getLastKnownPosition().then((pos) {
        if (mounted && pos != null) _prewarmedPosition = pos;
      }).catchError((_) {});

      Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.medium,
        timeLimit: const Duration(seconds: 4),
      ).then((pos) {
        if (mounted) _prewarmedPosition = pos;
      }).catchError((Object e) => debugPrint('[LiveFace] GPS pre-warm failed: $e'));
    } catch (e) {
      debugPrint('[LiveFace] GPS status check failed: $e');
    }
  }

  Future<void> _checkFrServiceHealth() async {
    try {
      final empProv = context.read<EmployeeProvider>();
      final companyBioCount = empProv.employees
          .where((e) => e.isBiometricVerified || e.hasServerEmbedding || e.hasMobileEmbedding)
          .length;
      final res = await ApiClient().get(AppConfig.frHealthEndpoint);
      if (mounted && res.statusCode == 200 && res.data != null) {
        final data = res.data;
        final frService = data['fr_service'];
        final isOk = (data['status'] == 'ok') &&
            (frService != null && frService is Map && frService['status'] == 'ok');
        final companyCount =
            frService is Map ? (frService['company_embeddings'] ?? frService['company_enrolled']) : null;
        setState(() {
          _isFrOnline = isOk;
          _frTemplatesCount = companyCount is int
              ? companyCount
              : (companyBioCount > 0 ? companyBioCount : 1);
        });
      }
    } catch (e) {
      // Surface the outage instead of silently showing "online".
      debugPrint('[LiveFace] FR health check failed: $e');
      if (mounted) setState(() => _isFrOnline = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed) return;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      // A punch in flight owns the camera (takePicture / upload); tearing the
      // controller down here would lose the punch. Just pause frame analysis.
      if (_isProcessingPunch) {
        _stopImageStream();
        // Recreate the camera once the punch settles (see _resumeScanning).
        _releasedForLifecycle = true;
        return;
      }
      // The OS revokes the camera in background; release it so resume gets a
      // fresh session instead of a black preview on a dead one.
      if (_cameraController != null) {
        _releasedForLifecycle = true;
        _releaseCamera();
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_isProcessingPunch) return; // _resumeScanning() runs when it settles
      if (_punchResult == null) _resumeScanning();
    }
  }

  /// Restarts frame analysis, recreating the camera if it was released (or
  /// possibly revoked) while the app was in the background.
  void _resumeScanning() {
    if (_disposed) return;
    if (_releasedForLifecycle || _cameraController == null) {
      _releasedForLifecycle = false;
      if (_cameras.isNotEmpty) _startCamera(_cameras[_currentCameraIndex]);
    } else {
      _startImageStream();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _lockProgressController.dispose();
    _scanlineAnimController.dispose();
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
    super.dispose();
  }

  /// Detaches the controller from the widget tree BEFORE disposing it, so no
  /// rebuild can render a CameraPreview on a disposed controller.
  Future<void> _releaseCamera() async {
    final old = _cameraController;
    if (old == null) return;
    _cameraController = null;
    _isStreaming = false;
    if (mounted && !_disposed) {
      setState(() => _isCameraInitialized = false);
    }
    try {
      if (old.value.isStreamingImages) await old.stopImageStream();
    } catch (_) {}
    try {
      await old.dispose();
    } catch (_) {}
  }

  Future<void> _initializeCameras() async {
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        if (!mounted) return;
        setState(() {
          _cameraErrorMessage = 'No available camera found on this device.';
        });
        return;
      }

      // Default to front camera for selfie face recognition
      int frontIndex = _cameras.indexWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
      );
      _currentCameraIndex = frontIndex != -1 ? frontIndex : 0;

      await _startCamera(_cameras[_currentCameraIndex]);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _cameraErrorMessage = 'Error querying camera devices: $e';
      });
    }
  }

  /// Single-flight: lifecycle resume, camera switch and retries can overlap;
  /// concurrent callers share one start so two controllers never coexist.
  Future<void> _startCamera(CameraDescription cameraDesc) {
    if (_disposed) return Future.value();
    return _cameraStarting ??= _doStartCamera(cameraDesc).whenComplete(() => _cameraStarting = null);
  }

  Future<void> _doStartCamera(CameraDescription cameraDesc) async {
    await _releaseCamera();

    if (!mounted || _disposed) return;
    setState(() {
      _isCameraInitialized = false;
      _cameraErrorMessage = null;
      _scanState = FaceScanState.searching;
      _statusMessage = 'Starting camera viewfinder...';
    });

    final controller = CameraController(
      cameraDesc,
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888,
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
        _statusMessage = 'Align your face inside the oval frame';
      });

      _startImageStream();
    } on CameraException catch (e) {
      try {
        await controller.dispose();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _cameraErrorMessage = e.code.startsWith('CameraAccessDenied')
            ? 'Camera permission denied. Please enable camera access in Settings.'
            : 'Camera initialization failed: ${e.description ?? e.code}';
      });
    } catch (e) {
      try {
        await controller.dispose();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _cameraErrorMessage = 'Camera error: $e';
      });
    }
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2 || _isProcessingPunch) return;
    HapticFeedback.lightImpact();
    _lockProgressController.reset();
    _currentCameraIndex = (_currentCameraIndex + 1) % _cameras.length;
    await _startCamera(_cameras[_currentCameraIndex]);
  }

  void _startImageStream() {
    final c = _cameraController;
    if (_disposed || c == null || !c.value.isInitialized || _isStreaming || c.value.isStreamingImages) return;

    try {
      c.startImageStream(_onCameraFrame);
      _isStreaming = true;
    } catch (e) {
      debugPrint('[LiveFace] Error starting image stream: $e');
      _isStreaming = false;
    }
  }

  Future<void> _stopImageStream() async {
    final c = _cameraController;
    if (c == null || !_isStreaming) return;
    _isStreaming = false;
    try {
      if (c.value.isStreamingImages) {
        await c.stopImageStream();
      }
    } catch (_) {}
  }

  Future<void> _onCameraFrame(CameraImage image) async {
    if (_disposed || _isDetecting || _isProcessingPunch || !mounted) return;

    final now = DateTime.now();
    // Throttle ML Kit frame processing to 80ms (~12 FPS) for ultra-snappy responsiveness
    if (now.difference(_lastDetectionTime).inMilliseconds < 80) return;
    _lastDetectionTime = now;

    final c = _cameraController;
    if (c == null || !c.value.isInitialized) return;

    final deviceOrientationDegrees = deviceOrientationDegreesFor(c);
    final inputImage = inputImageFromCameraImage(image, c.description, deviceOrientationDegrees);
    if (inputImage == null) return;

    _isDetecting = true;
    try {
      final faces = await _faceDetector.processImage(inputImage);
      if (!mounted || _isProcessingPunch) return;

      if (faces.isEmpty) {
        _missingFaceFrames++;
        // 5-frame grace period (~400ms) prevents aborting on subtle camera jitter or blinking
        if (_missingFaceFrames >= 5) {
          if (_lockProgressController.isAnimating || _lockProgressController.value > 0) {
            _lockProgressController.reverse();
          }
          if (_scanState != FaceScanState.searching && _scanState != FaceScanState.capturing) {
            setState(() {
              _scanState = FaceScanState.searching;
              _statusMessage = 'Align your face inside the oval frame';
            });
          }
        }
      } else if (faces.length > 1) {
        _missingFaceFrames = 0;
        _lockProgressController.reset();
        if (_scanState != FaceScanState.multipleFaces) {
          setState(() {
            _scanState = FaceScanState.multipleFaces;
            _statusMessage = 'Multiple faces detected! One person at a time.';
          });
        }
      } else {
        // Exactly 1 face detected!
        _missingFaceFrames = 0;

        if (_scanState != FaceScanState.faceDetected) {
          setState(() {
            _scanState = FaceScanState.faceDetected;
            _statusMessage = 'Face Detected! Hold steady...';
          });
          HapticFeedback.selectionClick();
        }

        // Forward smooth biometric lock progress (hands-free auto-trigger)
        if (!_lockProgressController.isAnimating &&
            _lockProgressController.value < 1.0 &&
            !_isProcessingPunch) {
          _lockProgressController.forward();
        }
      }
    } catch (e) {
      debugPrint('[LiveFace] Face detection error: $e');
    } finally {
      _isDetecting = false;
    }
  }

  Future<Position?> _getHardwareLocation() async {
    try {
      // 0. Use prewarmed position if available and fresh (<60 min) for instant 0ms response
      if (_prewarmedPosition != null && DateTime.now().difference(_prewarmedPosition!.timestamp).inMinutes < 60) {
        return _prewarmedPosition;
      }

      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return _prewarmedPosition;

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        return _prewarmedPosition;
      }

      // 1. Instant check against cached position (0ms latency)
      final lastPos = await Geolocator.getLastKnownPosition();
      if (lastPos != null && DateTime.now().difference(lastPos.timestamp).inMinutes < 60) {
        return lastPos;
      }

      // 2. Fast position with 600ms ceiling
      return await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.medium,
        timeLimit: const Duration(milliseconds: 600),
      );
    } catch (e) {
      debugPrint('[LiveFace] Location note: $e');
      return _prewarmedPosition;
    }
  }

  Future<void> _triggerBiometricPunch() async {
    if (_isProcessingPunch) return;

    final c = _cameraController;
    if (c == null || !c.value.isInitialized) return;

    // Personal punches must target the user's linked employee record. Falling
    // back to the login account id made the server verify against a
    // non-employee id (confusing rejects / wrong identity).
    if (_targetMode == PunchTargetMode.personal) {
      final u = context.read<AuthProvider>().user;
      final linked = u?.linkedEmployeeCode ?? u?.linkedEmployeeId;
      if (linked == null || linked.trim().isEmpty) {
        _lockProgressController.reset();
        setState(() {
          _scanState = FaceScanState.error;
          _statusMessage = 'Your account is not linked to an employee record. Ask HR to link it before punching.';
        });
        // Stop scanning so the face lock doesn't immediately retrigger.
        await _stopImageStream();
        return;
      }
    }

    setState(() {
      _isProcessingPunch = true;
      _scanState = FaceScanState.capturing;
      _statusMessage = 'Verifying Biometrics & Location...';
    });

    await _stopImageStream();

    try {
      // 1. Acquire location concurrently with photo capture
      final locationFuture = _getHardwareLocation();

      debugPrint('[LiveFace] Taking snapshot picture...');
      final xFile = await c.takePicture();
      final rawBytes = await xFile.readAsBytes();
      debugPrint('[LiveFace] Captured photo bytes: ${rawBytes.length}');

      // Clean up temporary shot file
      try {
        await File(xFile.path).delete();
      } catch (_) {}

      // 2. Fast downscale to 320px for rapid biometric transmission
      final downscaled = await downscaleImageBytes(rawBytes, maxWidth: 320);
      final base64Photo = await encodeBase64Async(downscaled.bytes);
      final photoDataUri = 'data:${downscaled.mime};base64,$base64Photo';
      debugPrint('[LiveFace] Prepared photoDataUri (length: ${photoDataUri.length})');

      // 4. Await concurrent location
      final pos = await locationFuture;

      if (!mounted) return;

      final auth = context.read<AuthProvider>();
      final currentUser = auth.user;

      // Resolve employee parameters based on target mode:
      String? reqEmployeeId;
      String? reqEmployeeName;

      if (_targetMode == PunchTargetMode.personal) {
        // Pin explicitly to the authenticated user so server verifies THIS person
        reqEmployeeId = currentUser?.linkedEmployeeCode ?? currentUser?.linkedEmployeeId;
        reqEmployeeName = currentUser?.name;
      } else if (_targetMode == PunchTargetMode.proxy) {
        // Pin explicitly to the supervisor's selected employee
        reqEmployeeId = _targetEmployee?.employeeCode ?? _targetEmployee?.id;
        reqEmployeeName = _targetEmployee?.name;
      } else {
        // anyStaff (Shared Kiosk): Send null so server performs 1:N AI match across all company embeddings
        reqEmployeeId = null;
        reqEmployeeName = null;
      }

      // 5. Submit to server HRMS punch API with 12s connection ceiling
      final attProvider = context.read<AttendanceProvider>();
      final result = await attProvider.punchAttendance(
        direction: _selectedDirection,
        photo: photoDataUri,
        employeeId: reqEmployeeId,
        employeeName: reqEmployeeName,
        isFieldDuty: _isFieldDutyMode,
        source: _isFieldDutyMode
            ? 'mobile_field_duty'
            : (_targetMode == PunchTargetMode.anyStaff ? 'mobile_shared_kiosk_fr' : 'mobile_face_recognition'),
        cameraName: _cameras.isNotEmpty && _cameras[_currentCameraIndex].lensDirection == CameraLensDirection.front
            ? 'Mobile Front Camera (Face Recognition)'
            : 'Mobile Rear Camera (Face Recognition)',
        latitude: pos?.latitude,
        longitude: pos?.longitude,
        accuracy: pos?.accuracy,
        notes: _isFieldDutyMode
            ? (pos != null
                ? 'Field Staff On-Duty Punch (GPS ±${pos.accuracy.toStringAsFixed(1)}m)'
                : 'Field Staff On-Duty Punch (No GPS Lock)')
            : (pos != null
                ? 'Office Geofenced Biometric Punch (GPS ±${pos.accuracy.toStringAsFixed(1)}m)'
                : 'Biometric Punch (No GPS Lock)'),
      ).timeout(
        const Duration(seconds: 12),
        onTimeout: () => {
          'success': false,
          'error': 'Biometric verification timed out. Please check your internet connection and retry.',
        },
      );

      if (!mounted) return;

      if (result['success'] == true) {
        HapticFeedback.heavyImpact();
        setState(() {
          _scanState = FaceScanState.verified;
          _punchResult = result;
          _statusMessage = 'Biometric Attendance Verified Successfully!';
        });

        // Automatically return after 2.5 seconds
        Future.delayed(const Duration(milliseconds: 2500), () {
          // Only pop our own route, and only if the user hasn't left already.
          if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
            Navigator.of(context).pop(true);
          }
        });
      } else {
        HapticFeedback.vibrate();
        setState(() {
          _isProcessingPunch = false;
          _lockProgressController.reset();
          _scanState = FaceScanState.error;
          _statusMessage = result['error'] ?? 'Face verification rejected by server.';
        });

        // If error is not a permanent configuration/GPS error, auto-retry after 3.5s
        final isConfigError = _statusMessage.toLowerCase().contains('gps') ||
            _statusMessage.toLowerCase().contains('location') ||
            _statusMessage.toLowerCase().contains('geofence');

        if (!isConfigError) {
          Future.delayed(const Duration(milliseconds: 3200), () {
            if (mounted && _scanState == FaceScanState.error) {
              setState(() {
                _scanState = FaceScanState.searching;
                _statusMessage = 'Align your face inside the oval frame';
              });
              _resumeScanning();
            }
          });
        }
      }
    } catch (e) {
      debugPrint('[LiveFace] Punch error: $e');
      if (!mounted) return;
      HapticFeedback.vibrate();
      setState(() {
        _isProcessingPunch = false;
        _lockProgressController.reset();
        _scanState = FaceScanState.error;
        _statusMessage = 'Failed to process punch: $e';
      });
      Future.delayed(const Duration(milliseconds: 3200), () {
        if (mounted && _scanState == FaceScanState.error) {
          setState(() {
            _scanState = FaceScanState.searching;
            _statusMessage = 'Align your face inside the oval frame';
          });
          _resumeScanning();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final user = auth.user;
    final userName = user?.name ?? 'Enterprise Staff';

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // 1. Live Camera Viewfinder or Error State
          if (_cameraErrorMessage != null)
            _buildCameraErrorView()
          else if (!_isCameraInitialized || _cameraController == null)
            const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: Color(0xFF10B981), strokeWidth: 3),
                  SizedBox(height: 16),
                  Text(
                    'Starting Secure Face Scanner...',
                    style: TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            )
          else
            _buildCameraViewfinder(),

          // 2. Biometric Oval Reticle: Single unified mathematical ellipse for mask, border, and arc
          if (_isCameraInitialized && _scanState != FaceScanState.verified)
            _buildBiometricOvalOverlay(),

          // 3. Sleek Floating Header Bar (1 Row: Close, Mode & Identity Pill, Flip & Tune)
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            left: 16,
            right: 16,
            child: _buildTopHeaderBar(userName),
          ),

          // 4. Clean Bottom Dynamic Feedback (Hands-free Layman Experience)
          Positioned(
            bottom: MediaQuery.of(context).padding.bottom + 24,
            left: 20,
            right: 20,
            child: _buildBottomControls(userName),
          ),

          // 5. Full-Screen Best-in-Class Success Verification Dialog
          if (_scanState == FaceScanState.verified)
            _buildSuccessOverlay(userName),
        ],
      ),
    );
  }

  Widget _buildCameraViewfinder() {
    final c = _cameraController;
    if (c == null || !c.value.isInitialized) {
      return const ColoredBox(color: Colors.black, child: Center(child: CircularProgressIndicator(color: Colors.white)));
    }
    return SizedBox.expand(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: c.value.previewSize?.height ?? 1,
          height: c.value.previewSize?.width ?? 1,
          child: CameraPreview(c),
        ),
      ),
    );
  }

  Widget _buildCameraErrorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.videocam_off_rounded, color: Color(0xFFEF4444), size: 54),
            const SizedBox(height: 16),
            const Text(
              'Camera Unavailable',
              style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              _cameraErrorMessage ?? 'Unable to start camera for face recognition.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: () {
                if (_cameras.isNotEmpty) {
                  _startCamera(_cameras[_currentCameraIndex]);
                } else {
                  _initializeCameras();
                }
              },
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry Camera'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF10B981),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Mathematically unified biometric oval overlay.
  /// The vignette mask cutout, base border, brackets, and progress arc all share
  /// the EXACT SAME [ovalRect], preventing any circle mismatch or alignment shifts.
  Widget _buildBiometricOvalOverlay() {
    Color primaryColor;
    switch (_scanState) {
      case FaceScanState.faceDetected:
        primaryColor = const Color(0xFF10B981); // Emerald
        break;
      case FaceScanState.multipleFaces:
        primaryColor = const Color(0xFFF59E0B); // Amber
        break;
      case FaceScanState.capturing:
        primaryColor = const Color(0xFF6366F1); // Indigo
        break;
      case FaceScanState.error:
        primaryColor = const Color(0xFFEF4444); // Red
        break;
      default:
        primaryColor = Colors.white.withValues(alpha: 0.85);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final ovalWidth = constraints.maxWidth * 0.74;
        final ovalHeight = constraints.maxHeight * 0.46;
        final center = Offset(constraints.maxWidth / 2, constraints.maxHeight * 0.38);
        final ovalRect = Rect.fromCenter(center: center, width: ovalWidth, height: ovalHeight);

        return Stack(
          fit: StackFit.expand,
          children: [
            // 1. Single CustomPainter for BOTH the dark vignette mask and the reticle
            AnimatedBuilder(
              animation: _lockProgressController,
              builder: (context, child) {
                return CustomPaint(
                  size: Size(constraints.maxWidth, constraints.maxHeight),
                  painter: _BiometricReticlePainter(
                    ovalRect: ovalRect,
                    lockProgress: _lockProgressController.value,
                    scanState: _scanState,
                    primaryColor: primaryColor,
                  ),
                );
              },
            ),

            // 2. Animated Laser Scanline (clipped strictly to ovalRect)
            ClipPath(
              clipper: _OvalClipper(ovalRect),
              child: AnimatedBuilder(
                animation: _scanlineAnim,
                builder: (context, child) {
                  return Stack(
                    children: [
                      Positioned(
                        top: ovalRect.top + (ovalRect.height * _scanlineAnim.value),
                        left: ovalRect.left,
                        width: ovalRect.width,
                        child: Container(
                          height: 2.5,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                primaryColor.withValues(alpha: 0.0),
                                primaryColor,
                                primaryColor.withValues(alpha: 0.0),
                              ],
                            ),
                            boxShadow: [
                              BoxShadow(color: primaryColor.withValues(alpha: 0.85), blurRadius: 10),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildTopHeaderBar(String userName) {
    String headerTitle;
    String headerSubtitle;
    IconData headerIcon;
    Color badgeColor;

    if (_targetMode == PunchTargetMode.proxy && _targetEmployee != null) {
      headerTitle = _targetEmployee!.name;
      headerSubtitle = 'Proxy · ${_selectedDirection == 'AUTO' ? 'Auto' : _selectedDirection}';
      headerIcon = Icons.badge_rounded;
      badgeColor = const Color(0xFF6366F1);
    } else if (_targetMode == PunchTargetMode.anyStaff) {
      headerTitle = 'Team Kiosk Scanner';
      headerSubtitle = 'Auto-Identify Any Staff · ${_selectedDirection == 'AUTO' ? 'Auto' : _selectedDirection}';
      headerIcon = Icons.group_rounded;
      badgeColor = const Color(0xFF0EA5E9);
    } else {
      // Personal mode
      headerTitle = userName;
      headerSubtitle = _isFieldDutyMode
          ? 'Field Duty · ${_selectedDirection == 'AUTO' ? 'Auto' : _selectedDirection}'
          : 'Office · ${_selectedDirection == 'AUTO' ? 'Auto' : _selectedDirection}';
      headerIcon = Icons.person_rounded;
      badgeColor = const Color(0xFF10B981);
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        // 1. Close Button
        GestureDetector(
          onTap: () => Navigator.of(context).pop(),
          child: Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.5),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white24, width: 1),
            ),
            child: const Icon(Icons.close_rounded, color: Colors.white, size: 20),
          ),
        ),

        // 2. Center Identity Pill (Tap to open Attendance Options)
        Flexible(
          child: GestureDetector(
            onTap: _isProcessingPunch ? null : () => _showAttendanceOptionsSheet(userName),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: _targetMode != PunchTargetMode.personal
                      ? badgeColor
                      : (_isFieldDutyMode ? const Color(0xFFF59E0B) : Colors.white24),
                  width: 1.2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: (_targetMode != PunchTargetMode.personal ? badgeColor : Colors.black)
                        .withValues(alpha: 0.35),
                    blurRadius: 10,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Avatar circle with status dot
                  Stack(
                    children: [
                      CircleAvatar(
                        radius: 12,
                        backgroundColor: badgeColor,
                        child: Icon(headerIcon, color: Colors.white, size: 13),
                      ),
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: _isFieldDutyMode ? const Color(0xFFF59E0B) : const Color(0xFF10B981),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.black, width: 1.2),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          headerTitle,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          headerSubtitle,
                          style: TextStyle(
                            color: _targetMode != PunchTargetMode.personal
                                ? const Color(0xFFC7D2FE)
                                : (_isFieldDutyMode ? const Color(0xFFFDE68A) : const Color(0xFF94A3B8)),
                            fontSize: 9.5,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: Colors.white70),
                ],
              ),
            ),
          ),
        ),

        // 3. Right Action Buttons: Flip Camera & Settings
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Switch Camera
            GestureDetector(
              onTap: _switchCamera,
              child: Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.5),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white24, width: 1),
                ),
                child: const Icon(Icons.flip_camera_ios_rounded, color: Colors.white, size: 18),
              ),
            ),
            const SizedBox(width: 8),
            // Options / Tune
            GestureDetector(
              onTap: _isProcessingPunch ? null : () => _showAttendanceOptionsSheet(userName),
              child: Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: (_isFieldDutyMode || _targetMode != PunchTargetMode.personal)
                      ? const Color(0xFF4F46E5).withValues(alpha: 0.8)
                      : Colors.black.withValues(alpha: 0.5),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: (_isFieldDutyMode || _targetMode != PunchTargetMode.personal)
                        ? const Color(0xFF818CF8)
                        : Colors.white24,
                    width: 1,
                  ),
                ),
                child: const Icon(Icons.tune_rounded, color: Colors.white, size: 18),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildBottomControls(String userName) {
    if (_scanState == FaceScanState.error) {
      return _buildErrorFeedbackCard();
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 1. Dynamic Hands-Free Status Capsule
        _buildDynamicStatusPill(),

        // 2. Unobtrusive Manual Trigger Link (Subtle fallback only)
        if (!_isProcessingPunch) ...[
          const SizedBox(height: 14),
          GestureDetector(
            onTap: _triggerBiometricPunch,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6.5),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white12, width: 0.8),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.touch_app_rounded, color: Colors.white60, size: 13),
                  SizedBox(width: 6),
                  Text(
                    'Tap here to punch manually',
                    style: TextStyle(color: Colors.white60, fontSize: 11, fontWeight: FontWeight.w500),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildDynamicStatusPill() {
    Color statusBg;
    Color statusFg;
    Color statusBorder;
    IconData statusIcon;
    String title;
    String subtitle;

    switch (_scanState) {
      case FaceScanState.faceDetected:
        statusBg = const Color(0xFF064E3B).withValues(alpha: 0.92);
        statusFg = const Color(0xFF34D399);
        statusBorder = const Color(0xFF10B981);
        statusIcon = Icons.check_circle_rounded;
        title = _lockProgressController.value >= 0.8
            ? 'Capturing Attendance...'
            : 'Face Detected! Hold steady...';
        subtitle = _targetMode == PunchTargetMode.anyStaff
            ? 'Auto-identifying employee in company roster'
            : 'Auto-marking attendance hands-free';
        break;
      case FaceScanState.capturing:
        statusBg = const Color(0xFF1E1B4B).withValues(alpha: 0.92);
        statusFg = const Color(0xFF818CF8);
        statusBorder = const Color(0xFF6366F1);
        statusIcon = Icons.fingerprint_rounded;
        title = 'Verifying Biometrics & Location...';
        subtitle = 'Matching with registered enterprise profile';
        break;
      case FaceScanState.multipleFaces:
        statusBg = const Color(0xFF78350F).withValues(alpha: 0.92);
        statusFg = const Color(0xFFFBBF24);
        statusBorder = const Color(0xFFF59E0B);
        statusIcon = Icons.group_rounded;
        title = 'Multiple Faces Detected';
        subtitle = 'Please ensure only one person is in frame';
        break;
      case FaceScanState.error:
        statusBg = const Color(0xFF7F1D1D).withValues(alpha: 0.92);
        statusFg = const Color(0xFFF87171);
        statusBorder = const Color(0xFFEF4444);
        statusIcon = Icons.error_rounded;
        title = 'Punch Failed';
        subtitle = _statusMessage;
        break;
      case FaceScanState.searching:
      default:
        statusBg = Colors.black.withValues(alpha: 0.75);
        statusFg = Colors.white;
        statusBorder = Colors.white24;
        statusIcon = Icons.face_rounded;
        title = 'Align your face in the oval';
        subtitle = _targetMode == PunchTargetMode.anyStaff
            ? 'Shared Kiosk: Any employee can scan'
            : 'Look directly at the screen to punch';
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      decoration: BoxDecoration(
        color: statusBg,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: statusBorder, width: 1.2),
        boxShadow: [
          BoxShadow(
            color: statusBorder.withValues(alpha: 0.25),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_isProcessingPunch)
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
            )
          else
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: statusFg.withValues(alpha: 0.15),
                shape: BoxShape.circle,
              ),
              child: Icon(statusIcon, color: statusFg, size: 20),
            ),
          const SizedBox(width: 12),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: statusFg,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.2,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.75),
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorFeedbackCard() {
    final isGpsError = _statusMessage.toLowerCase().contains('gps') ||
        _statusMessage.toLowerCase().contains('location') ||
        _statusMessage.toLowerCase().contains('geofence');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1B2E).withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFEF4444).withValues(alpha: 0.6), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFEF4444).withValues(alpha: 0.2),
            blurRadius: 16,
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
                  color: const Color(0xFFEF4444).withValues(alpha: 0.2),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  isGpsError ? Icons.location_off_rounded : Icons.error_outline_rounded,
                  color: const Color(0xFFF87171),
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isGpsError ? 'Location (GPS) Required' : 'Verification Issue',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _statusMessage,
                      style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 11.5),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              if (isGpsError) ...[
                // Action 1: Open system GPS settings directly
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      try {
                        await Geolocator.openLocationSettings();
                      } catch (_) {}
                    },
                    icon: const Icon(Icons.settings_rounded, size: 15),
                    label: const Text('Turn On GPS',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF38BDF8),
                      side: const BorderSide(color: Color(0xFF38BDF8)),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // Action 2: Switch to Field Duty
                if (!_isFieldDutyMode) ...[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        setState(() {
                          _isFieldDutyMode = true;
                          _scanState = FaceScanState.searching;
                          _statusMessage = 'Align your face inside the oval frame';
                        });
                        _startImageStream();
                      },
                      icon: const Icon(Icons.work_history_rounded, size: 15),
                      label: const Text('Field Duty',
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFFBBF24),
                        side: const BorderSide(color: Color(0xFFF59E0B)),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () {
                    setState(() {
                      _scanState = FaceScanState.searching;
                      _statusMessage = 'Align your face inside the oval frame';
                    });
                    _startImageStream();
                  },
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('Try Again', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _showAttendanceOptionsSheet(String userName) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (sheetCtx, setSheetState) {
            return Container(
              decoration: const BoxDecoration(
                color: Color(0xFF0F172A),
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              padding: EdgeInsets.only(
                top: 16,
                left: 20,
                right: 20,
                bottom: MediaQuery.of(sheetCtx).padding.bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Handle bar
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Header
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Attendance Mode & Settings',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                                color: Colors.white,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Select who is marking and location mode',
                              style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                            ),
                          ],
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close_rounded, color: Colors.white70),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),

                    // 1. Who is Punching? (Personal vs Shared vs Proxy)
                    const Text(
                      'ATTENDANCE TARGET MODE',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF64748B),
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Option A: Personal Mode
                    _buildTargetModeTile(
                      mode: PunchTargetMode.personal,
                      title: 'My Attendance ($userName)',
                      subtitle: 'Personal punch: Locks biometrics strictly to your account',
                      icon: Icons.person_rounded,
                      activeColor: const Color(0xFF10B981),
                      isSelected: _targetMode == PunchTargetMode.personal,
                      onTap: () {
                        setSheetState(() {
                          _targetMode = PunchTargetMode.personal;
                          _targetEmployee = null;
                        });
                        setState(() {
                          _targetMode = PunchTargetMode.personal;
                          _targetEmployee = null;
                        });
                      },
                    ),
                    const SizedBox(height: 8),

                    // Option B: Shared Team Kiosk Mode (Any Staff)
                    _buildTargetModeTile(
                      mode: PunchTargetMode.anyStaff,
                      title: 'Shared Team Scanner (Any Employee)',
                      subtitle: 'AI automatically matches any employee in the company roster',
                      icon: Icons.group_rounded,
                      activeColor: const Color(0xFF0EA5E9),
                      isSelected: _targetMode == PunchTargetMode.anyStaff,
                      onTap: () {
                        setSheetState(() {
                          _targetMode = PunchTargetMode.anyStaff;
                          _targetEmployee = null;
                        });
                        setState(() {
                          _targetMode = PunchTargetMode.anyStaff;
                          _targetEmployee = null;
                        });
                      },
                    ),
                    const SizedBox(height: 8),

                    // Option C: Specific Employee (Supervisor Proxy)
                    _buildTargetModeTile(
                      mode: PunchTargetMode.proxy,
                      title: _targetEmployee != null ? 'Proxy: ${_targetEmployee!.name}' : 'Select Specific Employee',
                      subtitle: 'Supervisor Mode: Mark attendance on behalf of a specific staff member',
                      icon: Icons.badge_rounded,
                      activeColor: const Color(0xFF6366F1),
                      isSelected: _targetMode == PunchTargetMode.proxy,
                      onTap: () {
                        Navigator.pop(ctx);
                        _showEmployeeSelectorSheet();
                      },
                    ),
                    const SizedBox(height: 18),

                    // 2. Punch Direction
                    const Text(
                      'PUNCH DIRECTION',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF64748B),
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white10),
                      ),
                      child: Row(
                        children: [
                          _buildSheetDirectionTab('AUTO', '⚡ Auto-Detect', sheetCtx, setSheetState),
                          _buildSheetDirectionTab('IN', '📥 Punch IN', sheetCtx, setSheetState),
                          _buildSheetDirectionTab('OUT', '📤 Punch OUT', sheetCtx, setSheetState),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),

                    // 3. Location Mode (Office Geofence vs Field Duty)
                    const Text(
                      'LOCATION & DUTY MODE',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF64748B),
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white10),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: _isFieldDutyMode
                                  ? const Color(0xFFF59E0B).withValues(alpha: 0.2)
                                  : const Color(0xFF10B981).withValues(alpha: 0.2),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              _isFieldDutyMode ? Icons.work_history_rounded : Icons.location_on_rounded,
                              color: _isFieldDutyMode ? const Color(0xFFFBBF24) : const Color(0xFF34D399),
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _isFieldDutyMode ? 'Field Staff On-Duty' : 'Office Geofence Active',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13,
                                  ),
                                ),
                                Text(
                                  _isFieldDutyMode
                                      ? 'GPS location tagging for external client visits / travel'
                                      : 'Enforces presence within registered plant/office radius',
                                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: _isFieldDutyMode,
                            activeThumbColor: const Color(0xFFF59E0B),
                            activeTrackColor: const Color(0xFFF59E0B).withValues(alpha: 0.4),
                            onChanged: (val) {
                              setSheetState(() => _isFieldDutyMode = val);
                              setState(() => _isFieldDutyMode = val);
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),

                    // 4. System Telemetry / Diagnostic Badge
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.04),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white10),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: _isFrOnline ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _isFrOnline
                                ? 'Facial Biometric Engine: Online ($_frTemplatesCount Enrolled)'
                                : 'Facial Biometric Engine: Offline',
                            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildTargetModeTile({
    required PunchTargetMode mode,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color activeColor,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isSelected ? activeColor.withValues(alpha: 0.12) : const Color(0xFF1E293B),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected ? activeColor : Colors.white10,
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: isSelected ? activeColor : Colors.white.withValues(alpha: 0.1),
              child: Icon(icon, color: Colors.white, size: 18),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: isSelected ? Colors.white : const Color(0xFFE2E8F0),
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10.5),
                  ),
                ],
              ),
            ),
            if (isSelected) Icon(Icons.check_circle_rounded, color: activeColor, size: 20),
          ],
        ),
      ),
    );
  }

  Widget _buildSheetDirectionTab(String direction, String label, BuildContext ctx, StateSetter setSheetState) {
    final isSelected = _selectedDirection == direction;
    Color activeColor = const Color(0xFF4F46E5);
    if (direction == 'IN') activeColor = const Color(0xFF059669);
    if (direction == 'OUT') activeColor = const Color(0xFFDC2626);

    return Expanded(
      child: GestureDetector(
        onTap: () {
          setSheetState(() => _selectedDirection = direction);
          setState(() => _selectedDirection = direction);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: isSelected ? activeColor : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              color: isSelected ? Colors.white : Colors.white70,
              fontSize: 11.5,
              fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  void _showEmployeeSelectorSheet() {
    final empProv = context.read<EmployeeProvider>();
    final allEmployees = empProv.employees;
    String query = '';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (sheetCtx, setSheetState) {
            final filtered = query.trim().isEmpty
                ? allEmployees
                : allEmployees.where((e) {
                    final q = query.toLowerCase().trim();
                    return e.name.toLowerCase().contains(q) ||
                        e.employeeCode.toLowerCase().contains(q) ||
                        e.department.toLowerCase().contains(q);
                  }).toList();

            return Container(
              height: MediaQuery.of(sheetCtx).size.height * 0.72,
              padding: EdgeInsets.only(
                top: 16,
                left: 18,
                right: 18,
                bottom: MediaQuery.of(sheetCtx).viewInsets.bottom + 16,
              ),
              child: Column(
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
                  const SizedBox(height: 14),
                  const Text(
                    'Select Attendance Target',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Select employee to punch attendance for (Supervisor Proxy mode)',
                    style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                  ),
                  const SizedBox(height: 12),

                  // Option 1: Myself
                  GestureDetector(
                    onTap: () {
                      setState(() {
                        _targetEmployee = null;
                        _targetMode = PunchTargetMode.personal;
                      });
                      Navigator.pop(ctx);
                    },
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: _targetEmployee == null ? const Color(0xFFEEF2FF) : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _targetEmployee == null ? const Color(0xFF6366F1) : const Color(0xFFE2E8F0),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: const Color(0xFF4F46E5),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(Icons.person_pin_rounded, color: Colors.white, size: 20),
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Myself (Personal Punch)',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                Text(
                                  'Punch attendance for your own authenticated account',
                                  style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                ),
                              ],
                            ),
                          ),
                          if (_targetEmployee == null)
                            const Icon(Icons.check_circle_rounded, color: Color(0xFF4F46E5), size: 20),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Search Field
                  TextField(
                    onChanged: (val) => setSheetState(() => query = val),
                    decoration: InputDecoration(
                      hintText: 'Search employee by name, ID (e.g. Sahil, EMP-757781)...',
                      hintStyle: const TextStyle(fontSize: 12),
                      prefixIcon: const Icon(Icons.search_rounded, size: 20, color: Color(0xFF64748B)),
                      filled: true,
                      fillColor: const Color(0xFFF1F5F9),
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Registered Employees List
                  Expanded(
                    child: filtered.isEmpty
                        ? const Center(
                            child: Text('No employees found matching search', style: TextStyle(color: Color(0xFF94A3B8))),
                          )
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (c, idx) {
                              final emp = filtered[idx];
                              final isSelected = _targetEmployee?.id == emp.id ||
                                  _targetEmployee?.employeeCode == emp.employeeCode;

                              return GestureDetector(
                                onTap: () {
                                  setState(() {
                                    _targetEmployee = emp;
                                    _targetMode = PunchTargetMode.proxy;
                                  });
                                  Navigator.pop(ctx);
                                },
                                child: Container(
                                  margin: const EdgeInsets.only(bottom: 6),
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: isSelected ? const Color(0xFFEEF2FF) : Colors.white,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: isSelected ? const Color(0xFF6366F1) : const Color(0xFFF1F5F9),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      CircleAvatar(
                                        radius: 18,
                                        backgroundColor: const Color(0xFFE2E8F0),
                                        child: Text(
                                          emp.name.isNotEmpty ? emp.name[0].toUpperCase() : 'E',
                                          style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF1E293B)),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    emp.name,
                                                    style: const TextStyle(
                                                        fontWeight: FontWeight.w800, fontSize: 13, color: Color(0xFF0F172A)),
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFF1F5F9),
                                                    borderRadius: BorderRadius.circular(4),
                                                  ),
                                                  child: Text(
                                                    emp.employeeCode,
                                                    style: const TextStyle(
                                                      fontSize: 9.5,
                                                      fontWeight: FontWeight.w800,
                                                      fontFamily: 'monospace',
                                                      color: Color(0xFF475569),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            Text(
                                              '${emp.designation} · ${emp.department}',
                                              style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (isSelected)
                                        const Icon(Icons.check_circle_rounded, color: Color(0xFF4F46E5), size: 18),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSuccessOverlay(String userName) {
    final direction = _punchResult?['direction'] ?? _selectedDirection;
    final isOut = direction.toString().toUpperCase() == 'OUT';
    final nowStr = DateFormat('hh:mm:ss a').format(DateTime.now());
    final employeeName = _punchResult?['employeeName'] ?? (_targetEmployee?.name ?? userName);
    final employeeId = _punchResult?['employeeId'] ?? (_targetEmployee?.employeeCode ?? '');
    final markedBy = _punchResult?['markedBy'];
    final isProxy = (markedBy is Map && markedBy['isProxyDevice'] == true) ||
        (_targetEmployee != null && _targetEmployee!.name.toLowerCase().trim() != userName.toLowerCase().trim());
    final proxyUser = (markedBy is Map ? markedBy['userName'] : null) ?? userName;
    final message = _punchResult?['message']?.toString();

    return Container(
      color: Colors.black.withValues(alpha: 0.90),
      padding: const EdgeInsets.all(22),
      alignment: Alignment.center,
      child: Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(
            color: isOut ? const Color(0xFFEF4444) : const Color(0xFF10B981),
            width: 2,
          ),
          boxShadow: [
            BoxShadow(
              color: (isOut ? const Color(0xFFEF4444) : const Color(0xFF10B981)).withValues(alpha: 0.4),
              blurRadius: 36,
              spreadRadius: 4,
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Animated Checkmark Icon
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: isOut
                      ? [const Color(0xFFDC2626), const Color(0xFFEF4444)]
                      : [const Color(0xFF059669), const Color(0xFF10B981)],
                ),
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: (isOut ? const Color(0xFFEF4444) : const Color(0xFF10B981)).withValues(alpha: 0.5),
                    blurRadius: 20,
                  ),
                ],
              ),
              child: const Icon(Icons.check_rounded, color: Colors.white, size: 48),
            ),
            const SizedBox(height: 18),

            Text(
              'BIOMETRIC FACE VERIFIED',
              style: TextStyle(
                color: isOut ? const Color(0xFFF87171) : const Color(0xFF10B981),
                fontSize: 12,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.4,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              isOut ? 'Punch OUT Recorded' : 'Punch IN Recorded',
              style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 12),

            // Employee Card
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white12),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.person_rounded, size: 18, color: Color(0xFF93C5FD)),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      employeeName.toString(),
                      style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w800),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (employeeId.toString().isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E293B),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        employeeId.toString(),
                        style: const TextStyle(
                          color: Color(0xFF93C5FD),
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),

            // Proxy Device Attribution Badge
            if (isProxy) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF3B82F6).withValues(alpha: 0.4)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.phonelink_ring_rounded, size: 14, color: Color(0xFF60A5FA)),
                    const SizedBox(width: 7),
                    Text(
                      'Marked via: $proxyUser (Device Owner)',
                      style: const TextStyle(color: Color(0xFF93C5FD), fontSize: 11, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ],

            // Geofence / Field Duty Status Badge
            Builder(builder: (ctx) {
              final isGeofenceVerified = _punchResult?['isGeofenceVerified'] == true;
              final isFieldDuty = _punchResult?['isFieldDuty'] == true;
              final matchedPlant = _punchResult?['matchedPlantName'];
              final distMeters = _punchResult?['distanceFromPlantMeters'];

              return Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                  decoration: BoxDecoration(
                    color: isFieldDuty
                        ? const Color(0xFF78350F).withValues(alpha: 0.5)
                        : (isGeofenceVerified
                            ? const Color(0xFF064E3B).withValues(alpha: 0.5)
                            : const Color(0xFF1E293B)),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isFieldDuty
                          ? const Color(0xFFF59E0B)
                          : (isGeofenceVerified ? const Color(0xFF10B981) : Colors.white24),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isFieldDuty
                            ? Icons.work_history_rounded
                            : (isGeofenceVerified ? Icons.verified_rounded : Icons.location_on_rounded),
                        size: 15,
                        color: isFieldDuty
                            ? const Color(0xFFFBBF24)
                            : (isGeofenceVerified ? const Color(0xFF34D399) : const Color(0xFF94A3B8)),
                      ),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          isFieldDuty
                              ? 'Field Staff On-Duty (GPS Tagged)'
                              : (isGeofenceVerified
                                  ? 'Geofence Verified: ${matchedPlant ?? 'Plant Premises'}'
                                  : (distMeters != null ? 'Outside Geofence: ${distMeters}m' : 'GPS Location Recorded')),
                          style: TextStyle(
                            color: isFieldDuty
                                ? const Color(0xFFFEF3C7)
                                : (isGeofenceVerified ? const Color(0xFFA7F3D0) : const Color(0xFFCBD5E1)),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),

            if (message != null && message.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5, fontWeight: FontWeight.w500),
              ),
            ],
            const SizedBox(height: 16),

            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Timestamp:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                  Text(nowStr, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12.5)),
                ],
              ),
            ),
            const SizedBox(height: 20),

            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => Navigator.of(context).pop(true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: isOut ? const Color(0xFFEF4444) : const Color(0xFF10B981),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: const Text('Done', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Single mathematical ellipse painter:
/// The cutout mask and the reticle frame use the EXACT SAME [ovalRect],
/// completely eliminating any mismatched circles or coordinate divergence.
class _BiometricReticlePainter extends CustomPainter {
  final Rect ovalRect;
  final double lockProgress; // 0.0 to 1.0
  final FaceScanState scanState;
  final Color primaryColor;

  _BiometricReticlePainter({
    required this.ovalRect,
    required this.lockProgress,
    required this.scanState,
    required this.primaryColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Draw Vignette Mask (Dark outside, perfectly clear inside the oval)
    final maskPath = Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height))
      ..addOval(ovalRect)
      ..fillType = PathFillType.evenOdd;

    final maskPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.52)
      ..style = PaintingStyle.fill;
    canvas.drawPath(maskPath, maskPaint);

    // 2. Base Oval Track (drawn on the exact same ovalRect)
    final basePaint = Paint()
      ..color = primaryColor.withValues(alpha: scanState == FaceScanState.faceDetected ? 0.35 : 0.40)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    canvas.drawOval(ovalRect, basePaint);

    // 3. Corner Biometric Brackets (4 accent notches along the exact ovalRect)
    final bracketPaint = Paint()
      ..color = primaryColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;

    const bracketSpan = 0.28; // radians
    canvas.drawArc(ovalRect, -math.pi * 0.75 - bracketSpan / 2, bracketSpan, false, bracketPaint);
    canvas.drawArc(ovalRect, -math.pi * 0.25 - bracketSpan / 2, bracketSpan, false, bracketPaint);
    canvas.drawArc(ovalRect, math.pi * 0.25 - bracketSpan / 2, bracketSpan, false, bracketPaint);
    canvas.drawArc(ovalRect, math.pi * 0.75 - bracketSpan / 2, bracketSpan, false, bracketPaint);

    // 4. Lock Progress Arc (sweeps smoothly around full oval when face is detected)
    if (lockProgress > 0.0) {
      // Outer neon glow
      final glowPaint = Paint()
        ..color = primaryColor.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6.0
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
      canvas.drawArc(ovalRect, -math.pi / 2, 2 * math.pi * lockProgress, false, glowPaint);

      // Solid progress stroke
      final progressPaint = Paint()
        ..color = primaryColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.5
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(ovalRect, -math.pi / 2, 2 * math.pi * lockProgress, false, progressPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _BiometricReticlePainter oldDelegate) {
    return oldDelegate.ovalRect != ovalRect ||
        oldDelegate.lockProgress != lockProgress ||
        oldDelegate.scanState != scanState ||
        oldDelegate.primaryColor != primaryColor;
  }
}

class _OvalClipper extends CustomClipper<Path> {
  final Rect ovalRect;
  _OvalClipper(this.ovalRect);

  @override
  Path getClip(Size size) {
    return Path()..addOval(ovalRect);
  }

  @override
  bool shouldReclip(covariant _OvalClipper oldClipper) {
    return oldClipper.ovalRect != ovalRect;
  }
}

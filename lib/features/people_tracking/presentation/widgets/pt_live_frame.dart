import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../models/people_tracking_models.dart';
import '../../../../providers/people_tracking_provider.dart';
import '../pt_ui.dart';

/// Polls `GET /cameras/:id/frame` and paints the latest frame.
///
/// The edge pushes a still frame every ~1-2s (there is no RTSP/HLS relay on the
/// server), so a short poll interval gives a near-live feed. Requests never
/// overlap, polling stops when the widget is disposed (e.g. scrolled off a
/// grid), and pauses while the app is in the background.
class PtLiveFrame extends StatefulWidget {
  final String cameraId;
  final Duration interval;
  final BoxFit fit;
  final ValueChanged<PtCameraFrame>? onFrame;

  /// Reports whether an actual frame is currently being painted (true) vs a
  /// placeholder (false). Lets the monitor-wall tile show "LIVE" vs "NO SIGNAL".
  final ValueChanged<bool>? onFrameState;
  final Widget Function(BuildContext context, PtCameraFrame? frame)? placeholderBuilder;

  const PtLiveFrame({
    super.key,
    required this.cameraId,
    this.interval = const Duration(seconds: 2),
    this.fit = BoxFit.cover,
    this.onFrame,
    this.onFrameState,
    this.placeholderBuilder,
  });

  @override
  State<PtLiveFrame> createState() => _PtLiveFrameState();
}

class _PtLiveFrameState extends State<PtLiveFrame> with WidgetsBindingObserver {
  Timer? _timer;
  bool _inFlight = false;
  bool _paused = false;
  PtCameraFrame? _frame;
  String? _lastImage; // keep the last good image when a poll returns none

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tick();
    _timer = Timer.periodic(widget.interval, (_) => _tick());
  }

  @override
  void didUpdateWidget(covariant PtLiveFrame old) {
    super.didUpdateWidget(old);
    if (old.cameraId != widget.cameraId || old.interval != widget.interval) {
      _timer?.cancel();
      _frame = null;
      _lastImage = null;
      _tick();
      _timer = Timer.periodic(widget.interval, (_) => _tick());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _paused = state != AppLifecycleState.resumed;
    if (!_paused) _tick();
  }

  Future<void> _tick() async {
    if (_inFlight || _paused || !mounted) return;
    _inFlight = true;
    try {
      final f = await context.read<PeopleTrackingProvider>().fetchCameraFrame(widget.cameraId);
      if (!mounted || f == null) return;
      setState(() {
        _frame = f;
        if (f.frame != null) _lastImage = f.frame;
      });
      widget.onFrame?.call(f);
    } finally {
      _inFlight = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool _reportedState = false;

  @override
  Widget build(BuildContext context) {
    final placeholder = widget.placeholderBuilder?.call(context, _frame) ?? _defaultPlaceholder();
    // Auth failures must not show a stale frame as if it were live.
    final showImage = _lastImage != null && !(_frame?.authFailure ?? false);
    if (showImage != _reportedState && widget.onFrameState != null) {
      _reportedState = showImage;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onFrameState?.call(showImage);
      });
    }
    return PtFrameImage(
      frame: showImage ? _lastImage : null,
      fit: widget.fit,
      placeholder: placeholder,
    );
  }

  Widget _defaultPlaceholder() {
    return Container(
      color: const Color(0xFF0F172A),
      alignment: Alignment.center,
      child: _frame == null
          ? const SizedBox(
              width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white54))
          : const Icon(Icons.videocam_off_rounded, color: Colors.white38, size: 28),
    );
  }
}

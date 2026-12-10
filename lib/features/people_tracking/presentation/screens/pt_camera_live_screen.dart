import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../models/people_tracking_models.dart';
import '../../../../providers/auth_provider.dart';
import '../../../../providers/people_tracking_provider.dart';
import '../pt_ui.dart';
import '../widgets/pt_camera_form_sheet.dart';
import '../widgets/pt_detection_widgets.dart';
import '../widgets/pt_live_frame.dart';

/// Full-screen live view for one camera: near-live frame feed, 24h stream
/// reliability, today's detections from this camera and stream telemetry.
class PtCameraLiveScreen extends StatefulWidget {
  final PtCamera camera;
  const PtCameraLiveScreen({super.key, required this.camera});

  @override
  State<PtCameraLiveScreen> createState() => _PtCameraLiveScreenState();
}

class _PtCameraLiveScreenState extends State<PtCameraLiveScreen> {
  late PtCamera _camera;
  PtCameraFrame? _frame;
  bool _hasImage = false;
  PtCameraDowntime? _downtime;
  List<PtEvent> _events = const [];
  bool _loadingDetails = true;
  bool _fullscreen = false;

  @override
  void initState() {
    super.initState();
    _camera = widget.camera;
    _loadDetails();
  }

  Future<void> _loadDetails() async {
    final pt = context.read<PeopleTrackingProvider>();
    setState(() => _loadingDetails = true);
    final results = await Future.wait([
      pt.fetchDowntime(_camera.id),
      pt.fetchCameraEvents(_camera),
    ]);
    if (!mounted) return;
    setState(() {
      _downtime = results[0] as PtCameraDowntime?;
      _events = results[1] as List<PtEvent>;
      _loadingDetails = false;
    });
  }

  Future<void> _edit() async {
    final saved = await PtCameraFormSheet.show(context, camera: _camera);
    if (saved == true && mounted) {
      final pt = context.read<PeopleTrackingProvider>();
      final updated = pt.cameras.where((c) => c.id == _camera.id);
      if (updated.isNotEmpty) setState(() => _camera = updated.first);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Camera updated')));
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove camera?'),
        content: Text('"${_camera.name}" will stop appearing on the monitor wall. Past detections are kept.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.error, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final res = await context.read<PeopleTrackingProvider>().deleteCamera(_camera.id);
    if (!mounted) return;
    if (res['success'] == true) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${_camera.name} removed')));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res['error'].toString())));
    }
  }

  void _toggleFullscreen() {
    setState(() => _fullscreen = !_fullscreen);
    if (_fullscreen) {
      SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  @override
  void dispose() {
    if (_fullscreen) {
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  PtCameraHealth get _liveHealth {
    final f = _frame;
    if (f == null) return _camera.health;
    if (f.authFailure) return PtCameraHealth.authFailure;
    // Only call it LIVE when a frame is actually being painted; an online
    // camera with no frame yet is reported as frame-loss ("NO SIGNAL").
    if (f.isLive && _hasImage) return PtCameraHealth.live;
    if (f.isOnline) return PtCameraHealth.frameLoss;
    return PtCameraHealth.offline;
  }

  Widget _feed({required bool fullscreen}) {
    final live = _liveHealth;
    final h = live == PtCameraHealth.frameLoss && _frame?.isOnline == true && !_hasImage
        ? const PtHealthStyle('NO SIGNAL', Color(0xFFF59E0B), Icons.wifi_tethering_error_rounded)
        : PtHealthStyle.of(live);
    return Stack(
      fit: StackFit.expand,
      children: [
        Container(color: Colors.black),
        PtLiveFrame(
          cameraId: _camera.id,
          interval: const Duration(milliseconds: 1500),
          fit: BoxFit.contain,
          onFrame: (f) {
            if (mounted) setState(() => _frame = f);
          },
          onFrameState: (hasImage) {
            if (mounted && hasImage != _hasImage) setState(() => _hasImage = hasImage);
          },
          placeholderBuilder: (ctx, f) => _offlinePlaceholder(f),
        ),
        // HUD: name (top-left), status (top-right)
        Positioned(
          left: 10,
          top: 10,
          child: _hudChip(
            Text(
              '${_camera.name} · ${_camera.directionLabel}',
              style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800),
            ),
          ),
        ),
        Positioned(
          right: 10,
          top: 10,
          child: _hudChip(Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(h.icon, size: 9, color: h.color),
              const SizedBox(width: 5),
              Text(h.label, style: TextStyle(color: h.color, fontSize: 10.5, fontWeight: FontWeight.w900)),
            ],
          )),
        ),
        Positioned(
          left: 10,
          bottom: 10,
          child: _hudChip(Text(
            _frame?.lastFrameAt == null ? 'Waiting for frame…' : 'Frame ${PtFmt.timeSec(_frame!.lastFrameAt)} IST',
            style: kPtMono.copyWith(color: Colors.white70, fontSize: 10.5, fontWeight: FontWeight.w700),
          )),
        ),
        Positioned(
          right: 4,
          bottom: 4,
          child: IconButton(
            tooltip: fullscreen ? 'Exit full screen' : 'Full screen',
            icon: Icon(fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded, color: Colors.white),
            onPressed: _toggleFullscreen,
          ),
        ),
      ],
    );
  }

  Widget _hudChip(Widget child) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(6)),
        child: child,
      );

  Widget _offlinePlaceholder(PtCameraFrame? f) {
    if (f == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white54));
    }
    final auth = f.authFailure;
    // Reachable camera that simply has no frame yet (edge AI node idle).
    final noSignal = f.isOnline && !auth;
    final IconData icon = auth
        ? Icons.lock_rounded
        : (noSignal ? Icons.wifi_tethering_error_rounded : Icons.videocam_off_rounded);
    final String title = auth
        ? 'Camera rejected the credentials (401)'
        : (noSignal ? 'No signal from edge' : 'Video stream offline');
    final String detail = auth
        ? 'Update the username / password for this camera.'
        : (noSignal
            ? 'The camera is reachable but the edge AI node is not pushing frames yet.'
            : (f.frameLossDurationSec > 0
                ? 'No frames for ${PtFmt.seconds(f.frameLossDurationSec)} · ${f.offlineReason ?? 'Heartbeat timeout'}'
                : (f.offlineReason ?? 'The edge node has not pushed a frame yet.')));
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppUi.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white54, size: 36),
            const SizedBox(height: AppUi.sm),
            Text(title, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            Text(detail, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60, fontSize: 11.5)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canManage = context.watch<AuthProvider>().rbac.canManageCameras;

    if (_fullscreen) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _toggleFullscreen();
        },
        child: Scaffold(backgroundColor: Colors.black, body: SafeArea(child: _feed(fullscreen: true))),
      );
    }

    return Scaffold(
      backgroundColor: AppUi.canvas(context),
      appBar: AppBar(
        title: Text(_camera.name, style: const TextStyle(fontSize: AppUi.tHeading, fontWeight: FontWeight.w800)),
        actions: [
          IconButton(tooltip: 'Refresh details', icon: const Icon(Icons.refresh_rounded), onPressed: _loadDetails),
          if (canManage)
            PopupMenuButton<String>(
              onSelected: (v) => v == 'edit' ? _edit() : _delete(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: ListTile(leading: Icon(Icons.edit_rounded), title: Text('Edit camera'))),
                PopupMenuItem(
                  value: 'delete',
                  child: ListTile(
                    leading: Icon(Icons.delete_outline_rounded, color: AppTheme.error),
                    title: Text('Remove camera', style: TextStyle(color: AppTheme.error)),
                  ),
                ),
              ],
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadDetails,
        child: ListView(
          padding: const EdgeInsets.only(bottom: AppUi.xxl),
          children: [
            AspectRatio(aspectRatio: 16 / 9, child: _feed(fullscreen: false)),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppUi.md, AppUi.md, AppUi.md, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _reliabilityCard(),
                  const SizedBox(height: AppUi.md),
                  AppUi.sectionLabel(context, "Today's detections on this camera"),
                  if (_loadingDetails && _events.isEmpty)
                    const Padding(padding: EdgeInsets.all(AppUi.lg), child: Center(child: CircularProgressIndicator()))
                  else if (_events.isEmpty)
                    Container(
                      padding: AppUi.cardPad,
                      decoration: AppUi.card(context),
                      child: Text('No faces recognised on this camera today.',
                          style: TextStyle(fontSize: AppUi.tBody, color: AppUi.textSecondary(context))),
                    )
                  else
                    ..._events.map((e) => Padding(
                          padding: const EdgeInsets.only(bottom: AppUi.sm),
                          child: PtEventTile(event: e, onTap: () => showPtEventSheet(context, e)),
                        )),
                  const SizedBox(height: AppUi.md),
                  AppUi.sectionLabel(context, 'Stream telemetry'),
                  _telemetryCard(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _reliabilityCard() {
    final d = _downtime;
    return Container(
      padding: AppUi.cardPad,
      decoration: AppUi.card(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.monitor_heart_outlined, size: 16, color: kPtAccent),
              const SizedBox(width: 6),
              const Text('24h stream reliability', style: TextStyle(fontSize: AppUi.tTitle, fontWeight: FontWeight.w800)),
              const Spacer(),
              if (d != null)
                Text('${d.uptimePercentage.toStringAsFixed(1)}%',
                    style: kPtMono.copyWith(
                      fontSize: AppUi.tHeading,
                      fontWeight: FontWeight.w900,
                      color: d.uptimePercentage >= 95
                          ? AppTheme.success
                          : (d.uptimePercentage >= 60 ? AppTheme.warning : AppTheme.error),
                    )),
            ],
          ),
          const SizedBox(height: AppUi.sm),
          if (d == null)
            Text(_loadingDetails ? 'Loading…' : 'Reliability data unavailable.',
                style: TextStyle(fontSize: AppUi.tBody, color: AppUi.textSecondary(context)))
          else ...[
            SizedBox(
              height: 34,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: d.buckets.map((b) {
                  final c = b.uptimePct >= 95 ? AppTheme.success : (b.uptimePct >= 60 ? AppTheme.warning : AppTheme.error);
                  return Expanded(
                    child: Tooltip(
                      message: '${PtFmt.time(b.timestamp)} · ${b.uptimePct}% up',
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 1),
                        height: 8 + 26 * (b.uptimePct / 100),
                        decoration: BoxDecoration(
                          color: c.withValues(alpha: b.isCurrent ? 1 : 0.75),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Text('24h ago', style: TextStyle(fontSize: 9.5, color: AppUi.textMuted(context))),
                const Spacer(),
                Text('now', style: TextStyle(fontSize: 9.5, color: AppUi.textMuted(context))),
              ],
            ),
            const SizedBox(height: AppUi.sm),
            Text(
              'Downtime ${d.totalDowntimeMinutes} min · ${d.incidents.length} incident${d.incidents.length == 1 ? '' : 's'}',
              style: TextStyle(fontSize: AppUi.tCaption, color: AppUi.textSecondary(context), fontWeight: FontWeight.w700),
            ),
            ...d.incidents.take(5).map((i) => Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      Icon(i.isOngoing ? Icons.error_rounded : Icons.check_circle_outline_rounded,
                          size: 14, color: i.isOngoing ? AppTheme.error : AppTheme.success),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${PtFmt.dateTime(i.startedAt)} · ${i.durationMinutes}m${i.isOngoing ? ' (ongoing)' : ''}',
                          style: kPtMono.copyWith(fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                )),
          ],
        ],
      ),
    );
  }

  Widget _telemetryCard() {
    final c = _camera;
    final rows = <(String, String)>[
      ('Location', c.location),
      ('Direction role', c.classification),
      ('Address', c.ipAddress.isEmpty ? '—' : '${c.ipAddress}:${c.port}'),
      ('Source', c.sourceType == 'NVR_MULTIPLEX' ? 'NVR channel ${c.nvrChannel ?? ''}' : 'Direct camera'),
      if (c.manufacturer.isNotEmpty) ('Make / model', '${c.manufacturer} ${c.model}'.trim()),
      if (c.resolution.isNotEmpty || c.fps > 0) ('Resolution', '${c.resolution}${c.fps > 0 ? ' @ ${c.fps} fps' : ''}'),
      if (_frame?.networkLatencyMs != null) ('Network latency', '${_frame!.networkLatencyMs} ms'),
      if (c.rtspUrl.isNotEmpty) ('RTSP', c.rtspUrl),
    ];
    return Container(
      padding: AppUi.cardPad,
      decoration: AppUi.card(context),
      child: Column(
        children: rows
            .map((r) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 120,
                        child: Text(r.$1,
                            style: TextStyle(fontSize: AppUi.tBody, color: AppUi.textSecondary(context), fontWeight: FontWeight.w600)),
                      ),
                      Expanded(
                        child: Text(r.$2,
                            style: kPtMono.copyWith(fontSize: AppUi.tBody, fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ),
                ))
            .toList(),
      ),
    );
  }
}

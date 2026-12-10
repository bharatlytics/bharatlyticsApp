import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../models/people_tracking_models.dart';
import '../../../../providers/auth_provider.dart';
import '../../../../providers/people_tracking_provider.dart';
import '../pt_ui.dart';
import '../screens/pt_camera_live_screen.dart';
import '../widgets/pt_camera_form_sheet.dart';
import '../widgets/pt_common.dart';
import '../widgets/pt_live_frame.dart';

/// Live camera monitor wall (2-column grid of near-live thumbnails).
class PtCamerasSection extends StatefulWidget {
  const PtCamerasSection({super.key});

  @override
  State<PtCamerasSection> createState() => _PtCamerasSectionState();
}

class _PtCamerasSectionState extends State<PtCamerasSection> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final pt = context.watch<PeopleTrackingProvider>();
    final canManage = context.watch<AuthProvider>().rbac.canManageCameras;
    final all = pt.cameras;
    final filter = pt.cameraFilter;
    final q = _query.toLowerCase();

    final cams = all.where((c) {
      if (filter == 'live' && !c.isLive) return false;
      if (filter == 'offline' && c.isLive) return false;
      if (q.isEmpty) return true;
      return c.name.toLowerCase().contains(q) || c.location.toLowerCase().contains(q) || c.ipAddress.contains(q);
    }).toList();

    final liveCount = all.where((c) => c.isLive).length;
    final offlineCount = all.length - liveCount;

    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: () => pt.fetchCameras(),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(AppUi.md, AppUi.md, AppUi.md, 0),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    if (pt.camerasError != null)
                      PtErrorBanner(message: pt.camerasError!, onRetry: () => pt.fetchCameras()),
                    if (offlineCount > 0) _outageBanner(context, pt, offlineCount, all.length),
                    TextField(
                      onChanged: (v) => setState(() => _query = v.trim()),
                      decoration: InputDecoration(
                        hintText: 'Search camera, location or IP',
                        prefixIcon: const Icon(Icons.search_rounded, size: 20),
                        isDense: true,
                        filled: true,
                        fillColor: AppUi.surface(context),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppUi.rLg),
                          borderSide: BorderSide(color: AppUi.border(context)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppUi.rLg),
                          borderSide: BorderSide(color: AppUi.border(context)),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppUi.sm),
                    PtFilterChips(
                      options: {
                        'all': 'All (${all.length})',
                        'live': 'Live ($liveCount)',
                        'offline': 'Offline ($offlineCount)',
                      },
                      selected: filter,
                      onSelected: pt.setCameraFilter,
                    ),
                    const SizedBox(height: AppUi.sm),
                    if (pt.camerasSyncedAt != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppUi.sm),
                        child: Text('Status synced ${PtFmt.ago(pt.camerasSyncedAt)} · tap a feed for live view',
                            style: TextStyle(fontSize: 10.5, color: AppUi.textMuted(context), fontWeight: FontWeight.w600)),
                      ),
                  ]),
                ),
              ),
              if (pt.camerasLoading && all.isEmpty)
                const SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator()))
              else if (cams.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: AppUi.emptyState(
                    icon: Icons.videocam_off_outlined,
                    color: kPtAccent,
                    title: all.isEmpty ? 'No cameras connected' : 'No cameras match',
                    subtitle: all.isEmpty
                        ? (canManage ? 'Connect your first IP camera to start tracking.' : 'Ask your administrator to connect cameras.')
                        : 'Try a different filter or search.',
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(AppUi.md, 0, AppUi.md, 96),
                  sliver: SliverGrid(
                    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 260,
                      mainAxisSpacing: AppUi.sm,
                      crossAxisSpacing: AppUi.sm,
                      childAspectRatio: 0.98,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (ctx, i) => PtCameraTile(camera: cams[i]),
                      childCount: cams.length,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (canManage)
          Positioned(
            right: AppUi.lg,
            bottom: AppUi.lg + MediaQuery.of(context).padding.bottom,
            child: FloatingActionButton.extended(
              heroTag: 'pt_add_camera',
              backgroundColor: kPtAccent,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add_a_photo_rounded),
              label: const Text('Add camera', style: TextStyle(fontWeight: FontWeight.w800)),
              onPressed: () async {
                final saved = await PtCameraFormSheet.show(context);
                if (saved == true && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Camera connected')));
                }
              },
            ),
          ),
      ],
    );
  }

  Widget _outageBanner(BuildContext context, PeopleTrackingProvider pt, int offline, int total) {
    final critical = offline == total;
    final color = critical ? AppTheme.error : AppTheme.warning;
    return Container(
      margin: const EdgeInsets.only(bottom: AppUi.md),
      padding: AppUi.cardPad,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppUi.rLg),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Icon(critical ? Icons.gpp_bad_rounded : Icons.warning_amber_rounded, color: color),
          const SizedBox(width: AppUi.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(critical ? 'ALL CAMERAS OFFLINE' : 'CCTV STREAM OUTAGE',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: color, letterSpacing: 0.4)),
                Text('$offline of $total feeds are not delivering frames. Tracking data may be incomplete.',
                    style: TextStyle(fontSize: AppUi.tCaption, color: AppUi.textSecondary(context))),
              ],
            ),
          ),
          TextButton(
            onPressed: () => pt.setCameraFilter('offline'),
            child: const Text('Show'),
          ),
        ],
      ),
    );
  }
}

/// One feed on the monitor wall. Live cameras poll a fresh frame every 6s;
/// offline cameras don't poll (they show the outage reason instead).
class PtCameraTile extends StatefulWidget {
  final PtCamera camera;
  const PtCameraTile({super.key, required this.camera});

  @override
  State<PtCameraTile> createState() => _PtCameraTileState();
}

class _PtCameraTileState extends State<PtCameraTile> {
  // Whether a frame is actually being painted. The camera can report "online"
  // while the edge AI node has not pushed a frame yet — in that case the badge
  // reads "NO SIGNAL" rather than a misleading green "LIVE".
  bool _hasImage = false;

  PtCamera get camera => widget.camera;

  /// Badge reflects what the user actually sees on the tile.
  PtHealthStyle get _badge {
    final c = camera;
    if (c.authFailure) return PtHealthStyle.of(PtCameraHealth.authFailure);
    if (!c.isOnline) return PtHealthStyle.of(PtCameraHealth.offline);
    if (_hasImage) return const PtHealthStyle('LIVE', Color(0xFF10B981), Icons.circle);
    return const PtHealthStyle('NO SIGNAL', Color(0xFFF59E0B), Icons.wifi_tethering_error_rounded);
  }

  @override
  Widget build(BuildContext context) {
    final c = camera;
    final h = _badge;
    final showBorder = !(c.isOnline && _hasImage);
    return Material(
      color: AppUi.surface(context),
      borderRadius: BorderRadius.circular(AppUi.rLg),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => PtCameraLiveScreen(camera: c)),
        ),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppUi.rLg),
            border: Border.all(color: showBorder ? h.color.withValues(alpha: 0.5) : AppUi.border(context)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 16 / 10,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (c.isLive || c.hasFrame)
                      PtLiveFrame(
                        key: ValueKey('tile_${c.id}'),
                        cameraId: c.id,
                        interval: const Duration(seconds: 6),
                        onFrameState: (hasImage) {
                          if (hasImage != _hasImage) setState(() => _hasImage = hasImage);
                        },
                        placeholderBuilder: (_, f) => _offline(h, c),
                      )
                    else
                      _offline(h, c),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(5)),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(_badge.icon, size: 8, color: _badge.color),
                            const SizedBox(width: 4),
                            Text(_badge.label, style: TextStyle(color: _badge.color, fontSize: 9, fontWeight: FontWeight.w900)),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(5)),
                        child: Text(c.directionLabel,
                            style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w900)),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(AppUi.sm, 6, AppUi.sm, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
                    Text(
                      !c.isOnline
                          ? (c.offlineReason ?? (c.authFailure ? 'Authentication failed' : 'No heartbeat'))
                          : (_hasImage
                              ? c.location
                              : 'Online · waiting for edge frames'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: (c.isOnline && _hasImage) ? AppUi.textSecondary(context) : _badge.color,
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

  Widget _offline(PtHealthStyle h, PtCamera c) => Container(
        color: const Color(0xFF0F172A),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(c.authFailure ? Icons.lock_rounded : Icons.videocam_off_rounded, color: Colors.white38, size: 24),
            if (c.frameLossDurationSec > 0) ...[
              const SizedBox(height: 4),
              Text('Down ${PtFmt.seconds(c.frameLossDurationSec)}',
                  style: kPtMono.copyWith(color: Colors.white54, fontSize: 10, fontWeight: FontWeight.w700)),
            ],
          ],
        ),
      );
}

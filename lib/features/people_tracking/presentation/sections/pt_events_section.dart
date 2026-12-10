import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_ui.dart';
import '../../../../models/people_tracking_models.dart';
import '../../../../providers/people_tracking_provider.dart';
import '../pt_ui.dart';
import '../widgets/pt_common.dart';
import '../widgets/pt_detection_widgets.dart';

/// Raw face-recognition detections log with search, camera and direction filters.
class PtEventsSection extends StatefulWidget {
  const PtEventsSection({super.key});

  @override
  State<PtEventsSection> createState() => _PtEventsSectionState();
}

class _PtEventsSectionState extends State<PtEventsSection> {
  late final TextEditingController _searchCtrl;
  Timer? _debounce;
  String _direction = 'all';
  String? _cameraId;

  @override
  void initState() {
    super.initState();
    final pt = context.read<PeopleTrackingProvider>();
    _searchCtrl = TextEditingController(text: pt.eventSearch);
    _cameraId = pt.eventCameraId;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _reload({bool silent = false}) => context
      .read<PeopleTrackingProvider>()
      // Camera filtering is done client-side (events reference cameras by id,
      // name or IP inconsistently), so we never pass cameraId to the server.
      .fetchEvents(silent: silent, search: _searchCtrl.text, cameraId: '');

  void _onSearch(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _reload);
  }

  bool _matches(PtEvent e) {
    if (_cameraId != null) {
      final pt = context.read<PeopleTrackingProvider>();
      final cam = pt.cameras.where((c) => c.id == _cameraId);
      if (cam.isNotEmpty && !PeopleTrackingProvider.eventMatchesCamera(e, cam.first)) return false;
    }
    switch (_direction) {
      case 'IN':
      case 'OUT':
        return e.direction == _direction;
      case 'alerts':
        return e.isEscalation || e.isWatchlist;
      case 'visitors':
        return e.isVisitor;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final pt = context.watch<PeopleTrackingProvider>();
    // Counts reflect the active camera filter (but not the direction chip, so
    // each chip shows its own total).
    final scoped = _cameraId == null
        ? pt.events
        : pt.events.where((e) {
            final cam = pt.cameras.where((c) => c.id == _cameraId);
            return cam.isEmpty || PeopleTrackingProvider.eventMatchesCamera(e, cam.first);
          }).toList();
    final events = scoped.where(_matches).toList();
    final inCount = scoped.where((e) => e.direction == 'IN').length;
    final outCount = scoped.length - inCount;
    final alerts = scoped.where((e) => e.isEscalation || e.isWatchlist).length;

    return RefreshIndicator(
      onRefresh: _reload,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(AppUi.md, AppUi.md, AppUi.md, 0),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                const PtDateBar(),
                const SizedBox(height: AppUi.md),
                if (pt.eventsError != null) PtErrorBanner(message: pt.eventsError!, onRetry: _reload),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: _onSearch,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _reload(),
                        decoration: InputDecoration(
                          hintText: 'Search person, ID or camera',
                          prefixIcon: const Icon(Icons.search_rounded, size: 20),
                          isDense: true,
                          filled: true,
                          fillColor: AppUi.surface(context),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(AppUi.rLg)),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(AppUi.rLg),
                            borderSide: BorderSide(color: AppUi.border(context)),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppUi.sm),
                    _cameraPicker(pt),
                  ],
                ),
                const SizedBox(height: AppUi.sm),
                PtFilterChips(
                  options: {
                    'all': 'All (${scoped.length})',
                    'IN': 'IN ($inCount)',
                    'OUT': 'OUT ($outCount)',
                    'visitors': 'Visitors',
                    'alerts': 'Alerts ($alerts)',
                  },
                  selected: _direction,
                  onSelected: (v) => setState(() => _direction = v),
                ),
                const SizedBox(height: AppUi.sm),
                if (pt.events.length >= 300)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppUi.sm),
                    child: Text('Showing the latest 300 detections. Use search or a camera filter to narrow down.',
                        style: TextStyle(fontSize: 10.5, color: AppUi.textMuted(context))),
                  ),
              ]),
            ),
          ),
          if (pt.eventsLoading && pt.events.isEmpty)
            const SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator()))
          else if (events.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: AppUi.emptyState(
                icon: Icons.face_retouching_off_rounded,
                color: kPtAccent,
                title: 'No detections',
                subtitle: 'Nothing matches for ${PtFmt.dayLabel(pt.reportDate, pt.todayIst).toLowerCase()}.',
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(AppUi.md, 0, AppUi.md, AppUi.xxl),
              sliver: SliverList.separated(
                itemCount: events.length,
                separatorBuilder: (_, __) => const SizedBox(height: AppUi.sm),
                itemBuilder: (ctx, i) => PtEventTile(event: events[i], onTap: () => showPtEventSheet(context, events[i])),
              ),
            ),
        ],
      ),
    );
  }

  Widget _cameraPicker(PeopleTrackingProvider pt) {
    final selected = pt.cameras.where((c) => c.id == _cameraId);
    return PopupMenuButton<String>(
      tooltip: 'Filter by camera',
      // Client-side filter → just rebuild, no network round-trip.
      onSelected: (v) => setState(() => _cameraId = v.isEmpty ? null : v),
      itemBuilder: (_) => [
        const PopupMenuItem(value: '', child: Text('All cameras')),
        ...pt.cameras.map((c) => PopupMenuItem(value: c.id, child: Text(c.name))),
      ],
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: AppUi.md),
        decoration: AppUi.card(context, accentBorder: _cameraId != null ? kPtAccent : null),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.videocam_outlined, size: 18, color: _cameraId != null ? kPtAccent : AppUi.textSecondary(context)),
            const SizedBox(width: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 90),
              child: Text(
                selected.isEmpty ? 'All' : selected.first.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
            const Icon(Icons.arrow_drop_down_rounded, size: 18),
          ],
        ),
      ),
    );
  }
}

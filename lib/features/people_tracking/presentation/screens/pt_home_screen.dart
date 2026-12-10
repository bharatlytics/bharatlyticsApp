import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../core/theme/app_ui.dart';
import '../../../../providers/people_tracking_provider.dart';
import '../pt_ui.dart';
import '../sections/pt_cameras_section.dart';
import '../sections/pt_events_section.dart';
import '../sections/pt_overview_section.dart';
import '../sections/pt_presence_section.dart';
import '../sections/pt_zones_section.dart';
import '../widgets/pt_drawer.dart';

/// Entry screen for the People Tracking & CCTV module (launched from the portal).
///
/// Polling cadence (only while the module is open and the app is foregrounded):
///  • camera status / stats every 10s on Overview & Live Cameras
///  • in/out report + detections every 30s when viewing today
///  • individual feeds poll their own frames (see PtLiveFrame)
class PtHomeScreen extends StatefulWidget {
  const PtHomeScreen({super.key});

  @override
  State<PtHomeScreen> createState() => _PtHomeScreenState();
}

class _PtHomeScreenState extends State<PtHomeScreen> with WidgetsBindingObserver {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  Timer? _poll;
  int _ticks = 0;
  bool _foreground = true;
  bool _exporting = false;
  String? _zonesLoadedFor;

  static const _titles = {
    'overview': 'People Tracking',
    'cameras': 'Live Cameras',
    'presence': 'In / Out Report',
    'events': 'Detections Log',
    'zones': 'Zones & Occupancy',
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<PeopleTrackingProvider>().refreshAll();
    });
    _poll = Timer.periodic(const Duration(seconds: 10), (_) => _onTick());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasBackground = !_foreground;
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground && wasBackground && mounted) {
      context.read<PeopleTrackingProvider>().refreshAll(silent: true);
    }
  }

  void _onTick() {
    if (!mounted || !_foreground) return;
    _ticks++;
    final pt = context.read<PeopleTrackingProvider>();
    final section = pt.activeSection;
    if (section == 'overview' || section == 'cameras') pt.fetchCameras(silent: true);
    if (_ticks % 3 == 0 && pt.isReportToday && section != 'cameras' && section != 'zones') {
      pt.fetchReport(silent: true);
      pt.fetchEvents(silent: true);
    }
    if (section == 'zones' && _ticks % 3 == 0) pt.fetchZones(silent: true);
  }

  @override
  void dispose() {
    _poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _exportCsv() async {
    final pt = context.read<PeopleTrackingProvider>();
    if (pt.presence.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Nothing to export for this day.')));
      return;
    }
    setState(() => _exporting = true);
    try {
      final csv = pt.buildPresenceCsv(PtFmt.time, PtFmt.duration);
      final d = pt.reportDate;
      final stamp = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      await Share.shareXFiles(
        [XFile.fromData(utf8.encode(csv), mimeType: 'text/csv', name: 'InOut_Report_$stamp.csv')],
        subject: 'People Tracking In/Out Report · $stamp (IST)',
        fileNameOverrides: ['InOut_Report_$stamp.csv'],
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Export failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Widget _body(String section) {
    switch (section) {
      case 'cameras':
        return const PtCamerasSection();
      case 'presence':
        return const PtPresenceSection();
      case 'events':
        return const PtEventsSection();
      case 'zones':
        return const PtZonesSection();
      default:
        return const PtOverviewSection();
    }
  }

  @override
  Widget build(BuildContext context) {
    final pt = context.watch<PeopleTrackingProvider>();
    final section = pt.activeSection;

    // Zones are loaded lazily the first time the section opens.
    if (section == 'zones' && _zonesLoadedFor != 'zones') {
      _zonesLoadedFor = 'zones';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) pt.fetchZones();
      });
    } else if (section != 'zones') {
      _zonesLoadedFor = null;
    }

    final busy = pt.camerasLoading || pt.reportLoading || pt.eventsLoading || pt.zonesLoading;

    return PopScope(
      // Back from a sub-section returns to Overview before leaving the module.
      canPop: section == 'overview',
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) pt.setActiveSection('overview');
      },
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: AppUi.canvas(context),
        drawer: PtDrawer(onExitToPortal: () => Navigator.pop(context)),
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Menu',
            icon: const Icon(Icons.menu_rounded),
            onPressed: () => _scaffoldKey.currentState?.openDrawer(),
          ),
          titleSpacing: 0,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_titles[section] ?? 'People Tracking',
                  style: const TextStyle(fontSize: AppUi.tHeading, fontWeight: FontWeight.w800)),
              Text('CCTV · Face recognition · Footfall',
                  style: TextStyle(fontSize: 10.5, color: AppUi.textSecondary(context), fontWeight: FontWeight.w600)),
            ],
          ),
          actions: [
            if (section == 'presence')
              IconButton(
                tooltip: 'Export CSV',
                onPressed: _exporting ? null : _exportCsv,
                icon: _exporting
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.ios_share_rounded),
              ),
            IconButton(
              tooltip: 'Refresh',
              onPressed: busy
                  ? null
                  : () {
                      if (section == 'zones') {
                        pt.fetchZones();
                      } else {
                        pt.refreshAll();
                      }
                    },
              icon: busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        body: SafeArea(top: false, child: _body(section)),
      ),
    );
  }
}

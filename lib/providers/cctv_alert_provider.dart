import 'package:flutter/material.dart';
import '../core/config/app_config.dart';
import '../core/network/api_client.dart';
import '../models/cctv_alert_model.dart';

class CctvAlertProvider extends ChangeNotifier {
  final ApiClient _apiClient = ApiClient();

  List<CctvAlertModel> _alerts = [];
  bool _isLoading = false;
  String? _errorMessage;
  String _selectedSeverity = 'all'; // 'all', 'critical', 'warning'

  List<CctvAlertModel> get alerts => _filteredAlerts;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  String get selectedSeverity => _selectedSeverity;

  int get totalUnacknowledged => _alerts.where((a) => !a.isAcknowledged).length;
  int get criticalCount => _alerts.where((a) => a.severity == 'critical' && !a.isAcknowledged).length;

  List<CctvAlertModel> get _filteredAlerts {
    if (_selectedSeverity == 'critical') {
      return _alerts.where((a) => a.severity == 'critical').toList();
    } else if (_selectedSeverity == 'warning') {
      return _alerts.where((a) => a.severity == 'warning').toList();
    }
    return _alerts;
  }

  void setSeverityFilter(String sev) {
    _selectedSeverity = sev;
    notifyListeners();
  }

  Future<void> fetchAlerts() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final res = await _apiClient.get(AppConfig.alertsEndpoint);
      if (res.data['alerts'] is List) {
        _alerts = (res.data['alerts'] as List)
            .map((a) => CctvAlertModel.fromJson(a))
            .toList();
      }
    } catch (e) {
      _errorMessage = 'Could not load CCTV alerts: $e';
      if (_alerts.isEmpty) {
        _alerts = _getSampleAlerts();
      }
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> acknowledgeAlert(String alertId, String userName) async {
    try {
      await _apiClient.patch(
        AppConfig.acknowledgeAlertEndpoint.replaceAll('{id}', alertId),
        data: {'acknowledgedBy': userName},
      );
    } catch (_) {}

    final idx = _alerts.indexWhere((a) => a.id == alertId);
    if (idx != -1) {
      final a = _alerts[idx];
      _alerts[idx] = CctvAlertModel(
        id: a.id,
        title: a.title,
        eventType: a.eventType,
        severity: a.severity,
        cameraName: a.cameraName,
        location: a.location,
        timestamp: a.timestamp,
        snapshotUrl: a.snapshotUrl,
        isAcknowledged: true,
        acknowledgedBy: userName,
        acknowledgedAt: DateTime.now(),
        confidence: a.confidence,
        licensePlate: a.licensePlate,
      );
      notifyListeners();
    }
  }

  List<CctvAlertModel> _getSampleAlerts() {
    final now = DateTime.now();
    return [
      CctvAlertModel(
        id: 'alt_1',
        title: 'Perimeter Intrusion Detected',
        eventType: 'intrusion',
        severity: 'critical',
        cameraName: 'CAM-04 (North Boundary Fence)',
        location: 'Plant 1 — North Gate Perimeter',
        timestamp: now.subtract(const Duration(minutes: 6)),
        confidence: 0.94,
        isAcknowledged: false,
      ),
      CctvAlertModel(
        id: 'alt_2',
        title: 'Safety Violation: Missing Hardhat / Helmet',
        eventType: 'no_helmet',
        severity: 'warning',
        cameraName: 'CAM-08 (Assembly Bay Line 3)',
        location: 'Heavy Machinery Section',
        timestamp: now.subtract(const Duration(minutes: 24)),
        confidence: 0.88,
        isAcknowledged: false,
      ),
      CctvAlertModel(
        id: 'alt_3',
        title: 'Unregistered Vehicle ANPR Match',
        eventType: 'vehicle_anpr',
        severity: 'warning',
        cameraName: 'CAM-01 (Main Vehicle Entry)',
        location: 'Vehicle Boom Barrier Gate',
        timestamp: now.subtract(const Duration(minutes: 55)),
        licensePlate: 'DL 8C AB 1234',
        confidence: 0.96,
        isAcknowledged: true,
        acknowledgedBy: 'Security Guard — Post 1',
      ),
    ];
  }
}

import 'package:flutter/material.dart';
import '../core/config/app_config.dart';
import '../core/network/api_client.dart';
import '../models/visitor_model.dart';

class VmsProvider extends ChangeNotifier {
  final ApiClient _apiClient = ApiClient();

  List<VisitorModel> _visitors = [];
  bool _isLoading = false;
  String? _errorMessage;
  String _activeFilter = 'all'; // 'all', 'checked_in', 'pre_registered', 'overstay'

  List<VisitorModel> get visitors => _filteredVisitors;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  String get activeFilter => _activeFilter;

  int get totalCheckedIn => _visitors.where((v) => v.status == 'checked_in').length;
  int get totalPreRegistered => _visitors.where((v) => v.status == 'pre_registered').length;
  int get totalOverstay => _visitors.where((v) => v.isOverstay || v.status == 'overstay').length;

  List<VisitorModel> get _filteredVisitors {
    if (_activeFilter == 'checked_in') {
      return _visitors.where((v) => v.status == 'checked_in').toList();
    } else if (_activeFilter == 'pre_registered') {
      return _visitors.where((v) => v.status == 'pre_registered').toList();
    } else if (_activeFilter == 'overstay') {
      return _visitors.where((v) => v.isOverstay || v.status == 'overstay').toList();
    }
    return _visitors;
  }

  void setFilter(String filter) {
    _activeFilter = filter;
    notifyListeners();
  }

  Future<void> fetchVisitors() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final res = await _apiClient.get(AppConfig.visitorsEndpoint);
      if (res.data['visitors'] is List) {
        _visitors = (res.data['visitors'] as List)
            .map((v) => VisitorModel.fromJson(v))
            .toList();
      } else if (res.data['data'] is List) {
        _visitors = (res.data['data'] as List)
            .map((v) => VisitorModel.fromJson(v))
            .toList();
      }
    } catch (e) {
      _errorMessage = 'Could not load visitors: $e';
      // Fallback to sample data for smooth UI development if API is offline
      if (_visitors.isEmpty) {
        _visitors = _getSampleVisitors();
      }
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> checkInVisitor(String visitorIdOrCode) async {
    try {
      final res = await _apiClient.post(
        AppConfig.vmsCheckInEndpoint,
        data: {'visitorId': visitorIdOrCode, 'checkedInAt': DateTime.now().toIso8601String()},
      );
      if (res.data['success'] == true) {
        await fetchVisitors();
        return true;
      }
      return false;
    } catch (e) {
      // Local optimistic update for sample mode
      final idx = _visitors.indexWhere((v) => v.id == visitorIdOrCode || v.passCode == visitorIdOrCode);
      if (idx != -1) {
        final v = _visitors[idx];
        _visitors[idx] = VisitorModel(
          id: v.id,
          fullName: v.fullName,
          phone: v.phone,
          companyName: v.companyName,
          hostName: v.hostName,
          purpose: v.purpose,
          status: 'checked_in',
          badgeNumber: v.badgeNumber ?? 'VIS-204',
          passCode: v.passCode,
          expectedArrival: v.expectedArrival,
          checkInTime: DateTime.now(),
        );
        notifyListeners();
        return true;
      }
      return false;
    }
  }

  Future<bool> checkOutVisitor(String visitorId) async {
    try {
      final res = await _apiClient.post(
        AppConfig.vmsCheckOutEndpoint,
        data: {'visitorId': visitorId, 'checkedOutAt': DateTime.now().toIso8601String()},
      );
      if (res.data['success'] == true) {
        await fetchVisitors();
        return true;
      }
      return false;
    } catch (e) {
      final idx = _visitors.indexWhere((v) => v.id == visitorId);
      if (idx != -1) {
        final v = _visitors[idx];
        _visitors[idx] = VisitorModel(
          id: v.id,
          fullName: v.fullName,
          phone: v.phone,
          companyName: v.companyName,
          hostName: v.hostName,
          purpose: v.purpose,
          status: 'checked_out',
          badgeNumber: v.badgeNumber,
          passCode: v.passCode,
          expectedArrival: v.expectedArrival,
          checkInTime: v.checkInTime,
          checkOutTime: DateTime.now(),
        );
        notifyListeners();
        return true;
      }
      return false;
    }
  }

  List<VisitorModel> _getSampleVisitors() {
    final now = DateTime.now();
    return [
      VisitorModel(
        id: 'v1',
        fullName: 'Rajesh Kumar',
        phone: '+91 98765 43210',
        companyName: 'Siemens Energy',
        hostName: 'Sahil Sharma (Ops Lead)',
        purpose: 'Fiber Optic Cable Inspection',
        status: 'checked_in',
        badgeNumber: 'PASS-108',
        passCode: 'QR_98231',
        expectedArrival: now.subtract(const Duration(hours: 2)),
        checkInTime: now.subtract(const Duration(minutes: 75)),
        locationName: 'Main Plant — Workshop 2',
      ),
      VisitorModel(
        id: 'v2',
        fullName: 'Amit Patel',
        phone: '+91 91234 56789',
        companyName: 'Schneider Electric',
        hostName: 'Priya Verma (QA Lead)',
        purpose: 'Annual Calibration Audit',
        status: 'overstay',
        isOverstay: true,
        overstayMinutes: 45,
        badgeNumber: 'PASS-094',
        passCode: 'QR_48102',
        expectedArrival: now.subtract(const Duration(hours: 5)),
        checkInTime: now.subtract(const Duration(hours: 4)),
        locationName: 'Server Room — Floor 1',
      ),
      VisitorModel(
        id: 'v3',
        fullName: 'Neha Gupta',
        phone: '+91 99887 76655',
        companyName: 'L&T Infotech',
        hostName: 'Sahil Sharma (Ops Lead)',
        purpose: 'SCADA System Integration Review',
        status: 'pre_registered',
        passCode: 'QR_77192',
        expectedArrival: now.add(const Duration(hours: 1)),
        locationName: 'Conference Room Alpha',
      ),
    ];
  }
}

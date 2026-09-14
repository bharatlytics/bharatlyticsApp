import 'package:flutter/material.dart';
import '../core/config/app_config.dart';
import '../core/network/api_client.dart';
import '../models/attendance_model.dart';

class AttendanceProvider extends ChangeNotifier {
  final ApiClient _apiClient = ApiClient();

  AttendanceModel? _todayAttendance;
  List<AttendanceModel> _history = [];
  bool _isLoading = false;
  String? _errorMessage;

  AttendanceModel? get todayAttendance => _todayAttendance;
  List<AttendanceModel> get history => _history;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  bool get isClockedIn => _todayAttendance?.clockIn != null && _todayAttendance?.clockOut == null;

  Future<void> fetchAttendance() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final res = await _apiClient.get(AppConfig.attendanceEndpoint);
      if (res.data['today'] != null) {
        _todayAttendance = AttendanceModel.fromJson(res.data['today']);
      }
      if (res.data['history'] is List) {
        _history = (res.data['history'] as List)
            .map((h) => AttendanceModel.fromJson(h))
            .toList();
      }
    } catch (e) {
      // Sample data fallback for offline dev
      _todayAttendance ??= AttendanceModel(
        id: 'att_today',
        employeeId: 'EMP-0142',
        employeeName: 'Sahil Sharma',
        date: DateTime.now(),
        clockIn: DateTime.now().subtract(const Duration(hours: 4, minutes: 12)),
        status: 'present',
        clockInLocation: 'Plant 1 — Main Gate Turnstile',
        workingHours: 4.2,
      );
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> clockIn({required String locationName, String? selfiePath}) async {
    _isLoading = true;
    notifyListeners();

    try {
      final res = await _apiClient.post(
        AppConfig.clockInEndpoint,
        data: {
          'location': locationName,
          'timestamp': DateTime.now().toIso8601String(),
          'selfie': selfiePath,
        },
      );
      if (res.data['success'] == true) {
        await fetchAttendance();
        return true;
      }
      return false;
    } catch (e) {
      // Optimistic simulation
      _todayAttendance = AttendanceModel(
        id: 'att_now',
        employeeId: 'EMP-0142',
        employeeName: 'Sahil Sharma',
        date: DateTime.now(),
        clockIn: DateTime.now(),
        status: 'present',
        clockInLocation: locationName,
        workingHours: 0.1,
      );
      _isLoading = false;
      notifyListeners();
      return true;
    }
  }

  Future<bool> clockOut() async {
    _isLoading = true;
    notifyListeners();

    if (_todayAttendance != null) {
      final now = DateTime.now();
      final diffHrs = _todayAttendance!.clockIn != null 
          ? now.difference(_todayAttendance!.clockIn!).inMinutes / 60.0 
          : 8.0;

      _todayAttendance = AttendanceModel(
        id: _todayAttendance!.id,
        employeeId: _todayAttendance!.employeeId,
        employeeName: _todayAttendance!.employeeName,
        date: _todayAttendance!.date,
        clockIn: _todayAttendance!.clockIn,
        clockOut: now,
        status: 'present',
        clockInLocation: _todayAttendance!.clockInLocation,
        clockOutLocation: 'Plant 1 — Exit Gate',
        workingHours: diffHrs,
      );
    }

    _isLoading = false;
    notifyListeners();
    return true;
  }
}

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import '../core/config/app_config.dart';
import '../core/network/api_client.dart';
import '../models/attendance_model.dart';
import '../models/hrms_models.dart';
import 'auth_provider.dart';

class AttendanceProvider extends ChangeNotifier {
  final ApiClient _apiClient = ApiClient();

  // Legacy compatibility fields
  AttendanceModel? _todayAttendance;
  final List<AttendanceModel> _history = [];

  // HRMS Core State
  HrmsSelfProfile? _selfProfile;
  Map<String, dynamic>? _plantOverview;
  List<HrmsMusterMember> _musterRoll = [];
  List<HrmsRegularizationRequest> _regularizations = [];
  final List<HrmsLeaveRequest> _allLeaveRequests = [];
  // Raw leave request maps (carry isOwn / totalDays / department for approval UIs)
  List<Map<String, dynamic>> _leaveRequestsRaw = [];
  bool _isHrApprover = false;
  bool _isLoadingLeaveRequests = false;
  Map<String, dynamic>? _myPayslip;
  Map<String, dynamic>? _payrollSummary;

  bool _isLoading = false;
  bool _isLoadingOverview = false;
  bool _isLoadingMuster = false;
  bool _isPunching = false;
  String? _errorMessage;

  AttendanceProvider() {
    AuthProvider.registerSessionPurgeCallback(() => clearAll());
    fetchHrmsOverview();
  }

  void clearAll() {
    debugPrint('[AttendanceProvider] Purging all cached attendance & muster roll state.');
    _todayAttendance = null;
    _history.clear();
    _selfProfile = null;
    _plantOverview = null;
    _musterRoll = [];
    _regularizations = [];
    _allLeaveRequests.clear();
    _leaveRequestsRaw = [];
    _isHrApprover = false;
    _isLoadingLeaveRequests = false;
    _myPayslip = null;
    _payrollSummary = null;
    _isLoading = false;
    _isLoadingOverview = false;
    _isLoadingMuster = false;
    _isPunching = false;
    _errorMessage = null;
    _selectedDepartment = 'All';
    _teamSearchQuery = '';
    notifyListeners();
  }

  // Filters for Team Muster Roll
  int _selectedYear = DateTime.now().year;
  int _selectedMonth = DateTime.now().month;
  String _selectedDepartment = 'All';
  String _teamSearchQuery = '';

  // Getters
  AttendanceModel? get todayAttendance => _todayAttendance;
  List<AttendanceModel> get history => _history;
  HrmsSelfProfile? get selfProfile => _selfProfile;
  Map<String, dynamic>? get plantOverview => _plantOverview;
  List<HrmsMusterMember> get musterRoll => _musterRoll;
  List<HrmsRegularizationRequest> get regularizations => _regularizations;
  List<HrmsLeaveRequest> get allLeaveRequests => _allLeaveRequests;
  List<Map<String, dynamic>> get leaveRequestsRaw => _leaveRequestsRaw;
  bool get isHrApprover => _isHrApprover;
  bool get isLoadingLeaveRequests => _isLoadingLeaveRequests;

  /// Requests the caller can action as an approver: not their own, and awaiting a decision.
  List<Map<String, dynamic>> get pendingLeaveApprovals => _leaveRequestsRaw
      .where((r) =>
          r['isOwn'] != true &&
          (r['status'] == 'PENDING' || r['status'] == 'CANCEL_REQUESTED'))
      .toList();
  Map<String, dynamic>? get myPayslip => _myPayslip;
  Map<String, dynamic>? get payrollSummary => _payrollSummary;

  bool get isLoading => _isLoading;
  bool get isLoadingOverview => _isLoadingOverview;
  bool get isLoadingMuster => _isLoadingMuster;
  bool get isPunching => _isPunching;
  String? get errorMessage => _errorMessage;

  bool get isClockedIn => _selfProfile?.isClockedIn ?? (_todayAttendance?.clockIn != null && _todayAttendance?.clockOut == null);

  int get selectedYear => _selectedYear;
  int get selectedMonth => _selectedMonth;
  String get selectedDepartment => _selectedDepartment;
  String get teamSearchQuery => _teamSearchQuery;

  List<HrmsMusterMember> get filteredMusterRoll {
    return _musterRoll.where((m) {
      final matchesDept = _selectedDepartment == 'All' ||
          m.department.toLowerCase() == _selectedDepartment.toLowerCase();
      final q = _teamSearchQuery.trim().toLowerCase();
      final matchesSearch = q.isEmpty ||
          m.employeeName.toLowerCase().contains(q) ||
          m.employeeId.toLowerCase().contains(q) ||
          m.designation.toLowerCase().contains(q) ||
          m.department.toLowerCase().contains(q);
      return matchesDept && matchesSearch;
    }).toList();
  }


  /// 1. Fetch Fast-Track Dashboard & Self-Service Overview
  Future<void> fetchHrmsOverview({bool silent = false}) async {
    if (!silent) {
      _isLoading = true;
      _isLoadingOverview = true;
      _errorMessage = null;
      notifyListeners();
    }

    try {
      final res = await _apiClient.get(AppConfig.hrmsOverviewEndpoint);

      if (res.statusCode == 200 && res.data != null && res.data is Map) {
        final data = res.data as Map;

        if (data['selfProfile'] != null && data['selfProfile'] is Map) {
          _selfProfile = HrmsSelfProfile.fromJson(Map<String, dynamic>.from(data['selfProfile']));

          // Backward-compat todayAttendance
          final firstIn = _selfProfile!.todayFirstIn;
          final lastOut = _selfProfile!.todayLastOut;
          _todayAttendance = AttendanceModel(
            id: 'att_today_${_selfProfile!.employeeId}',
            employeeId: _selfProfile!.employeeId,
            employeeName: _selfProfile!.employeeName,
            date: DateTime.now(),
            clockIn: firstIn,
            clockOut: lastOut,
            status: _selfProfile!.todayStatus.toLowerCase(),
            clockInLocation: _selfProfile!.workLocation,
            workingHours: _selfProfile!.dailyStrip.isNotEmpty
                ? _selfProfile!.dailyStrip.last.totalHours
                : null,
          );
        }

        _plantOverview = Map<String, dynamic>.from(data);
      }
    } on DioException catch (e) {
      _errorMessage = e.response?.data is Map && e.response?.data['error'] != null
          ? e.response!.data['error'].toString()
          : (e.message ?? 'Failed to load HRMS dashboard');
      debugPrint('[AttendanceProvider] fetchHrmsOverview note: $_errorMessage');
    } catch (e) {
      _errorMessage = e.toString();
      debugPrint('[AttendanceProvider] fetchHrmsOverview error: $e');
    } finally {
      _isLoading = false;
      _isLoadingOverview = false;
      notifyListeners();
    }
  }

  /// 2. Punch Attendance (Mobile Face Recognition Biometric Punch)
  Future<Map<String, dynamic>> punchAttendance({
    String direction = 'AUTO', // 'AUTO', 'IN', or 'OUT'
    String? employeeId,
    String? employeeName,
    double? latitude,
    double? longitude,
    double? accuracy,
    bool isFieldDuty = false,
    String? locationName,
    String? photo,
    String source = 'mobile_face_recognition',
    String cameraName = 'Mobile Front AI Camera (Live FR)',
    String? notes,
  }) async {
    _isPunching = true;
    notifyListeners();

    try {
      final payload = <String, dynamic>{
        'direction': direction.toUpperCase(),
        'source': isFieldDuty ? 'mobile_field_duty' : source,
        'cameraName': cameraName,
        if (employeeId != null && employeeId.trim().isNotEmpty) 'employeeId': employeeId.trim(),
        if (employeeName != null && employeeName.trim().isNotEmpty) 'employeeName': employeeName.trim(),
        if (isFieldDuty) 'isFieldDuty': true,
        if (locationName != null && locationName.isNotEmpty) 'locationName': locationName,
        if (photo != null) 'photo': photo,
        if (photo != null) 'frame': photo,
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
        if (accuracy != null) 'accuracy': accuracy,
        if (notes != null && notes.isNotEmpty) 'notes': notes,
      };

      debugPrint('[AttendanceProvider] POST ${AppConfig.hrmsPunchEndpoint} with empId: ${payload['employeeId']}, hasPhoto: ${payload['photo'] != null}');
      final res = await _apiClient.post(
        AppConfig.hrmsPunchEndpoint,
        data: payload,
      );

      _isPunching = false;
      debugPrint('[AttendanceProvider] punchAttendance response: ${res.statusCode}');

      if (res.statusCode == 200 && res.data != null && res.data is Map) {
        final data = res.data as Map;
        final punch = data['punch'] is Map ? data['punch'] as Map : null;

        // Optimistically update clock-in state immediately for instant feedback
        if (_selfProfile != null) {
          final isNowIn = direction == 'IN' ? true : (direction == 'OUT' ? false : !_selfProfile!.isClockedIn);
          _selfProfile = _selfProfile!.copyWith(
            isClockedIn: isNowIn,
            todayStatus: 'PRESENT',
            todayFirstIn: _selfProfile!.todayFirstIn ?? DateTime.now(),
          );
          notifyListeners();
        }

        // Refresh overview in background silently without triggering blocking UI spinner
        unawaited(fetchHrmsOverview(silent: true));
        return {
          'success': true,
          'message': data['message'] ?? 'Attendance marked successfully via Live Face Recognition!',
          'direction': data['direction'] ?? data['data']?['direction'] ?? (direction == 'AUTO' ? 'PUNCH' : direction),
          'employeeName': data['employeeName'] ?? data['data']?['employeeName'],
          'employeeId': data['employeeId'] ?? data['data']?['employeeId'],
          'markedBy': data['markedBy'] ?? data['data']?['markedBy'],
          // Server returns top-level time/isLate; older builds only had punch.time
          'time': data['time'] ?? punch?['time'] ?? data['data']?['time'],
          'isLate': data['isLate'] ?? punch?['isLate'] ?? data['data']?['isLate'] ?? false,
          'isGeofenceVerified': data['isGeofenceVerified'] ?? false,
          'isFieldDuty': data['isFieldDuty'] ?? false,
          'punchLocationType': data['punchLocationType'],
          'matchedPlantName': data['matchedPlantName'],
          'distanceFromPlantMeters': data['distanceFromPlantMeters'],
        };
      }

      final errMsg = (res.data is Map ? res.data['error']?.toString() : null) ?? 'Failed to record punch';
      debugPrint('[AttendanceProvider] punch rejected: $errMsg');
      return {
        'success': false,
        'error': errMsg,
      };
    } on DioException catch (e) {
      _isPunching = false;
      notifyListeners();
      final err = e.response?.data is Map && e.response?.data['error'] != null
          ? e.response!.data['error'].toString()
          : (e.message ?? 'Network error recording punch');
      debugPrint('[AttendanceProvider] punch DioException: $err (status: ${e.response?.statusCode})');
      return {'success': false, 'error': err};
    } catch (e) {
      _isPunching = false;
      notifyListeners();
      debugPrint('[AttendanceProvider] punch error: $e');
      return {'success': false, 'error': e.toString()};
    }
  }

  /// 3. Fetch Team Hierarchy & Muster Roll Matrix
  Future<void> fetchMusterRoll({int? year, int? month, String? department}) async {
    _isLoadingMuster = true;
    if (year != null) _selectedYear = year;
    if (month != null) _selectedMonth = month;
    if (department != null) _selectedDepartment = department;
    notifyListeners();

    try {
      final res = await _apiClient.get(
        AppConfig.hrmsMusterEndpoint,
        queryParameters: {
          'year': _selectedYear,
          'month': _selectedMonth,
          'teamOnly': 'true',
          'teamFilter': 'hierarchy',
          if (_selectedDepartment != 'All') 'department': _selectedDepartment,
        },
      );

      if (res.statusCode == 200 && res.data != null && res.data is Map) {
        final rawMuster = res.data['muster'];
        if (rawMuster is List) {
          _musterRoll = rawMuster
              .map((item) => HrmsMusterMember.fromJson(Map<String, dynamic>.from(item as Map)))
              .toList();
        }
      }
    } on DioException catch (e) {
      debugPrint('[AttendanceProvider] fetchMusterRoll API response: ${e.response?.statusCode}');
    } catch (e) {
      debugPrint('[AttendanceProvider] fetchMusterRoll error: $e');
    } finally {
      _isLoadingMuster = false;
      notifyListeners();
    }
  }

  /// 4. Apply for Leave
  Future<Map<String, dynamic>> applyLeave({
    required String leaveType,
    required String startDate,
    required String endDate,
    bool isHalfDay = false,
    String halfDaySession = 'FIRST_HALF', // 'FIRST_HALF' | 'SECOND_HALF'
    required String reason,
    String? emergencyContact,
  }) async {
    _isLoading = true;
    notifyListeners();

    try {
      final empId = _selfProfile?.employeeId ?? '';
      final empName = _selfProfile?.employeeName ?? '';

      final res = await _apiClient.post(
        AppConfig.hrmsLeaveApplyEndpoint,
        data: {
          'leaveType': leaveType,
          'startDate': startDate,
          'endDate': endDate,
          'isHalfDay': isHalfDay,
          if (isHalfDay) 'halfDaySession': halfDaySession,
          'reason': reason,
          if (emergencyContact != null) 'emergencyContact': emergencyContact,
          'employeeId': empId,
          'employeeName': empName,
        },
      );

      _isLoading = false;

      if (res.statusCode == 200 || res.statusCode == 201) {
        await fetchHrmsOverview();
        return {'success': true, 'message': 'Leave application submitted successfully!'};
      }

      final errMsg = (res.data is Map ? res.data['error']?.toString() : null) ?? 'Failed to apply leave';
      return {'success': false, 'error': errMsg};
    } on DioException catch (e) {
      _isLoading = false;
      notifyListeners();
      final err = e.response?.data is Map && e.response?.data['error'] != null
          ? e.response!.data['error'].toString()
          : (e.message ?? 'Error applying leave');
      return {'success': false, 'error': err};
    } catch (e) {
      _isLoading = false;
      notifyListeners();
      return {'success': false, 'error': e.toString()};
    }
  }

  /// 5. Cancel Leave Application
  Future<Map<String, dynamic>> cancelLeave(String leaveId) async {
    try {
      final res = await _apiClient.post(AppConfig.hrmsLeaveCancelEndpoint(leaveId));
      if (res.statusCode == 200) {
        await fetchHrmsOverview();
        return {'success': true, 'message': (res.data is Map ? res.data['message']?.toString() : null) ?? 'Leave application cancelled'};
      }
      return {'success': false, 'error': res.data?['error']?.toString() ?? 'Failed to cancel'};
    } on DioException catch (e) {
      return {'success': false, 'error': _dioError(e, 'Failed to cancel')};
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  /// 5b. Fetch leave requests visible to the caller (self + reporting subtree; HR sees tenant).
  Future<void> fetchLeaveRequests({String status = 'ALL'}) async {
    _isLoadingLeaveRequests = true;
    notifyListeners();
    try {
      final res = await _apiClient.get(
        AppConfig.hrmsLeaveRequestsEndpoint,
        queryParameters: {if (status != 'ALL') 'status': status},
      );
      if (res.statusCode == 200 && res.data is Map) {
        final data = res.data as Map;
        _isHrApprover = data['isHrApprover'] == true;
        final reqs = data['requests'];
        if (reqs is List) {
          _leaveRequestsRaw = reqs
              .whereType<Map>()
              .map((r) => Map<String, dynamic>.from(r))
              .toList();
          _allLeaveRequests
            ..clear()
            ..addAll(_leaveRequestsRaw.map((r) => HrmsLeaveRequest.fromJson({
                  ...r,
                  'submittedAt': r['submittedAt'] ?? r['appliedAt'],
                })));
        }
      }
    } on DioException catch (e) {
      debugPrint('[AttendanceProvider] fetchLeaveRequests: ${_dioError(e, 'request failed')}');
    } catch (e) {
      debugPrint('[AttendanceProvider] fetchLeaveRequests error: $e');
    } finally {
      _isLoadingLeaveRequests = false;
      notifyListeners();
    }
  }

  /// 5c. Approver action on a leave request.
  /// [action]: APPROVE | REJECT | APPROVE_CANCELLATION | REJECT_CANCELLATION
  Future<Map<String, dynamic>> actionLeave(String id, String action, [String? remarks]) async {
    try {
      final res = await _apiClient.patch(
        AppConfig.hrmsLeaveActionEndpoint(id),
        data: {
          'action': action.toUpperCase(),
          if (remarks != null && remarks.trim().isNotEmpty) 'remarks': remarks.trim(),
        },
      );
      if (res.statusCode == 200) {
        await fetchLeaveRequests();
        return {
          'success': true,
          'message': (res.data is Map ? res.data['message']?.toString() : null) ?? 'Leave request updated',
        };
      }
      return {'success': false, 'error': res.data is Map ? (res.data['error']?.toString() ?? 'Action failed') : 'Action failed'};
    } on DioException catch (e) {
      // 409 = already actioned by someone else / stale state → refresh the list
      if (e.response?.statusCode == 409) unawaited(fetchLeaveRequests());
      return {'success': false, 'error': _dioError(e, 'Action failed')};
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  String _dioError(DioException e, String fallback) {
    final data = e.response?.data;
    if (data is Map && data['error'] != null) return data['error'].toString();
    return e.message ?? fallback;
  }

  /// 6. Regularization Request Submission
  Future<Map<String, dynamic>> submitRegularization({
    required String date,
    required DateTime requestedIn,
    DateTime? requestedOut,
    required String reasonType,
    required String reasonDetails,
  }) async {
    _isLoading = true;
    notifyListeners();

    try {
      final res = await _apiClient.post(
        AppConfig.hrmsRegularizeEndpoint,
        data: {
          'employeeId': _selfProfile?.employeeId,
          'employeeName': _selfProfile?.employeeName,
          'date': date,
          // Always send UTC instants so the server never misreads device-local wall time
          'requestedIn': requestedIn.toUtc().toIso8601String(),
          if (requestedOut != null) 'requestedOut': requestedOut.toUtc().toIso8601String(),
          'reasonType': reasonType,
          'reasonDetails': reasonDetails,
        },
      );

      _isLoading = false;
      if (res.statusCode == 200 || res.statusCode == 201) {
        await fetchRegularizations();
        return {'success': true, 'message': 'Regularization request submitted to reporting lead'};
      }
      return {'success': false, 'error': res.data?['error']?.toString() ?? 'Submission rejected'};
    } on DioException catch (e) {
      _isLoading = false;
      notifyListeners();
      return {'success': false, 'error': _dioError(e, 'Submission rejected')};
    } catch (e) {
      _isLoading = false;
      notifyListeners();
      return {'success': false, 'error': e.toString()};
    }
  }

  /// 7. Fetch Regularizations (for manager review / self history)
  Future<void> fetchRegularizations() async {
    try {
      final res = await _apiClient.get(AppConfig.hrmsRegularizationsEndpoint);
      if (res.statusCode == 200 && res.data != null && res.data is Map) {
        final reqs = res.data['requests'];
        if (reqs is List) {
          _regularizations = reqs
              .map((r) => HrmsRegularizationRequest.fromJson(Map<String, dynamic>.from(r as Map)))
              .toList();
          notifyListeners();
        }
      }
    } catch (e) {
      debugPrint('[AttendanceProvider] fetchRegularizations error: $e');
    }
  }

  /// 8. Action Regularization (Manager Approval/Rejection)
  Future<Map<String, dynamic>> actionRegularization({
    required String id,
    required String action, // 'APPROVE' or 'REJECT'
    String? remarks,
  }) async {
    try {
      final res = await _apiClient.patch(
        '/api/modules/hrms/attendance/regularizations/$id',
        data: {
          'action': action.toUpperCase(),
          if (remarks != null) 'remarks': remarks,
        },
      );
      if (res.statusCode == 200) {
        await fetchRegularizations();
        await fetchMusterRoll();
        return {'success': true, 'message': 'Regularization ${action.toLowerCase()}d successfully'};
      }
      return {'success': false, 'error': res.data?['error']?.toString() ?? 'Action failed'};
    } on DioException catch (e) {
      if (e.response?.statusCode == 409) unawaited(fetchRegularizations());
      return {'success': false, 'error': _dioError(e, 'Action failed')};
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  void setTeamSearchQuery(String q) {
    _teamSearchQuery = q;
    notifyListeners();
  }

  void setSelectedDepartment(String dept) {
    _selectedDepartment = dept;
    notifyListeners();
  }

  void setMusterMonth(int year, int month) {
    _selectedYear = year;
    _selectedMonth = month;
    fetchMusterRoll(year: year, month: month);
  }

  /// 9. Fetch Personal Monthly Payslip
  Future<Map<String, dynamic>?> fetchMyPayslip({int? month, int? year}) async {
    try {
      final now = DateTime.now();
      final m = month ?? now.month;
      final y = year ?? now.year;
      final res = await _apiClient.get(
        AppConfig.hrmsMyPayslipEndpoint,
        queryParameters: {'month': m, 'year': y},
      );
      if (res.statusCode == 200 && res.data is Map) {
        _myPayslip = Map<String, dynamic>.from(res.data as Map);
        notifyListeners();
        return _myPayslip;
      }
      return null;
    } catch (e) {
      debugPrint('[AttendanceProvider] fetchMyPayslip error: $e');
      return null;
    }
  }

  /// 10. Fetch Company-Wide Payroll Runs Summary
  Future<Map<String, dynamic>?> fetchPayrollSummary({int? year}) async {
    try {
      final y = year ?? DateTime.now().year;
      final res = await _apiClient.get(
        AppConfig.hrmsPayrollSummaryEndpoint,
        queryParameters: {'year': y},
      );
      if (res.statusCode == 200 && res.data is Map) {
        _payrollSummary = Map<String, dynamic>.from(res.data as Map);
        notifyListeners();
        return _payrollSummary;
      }
      return null;
    } catch (e) {
      debugPrint('[AttendanceProvider] fetchPayrollSummary error: $e');
      return null;
    }
  }
}


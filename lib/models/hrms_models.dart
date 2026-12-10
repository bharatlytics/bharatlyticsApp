// Models for Smart HRMS & Attendance Module

double? _hours(dynamic v) {
  if (v is num) return v.toDouble();
  if (v == null) return null;
  return double.tryParse(v.toString().replaceAll(RegExp(r'[^0-9.\-]'), ''));
}

class HrmsDayAttendance {
  final int day;
  final String date;
  final String status; // 'PRESENT', 'LATE', 'HALF_DAY', 'LEAVE', 'WO', 'ABSENT', '-'
  final String label;  // 'P', 'L', 'HD', 'LV', 'WO', 'A', '-'
  final DateTime? firstIn;
  final DateTime? lastOut;
  final double totalHours;
  final bool isLate;
  final List<HrmsPunchEntry> punches;

  const HrmsDayAttendance({
    required this.day,
    required this.date,
    required this.status,
    required this.label,
    this.firstIn,
    this.lastOut,
    this.totalHours = 0.0,
    this.isLate = false,
    this.punches = const [],
  });

  factory HrmsDayAttendance.fromJson(Map<String, dynamic> json, int fallbackDay) {
    DateTime? parseDate(dynamic d) {
      if (d == null) return null;
      if (d is DateTime) return d;
      return DateTime.tryParse(d.toString());
    }

    final pList = <HrmsPunchEntry>[];
    if (json['punches'] is List) {
      for (final p in json['punches']) {
        if (p is Map) {
          pList.add(HrmsPunchEntry.fromJson(Map<String, dynamic>.from(p)));
        }
      }
    }

    return HrmsDayAttendance(
      day: json['day'] is int ? json['day'] as int : fallbackDay,
      date: json['date']?.toString() ?? '',
      status: (json['status'] ?? '-').toString().toUpperCase(),
      label: json['label']?.toString() ?? (json['status']?.toString() ?? '-'),
      firstIn: parseDate(json['firstIn']),
      lastOut: parseDate(json['lastOut']),
      // Older servers sent hours as text ("1.0h"): read the number out of it instead of crashing.
      totalHours: _hours(json['totalHours']) ?? _hours(json['hours']) ?? 0.0,
      isLate: json['isLate'] == true,
      punches: pList,
    );
  }
}

class HrmsPunchEntry {
  final DateTime time;
  final String direction; // 'IN' or 'OUT'
  final String source;    // 'mobile_app', 'cctv_fr_ai', 'web_portal', 'kiosk'
  final String? cameraName;
  final String? snapshotUrl;
  final double? latitude;
  final double? longitude;

  const HrmsPunchEntry({
    required this.time,
    this.direction = 'IN',
    this.source = 'mobile_app',
    this.cameraName,
    this.snapshotUrl,
    this.latitude,
    this.longitude,
  });

  factory HrmsPunchEntry.fromJson(Map<String, dynamic> json) {
    DateTime parseDate(dynamic d) {
      if (d == null) return DateTime.now();
      if (d is DateTime) return d;
      return DateTime.tryParse(d.toString()) ?? DateTime.now();
    }

    return HrmsPunchEntry(
      time: parseDate(json['time'] ?? json['timestamp'] ?? json['createdAt']),
      direction: (json['direction'] ?? 'IN').toString().toUpperCase(),
      source: json['source']?.toString() ?? 'mobile_app',
      cameraName: json['cameraName']?.toString() ?? json['location']?.toString(),
      snapshotUrl: json['snapshotUrl']?.toString() ?? json['photoUrl']?.toString(),
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
    );
  }
}

class HrmsLeaveRequest {
  final String id;
  final String leaveType; // 'CL', 'SL', 'EL', 'CO'
  final String startDate;
  final String endDate;
  final bool isHalfDay;
  final String reason;
  final String status; // 'PENDING', 'APPROVED', 'REJECTED', 'CANCELLED'
  final DateTime? submittedAt;
  final String? employeeName;
  final String? employeeId;

  const HrmsLeaveRequest({
    required this.id,
    required this.leaveType,
    required this.startDate,
    required this.endDate,
    this.isHalfDay = false,
    required this.reason,
    required this.status,
    this.submittedAt,
    this.employeeName,
    this.employeeId,
  });

  factory HrmsLeaveRequest.fromJson(Map<String, dynamic> json) {
    DateTime? parseDate(dynamic d) {
      if (d == null) return null;
      if (d is DateTime) return d;
      return DateTime.tryParse(d.toString());
    }

    return HrmsLeaveRequest(
      id: (json['_id'] ?? json['id'] ?? '').toString(),
      leaveType: json['leaveType']?.toString() ?? 'CL',
      startDate: json['startDate']?.toString() ?? '',
      endDate: json['endDate']?.toString() ?? json['startDate']?.toString() ?? '',
      isHalfDay: json['isHalfDay'] == true,
      reason: json['reason']?.toString() ?? '',
      status: (json['status'] ?? 'PENDING').toString().toUpperCase(),
      submittedAt: parseDate(json['submittedAt'] ?? json['createdAt']),
      employeeName: json['employeeName']?.toString(),
      employeeId: json['employeeId']?.toString(),
    );
  }
}

class HrmsSelfProfile {
  final String employeeId;
  final String employeeName;
  final String designation;
  final String department;
  final String workLocation;
  final String? photoUrl;
  final bool isClockedIn;
  final DateTime? todayFirstIn;
  final DateTime? todayLastOut;
  final String todayStatus;
  final double monthPresentDays;
  final int monthLateDays;
  final double monthTotalHours;
  final double monthOvertimeHours;
  final List<HrmsDayAttendance> dailyStrip;
  final Map<String, int> leaveQuotas;
  final List<HrmsLeaveRequest> leaveRequests;
  final List<HrmsPunchEntry> todayPunches;

  const HrmsSelfProfile({
    required this.employeeId,
    required this.employeeName,
    required this.designation,
    required this.department,
    required this.workLocation,
    this.photoUrl,
    required this.isClockedIn,
    this.todayFirstIn,
    this.todayLastOut,
    required this.todayStatus,
    this.monthPresentDays = 0.0,
    this.monthLateDays = 0,
    this.monthTotalHours = 0.0,
    this.monthOvertimeHours = 0.0,
    this.dailyStrip = const [],
    this.leaveQuotas = const {'CL': 12, 'SL': 10, 'EL': 18, 'CO': 4},
    this.leaveRequests = const [],
    this.todayPunches = const [],
  });

  HrmsSelfProfile copyWith({
    String? employeeId,
    String? employeeName,
    String? designation,
    String? department,
    String? workLocation,
    String? photoUrl,
    bool? isClockedIn,
    DateTime? todayFirstIn,
    DateTime? todayLastOut,
    String? todayStatus,
    double? monthPresentDays,
    int? monthLateDays,
    double? monthTotalHours,
    double? monthOvertimeHours,
    List<HrmsDayAttendance>? dailyStrip,
    Map<String, int>? leaveQuotas,
    List<HrmsLeaveRequest>? leaveRequests,
    List<HrmsPunchEntry>? todayPunches,
  }) {
    return HrmsSelfProfile(
      employeeId: employeeId ?? this.employeeId,
      employeeName: employeeName ?? this.employeeName,
      designation: designation ?? this.designation,
      department: department ?? this.department,
      workLocation: workLocation ?? this.workLocation,
      photoUrl: photoUrl ?? this.photoUrl,
      isClockedIn: isClockedIn ?? this.isClockedIn,
      todayFirstIn: todayFirstIn ?? this.todayFirstIn,
      todayLastOut: todayLastOut ?? this.todayLastOut,
      todayStatus: todayStatus ?? this.todayStatus,
      monthPresentDays: monthPresentDays ?? this.monthPresentDays,
      monthLateDays: monthLateDays ?? this.monthLateDays,
      monthTotalHours: monthTotalHours ?? this.monthTotalHours,
      monthOvertimeHours: monthOvertimeHours ?? this.monthOvertimeHours,
      dailyStrip: dailyStrip ?? this.dailyStrip,
      leaveQuotas: leaveQuotas ?? this.leaveQuotas,
      leaveRequests: leaveRequests ?? this.leaveRequests,
      todayPunches: todayPunches ?? this.todayPunches,
    );
  }

  int get totalLeaveDaysAvailable => leaveQuotas.values.fold(0, (sum, val) => sum + val);

  factory HrmsSelfProfile.fromJson(Map<String, dynamic> json) {
    DateTime? parseDate(dynamic d) {
      if (d == null) return null;
      if (d is DateTime) return d;
      return DateTime.tryParse(d.toString());
    }

    // Daily strip
    final stripList = <HrmsDayAttendance>[];
    if (json['dailyStrip'] is List) {
      int idx = 1;
      for (final item in json['dailyStrip']) {
        if (item is Map) {
          stripList.add(HrmsDayAttendance.fromJson(Map<String, dynamic>.from(item), idx));
          idx++;
        }
      }
    }

    // Leave quotas
    final quotas = <String, int>{'CL': 12, 'SL': 10, 'EL': 18, 'CO': 4};
    if (json['leaveQuotas'] is Map) {
      json['leaveQuotas'].forEach((k, v) {
        quotas[k.toString()] = int.tryParse(v.toString()) ?? 0;
      });
    }

    // Leave requests
    final lRequests = <HrmsLeaveRequest>[];
    if (json['recentLeaveRequests'] is List) {
      for (final lr in json['recentLeaveRequests']) {
        if (lr is Map) {
          lRequests.add(HrmsLeaveRequest.fromJson(Map<String, dynamic>.from(lr)));
        }
      }
    }

    // Today Punches
    final tPunches = <HrmsPunchEntry>[];
    if (json['todayPunches'] is List) {
      for (final tp in json['todayPunches']) {
        if (tp is Map) {
          tPunches.add(HrmsPunchEntry.fromJson(Map<String, dynamic>.from(tp)));
        }
      }
    }

    return HrmsSelfProfile(
      employeeId: json['employeeId']?.toString() ?? '',
      employeeName: json['employeeName']?.toString() ?? 'Staff Member',
      designation: json['designation']?.toString() ?? 'Specialist',
      department: json['department']?.toString() ?? 'Operations',
      workLocation: json['workLocation']?.toString() ?? 'Corporate HQ',
      photoUrl: json['photoUrl']?.toString(),
      isClockedIn: json['isClockedIn'] == true,
      todayFirstIn: parseDate(json['todayFirstIn']),
      todayLastOut: parseDate(json['todayLastOut']),
      todayStatus: json['todayStatus']?.toString() ?? (json['isClockedIn'] == true ? 'PRESENT' : 'NOT_CLOCKED_IN'),
      monthPresentDays: (json['monthPresentDays'] as num?)?.toDouble() ?? 0.0,
      monthLateDays: int.tryParse(json['monthLateDays']?.toString() ?? '0') ?? 0,
      monthTotalHours: (json['monthTotalHours'] as num?)?.toDouble() ?? 0.0,
      monthOvertimeHours: (json['monthOvertimeHours'] as num?)?.toDouble() ?? 0.0,
      dailyStrip: stripList,
      leaveQuotas: quotas,
      leaveRequests: lRequests,
      todayPunches: tPunches,
    );
  }
}

class HrmsMusterMember {
  final String employeeId;
  final String employeeName;
  final String department;
  final String designation;
  final String? photoUrl;
  final double totalPresentDays;
  final int totalLateDays;
  final int totalHalfDays;
  final double totalHoursWorked;
  final double totalOvertimeHours;
  final String? reportingManagerId;
  final String? reportingManagerName;
  final Map<int, HrmsDayAttendance> days;

  const HrmsMusterMember({
    required this.employeeId,
    required this.employeeName,
    required this.department,
    required this.designation,
    this.photoUrl,
    this.totalPresentDays = 0.0,
    this.totalLateDays = 0,
    this.totalHalfDays = 0,
    this.totalHoursWorked = 0.0,
    this.totalOvertimeHours = 0.0,
    this.reportingManagerId,
    this.reportingManagerName,
    this.days = const {},
  });

  factory HrmsMusterMember.fromJson(Map<String, dynamic> json) {
    final dMap = <int, HrmsDayAttendance>{};
    if (json['days'] is Map) {
      json['days'].forEach((k, v) {
        final dayNum = int.tryParse(k.toString());
        if (dayNum != null && v is Map) {
          dMap[dayNum] = HrmsDayAttendance.fromJson(Map<String, dynamic>.from(v), dayNum);
        }
      });
    }

    return HrmsMusterMember(
      employeeId: json['employeeId']?.toString() ?? '',
      employeeName: json['employeeName']?.toString() ?? 'Staff Member',
      department: json['department']?.toString() ?? 'Operations',
      designation: json['designation']?.toString() ?? 'Specialist',
      photoUrl: json['photoUrl']?.toString(),
      totalPresentDays: (json['totalPresentDays'] as num?)?.toDouble() ?? 0.0,
      totalLateDays: int.tryParse(json['totalLateDays']?.toString() ?? '0') ?? 0,
      totalHalfDays: int.tryParse(json['totalHalfDays']?.toString() ?? '0') ?? 0,
      totalHoursWorked: (json['totalHoursWorked'] as num?)?.toDouble() ?? 0.0,
      totalOvertimeHours: (json['totalOvertimeHours'] as num?)?.toDouble() ?? 0.0,
      reportingManagerId: json['reportingManagerId']?.toString(),
      reportingManagerName: json['reportingManagerName']?.toString(),
      days: dMap,
    );
  }
}

class HrmsRegularizationRequest {
  final String id;
  final String employeeId;
  final String employeeName;
  final String department;
  final String date;
  final DateTime requestedIn;
  final DateTime? requestedOut;
  final String reasonType;
  final String reasonDetails;
  final String status;
  final DateTime submittedAt;
  final String? approvedBy;
  final String? approvalRemarks;

  const HrmsRegularizationRequest({
    required this.id,
    required this.employeeId,
    required this.employeeName,
    required this.department,
    required this.date,
    required this.requestedIn,
    this.requestedOut,
    required this.reasonType,
    required this.reasonDetails,
    required this.status,
    required this.submittedAt,
    this.approvedBy,
    this.approvalRemarks,
  });

  factory HrmsRegularizationRequest.fromJson(Map<String, dynamic> json) {
    DateTime parseDate(dynamic d) {
      if (d == null) return DateTime.now();
      if (d is DateTime) return d;
      return DateTime.tryParse(d.toString()) ?? DateTime.now();
    }

    return HrmsRegularizationRequest(
      id: (json['_id'] ?? json['id'] ?? '').toString(),
      employeeId: json['employeeId']?.toString() ?? '',
      employeeName: json['employeeName']?.toString() ?? 'Staff Member',
      department: json['department']?.toString() ?? 'Operations',
      date: json['date']?.toString() ?? '',
      requestedIn: parseDate(json['requestedIn']),
      requestedOut: json['requestedOut'] != null ? parseDate(json['requestedOut']) : null,
      reasonType: json['reasonType']?.toString() ?? 'MISSED_PUNCH',
      reasonDetails: json['reasonDetails']?.toString() ?? '',
      status: (json['status'] ?? 'PENDING').toString().toUpperCase(),
      submittedAt: parseDate(json['submittedAt'] ?? json['createdAt']),
      approvedBy: json['approvedBy']?.toString(),
      approvalRemarks: json['approvalRemarks']?.toString(),
    );
  }
}

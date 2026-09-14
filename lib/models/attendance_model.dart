class AttendanceModel {
  final String id;
  final String employeeId;
  final String employeeName;
  final DateTime date;
  final DateTime? clockIn;
  final DateTime? clockOut;
  final String status; // 'present', 'late', 'half_day', 'absent', 'on_leave'
  final String? clockInLocation;
  final String? clockOutLocation;
  final String? clockInPhoto;
  final double? workingHours;
  final bool isGeofenceVerified;

  AttendanceModel({
    required this.id,
    required this.employeeId,
    required this.employeeName,
    required this.date,
    this.clockIn,
    this.clockOut,
    required this.status,
    this.clockInLocation,
    this.clockOutLocation,
    this.clockInPhoto,
    this.workingHours,
    this.isGeofenceVerified = true,
  });

  factory AttendanceModel.fromJson(Map<String, dynamic> json) {
    DateTime parseDate(dynamic val) {
      if (val == null) return DateTime.now();
      if (val is DateTime) return val;
      return DateTime.tryParse(val.toString()) ?? DateTime.now();
    }

    DateTime? parseNullableDate(dynamic val) {
      if (val == null) return null;
      if (val is DateTime) return val;
      return DateTime.tryParse(val.toString());
    }

    return AttendanceModel(
      id: json['_id'] ?? json['id'] ?? '',
      employeeId: json['employeeId'] ?? '',
      employeeName: json['employeeName'] ?? 'Employee',
      date: parseDate(json['date'] ?? json['createdAt']),
      clockIn: parseNullableDate(json['clockIn'] ?? json['inTime']),
      clockOut: parseNullableDate(json['clockOut'] ?? json['outTime']),
      status: json['status'] ?? 'present',
      clockInLocation: json['clockInLocation'] ?? json['location'],
      clockOutLocation: json['clockOutLocation'],
      clockInPhoto: json['clockInPhoto'] ?? json['selfieUrl'],
      workingHours: json['workingHours'] != null ? (json['workingHours'] as num).toDouble() : null,
      isGeofenceVerified: json['isGeofenceVerified'] ?? true,
    );
  }
}

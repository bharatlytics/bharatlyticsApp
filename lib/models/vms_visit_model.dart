import 'package:flutter/material.dart';

class VmsVisitModel {
  final String id;
  final String? visitorId;
  final String visitorName;
  final String visitorMobile;
  final String? visitorEmail;
  final String organization;
  final String visitorCategory;
  final String purpose;
  final String hostEmployeeName;
  final String? hostDepartment;
  final String? hostEmail;
  final String? hostEmployeeId;
  final String status;
  final String? passCode;
  final String? passLink;
  final DateTime? expectedArrival;
  final DateTime? expectedDeparture;
  final DateTime? actualArrival;
  final DateTime? actualDeparture;
  final bool isOverstayed;
  final int overstayMinutes;
  final String? rejectionReason;
  final String? photoUrl;
  final String? vehicleNumber;
  final String? belongings;
  final String? lunchPreference;
  final DateTime? createdAt;
  // Host-facing context.
  final bool isWalkin;
  final bool ndaSigned;
  final DateTime? gateArrivalTime;
  final String? approvedBy;
  final DateTime? approvedAt;
  final String? rejectedBy;
  final String? buildingZone;
  /// Photo taken at the gate (check-in snapshot), distinct from the profile photo.
  final String? gatePhotoUrl;
  final String? idType;
  final String? approvalNotes;
  final bool hostExitApproved;
  final DateTime? hostExitApprovedAt;
  final String? hostExitApprovedBy;

  const VmsVisitModel({
    required this.id,
    this.visitorId,
    required this.visitorName,
    required this.visitorMobile,
    this.visitorEmail,
    required this.organization,
    required this.visitorCategory,
    required this.purpose,
    required this.hostEmployeeName,
    this.hostDepartment,
    this.hostEmail,
    this.hostEmployeeId,
    required this.status,
    this.passCode,
    this.passLink,
    this.expectedArrival,
    this.expectedDeparture,
    this.actualArrival,
    this.actualDeparture,
    this.isOverstayed = false,
    this.overstayMinutes = 0,
    this.rejectionReason,
    this.photoUrl,
    this.vehicleNumber,
    this.belongings,
    this.lunchPreference,
    this.createdAt,
    this.isWalkin = false,
    this.ndaSigned = false,
    this.gateArrivalTime,
    this.approvedBy,
    this.approvedAt,
    this.rejectedBy,
    this.buildingZone,
    this.gatePhotoUrl,
    this.idType,
    this.approvalNotes,
    this.hostExitApproved = false,
    this.hostExitApprovedAt,
    this.hostExitApprovedBy,
  });

  /// When the visitor reached the gate (or the request was raised).
  DateTime? get waitingSince => gateArrivalTime ?? (isWalkin ? createdAt : null) ?? actualArrival;

  VmsVisitModel copyWith({
    String? id,
    String? visitorId,
    String? visitorName,
    String? visitorMobile,
    String? visitorEmail,
    String? organization,
    String? visitorCategory,
    String? purpose,
    String? hostEmployeeName,
    String? hostDepartment,
    String? hostEmail,
    String? hostEmployeeId,
    String? status,
    String? passCode,
    String? passLink,
    DateTime? expectedArrival,
    DateTime? expectedDeparture,
    DateTime? actualArrival,
    DateTime? actualDeparture,
    bool? isOverstayed,
    int? overstayMinutes,
    String? rejectionReason,
    String? photoUrl,
    String? vehicleNumber,
    String? belongings,
    String? lunchPreference,
    DateTime? createdAt,
    bool? isWalkin,
    bool? ndaSigned,
    DateTime? gateArrivalTime,
    String? approvedBy,
    DateTime? approvedAt,
    String? rejectedBy,
    String? buildingZone,
    String? gatePhotoUrl,
    String? idType,
    String? approvalNotes,
    bool? hostExitApproved,
    DateTime? hostExitApprovedAt,
    String? hostExitApprovedBy,
  }) {
    return VmsVisitModel(
      id: id ?? this.id,
      visitorId: visitorId ?? this.visitorId,
      visitorName: visitorName ?? this.visitorName,
      visitorMobile: visitorMobile ?? this.visitorMobile,
      visitorEmail: visitorEmail ?? this.visitorEmail,
      organization: organization ?? this.organization,
      visitorCategory: visitorCategory ?? this.visitorCategory,
      purpose: purpose ?? this.purpose,
      hostEmployeeName: hostEmployeeName ?? this.hostEmployeeName,
      hostDepartment: hostDepartment ?? this.hostDepartment,
      hostEmail: hostEmail ?? this.hostEmail,
      hostEmployeeId: hostEmployeeId ?? this.hostEmployeeId,
      status: status ?? this.status,
      passCode: passCode ?? this.passCode,
      passLink: passLink ?? this.passLink,
      expectedArrival: expectedArrival ?? this.expectedArrival,
      expectedDeparture: expectedDeparture ?? this.expectedDeparture,
      actualArrival: actualArrival ?? this.actualArrival,
      actualDeparture: actualDeparture ?? this.actualDeparture,
      isOverstayed: isOverstayed ?? this.isOverstayed,
      overstayMinutes: overstayMinutes ?? this.overstayMinutes,
      rejectionReason: rejectionReason ?? this.rejectionReason,
      photoUrl: photoUrl ?? this.photoUrl,
      vehicleNumber: vehicleNumber ?? this.vehicleNumber,
      belongings: belongings ?? this.belongings,
      lunchPreference: lunchPreference ?? this.lunchPreference,
      createdAt: createdAt ?? this.createdAt,
      isWalkin: isWalkin ?? this.isWalkin,
      ndaSigned: ndaSigned ?? this.ndaSigned,
      gateArrivalTime: gateArrivalTime ?? this.gateArrivalTime,
      approvedBy: approvedBy ?? this.approvedBy,
      approvedAt: approvedAt ?? this.approvedAt,
      rejectedBy: rejectedBy ?? this.rejectedBy,
      buildingZone: buildingZone ?? this.buildingZone,
      gatePhotoUrl: gatePhotoUrl ?? this.gatePhotoUrl,
      idType: idType ?? this.idType,
      approvalNotes: approvalNotes ?? this.approvalNotes,
      hostExitApproved: hostExitApproved ?? this.hostExitApproved,
      hostExitApprovedAt: hostExitApprovedAt ?? this.hostExitApprovedAt,
      hostExitApprovedBy: hostExitApprovedBy ?? this.hostExitApprovedBy,
    );
  }

  bool get isPendingApproval =>
      status == 'pending_approval' || status == 'pending';
  bool get isCheckedIn => status == 'checked_in';
  bool get isCheckedOut => status == 'checked_out';
  bool get isScheduled =>
      status == 'scheduled' || status == 'pre_registered' || status == 'approved';
  bool get isRejected => status == 'rejected' || status == 'declined';
  bool get isExpired => status == 'expired';
  bool get isCancelled => status == 'cancelled' || status == 'canceled';

  /// Booked for a later calendar day (device local time). The gate can't admit
  /// it today; the server enforces the same rule (409 VISIT_NOT_TODAY).
  bool get isForFutureDay {
    final e = expectedArrival;
    if (e == null) return false;
    final now = DateTime.now();
    return DateTime(e.year, e.month, e.day).isAfter(DateTime(now.year, now.month, now.day));
  }

  String get displayStatus {
    switch (status.toLowerCase()) {
      case 'checked_in':
        return isOverstayed ? 'Overstaying' : 'Checked In';
      case 'checked_out':
        return 'Checked Out';
      case 'scheduled':
        return 'Scheduled';
      case 'pending_approval':
      case 'pending':
        return 'Pending Approval';
      case 'rejected':
      case 'declined':
        return 'Rejected';
      case 'expired':
        return 'Expired';
      case 'cancelled':
        return 'Cancelled';
      default:
        return status.replaceAll('_', ' ').toUpperCase();
    }
  }

  Color get statusColor {
    if (isOverstayed) return const Color(0xFFEF4444);
    switch (status.toLowerCase()) {
      case 'checked_in':
        return const Color(0xFF10B981);
      case 'scheduled':
        return const Color(0xFF6366F1);
      case 'pending_approval':
      case 'pending':
        return const Color(0xFFF59E0B);
      case 'checked_out':
        return const Color(0xFF64748B);
      case 'rejected':
      case 'declined':
      case 'cancelled':
      case 'expired':
        return const Color(0xFFEF4444);
      default:
        return const Color(0xFF6B7280);
    }
  }

  /// Base host for resolving relative image paths returned by the API
  /// (e.g. "/api/employees/image/123" or "/uploads/x.jpg").
  static const String _imageBase = 'https://app.bharatlytics.com/blgroup';

  /// Convert a possibly-relative image path into an absolute, loadable URL.
  static String? resolveImageUrl(dynamic raw) {
    if (raw == null) return null;
    final v = raw.toString().trim();
    if (v.isEmpty) return null;
    if (v.startsWith('http://') || v.startsWith('https://') || v.startsWith('data:')) {
      return v;
    }
    if (v.startsWith('/')) return '$_imageBase$v';
    return '$_imageBase/api/employees/image/$v';
  }

  factory VmsVisitModel.fromJson(Map<String, dynamic> json) {
    // The server stores timestamps in UTC (ISO-8601 with a trailing 'Z').
    // DateTime.tryParse keeps a 'Z' value as UTC, and DateFormat.format() prints
    // whatever zone the DateTime carries — so an 11:08 IST visit (05:38Z) showed
    // as 05:38 on the kiosk. Normalise to LOCAL time at the parse boundary so
    // every downstream display and comparison (early/late, "date passed") is in
    // the device's timezone automatically.
    DateTime? parseDate(dynamic val) {
      if (val == null) return null;
      final dt = val is DateTime ? val : DateTime.tryParse(val.toString());
      return dt?.toLocal();
    }

    final passCodeVal = json['passCode'] ?? json['qrCode'];
    final dynamicPassLink = json['passLink'] ??
        (passCodeVal != null
            ? 'https://app.bharatlytics.com/blgroup/vms/pass/$passCodeVal'
            : null);

    return VmsVisitModel(
      id: (json['_id'] ?? json['id'] ?? '').toString(),
      // NOTE the parentheses. Written without them as
      //   json['visitorId'] ?? json['visitor'] is Map ? ... : ...
      // Dart parses the ternary CONDITION as `json['visitorId'] ?? (json['visitor'] is Map)`,
      // which is a String whenever visitorId exists → "String is not a subtype
      // of bool" at runtime. That threw for EVERY real visit, so visits silently
      // failed to parse and the kiosk reported "no visit" / "could not verify".
      visitorId: (json['visitorId'] ?? (json['visitor'] is Map ? json['visitor']['_id'] : null))?.toString(),
      visitorName: (json['visitorName'] ?? json['fullName'] ?? 'Visitor').toString().trim(),
      visitorMobile: (json['visitorMobile'] ?? json['phone'] ?? '').toString().trim(),
      visitorEmail: json['visitorEmail'] ?? json['email'],
      organization: (json['organization'] ?? json['companyName'] ?? 'Visitor').toString().trim(),
      visitorCategory: (json['visitorCategory'] ?? 'Client / Business Guest').toString(),
      purpose: (json['purpose'] ?? 'Business Meeting').toString(),
      hostEmployeeName: (json['hostEmployeeName'] ?? json['hostName'] ?? 'Host').toString().trim(),
      hostDepartment: (json['hostDepartment'] ?? json['department'])?.toString().trim(),
      hostEmail: json['hostEmail'],
      hostEmployeeId: json['hostEmployeeId']?.toString(),
      status: (json['status'] ?? 'scheduled').toString().toLowerCase(),
      passCode: passCodeVal?.toString(),
      passLink: dynamicPassLink,
      expectedArrival: parseDate(json['expectedArrival']),
      expectedDeparture: parseDate(json['expectedDeparture']),
      actualArrival: parseDate(json['actualArrival']),
      actualDeparture: parseDate(json['actualDeparture']),
      isOverstayed: json['isOverstayed'] == true || json['isOverstay'] == true,
      overstayMinutes: json['overstayMinutes'] is int
          ? json['overstayMinutes']
          : (int.tryParse(json['overstayMinutes']?.toString() ?? '0') ?? 0),
      rejectionReason: json['rejectionReason']?.toString(),
      photoUrl: resolveImageUrl(json['photoUrl'] ?? json['visitorPhoto'] ?? json['checkinSnapshot']),
      vehicleNumber: json['vehicleNumber']?.toString(),
      belongings: json['belongings'] is String
          ? json['belongings']
          : (json['belongings'] is List ? (json['belongings'] as List).join(', ') : null),
      lunchPreference: json['lunchPreference']?.toString(),
      createdAt: parseDate(json['createdAt']),
      isWalkin: json['isWalkin'] == true,
      ndaSigned: json['ndaAccepted'] == true ||
          (json['signatureUrl']?.toString().isNotEmpty ?? false) ||
          (json['signatureData']?.toString().isNotEmpty ?? false),
      gateArrivalTime: parseDate(json['gateArrivalTime']),
      approvedBy: json['approvedBy']?.toString(),
      approvedAt: parseDate(json['approvedAt']),
      rejectedBy: json['rejectedBy']?.toString(),
      buildingZone: (json['buildingZone'] ?? json['plantName'] ?? json['entityName'])?.toString(),
      gatePhotoUrl: resolveImageUrl(json['gatePhotoUrl'] ?? json['checkinSnapshot']),
      idType: json['idType']?.toString(),
      approvalNotes: json['approvalNotes']?.toString(),
      hostExitApproved: json['hostExitApproved'] == true,
      hostExitApprovedAt: parseDate(json['hostExitApprovedAt']),
      hostExitApprovedBy: json['hostExitApprovedBy']?.toString(),
    );
  }
}

class VisitorModel {
  final String id;
  final String fullName;
  final String phone;
  final String? email;
  final String? companyName;
  final String hostName;
  final String? hostEmail;
  final String purpose;
  final String status; // 'pre_registered', 'checked_in', 'checked_out', 'rejected', 'overstay'
  final String? badgeNumber;
  final String? passCode;
  final String? photoUrl;
  final DateTime expectedArrival;
  final DateTime? checkInTime;
  final DateTime? checkOutTime;
  final String? locationName;
  final bool isOverstay;
  final int overstayMinutes;

  VisitorModel({
    required this.id,
    required this.fullName,
    required this.phone,
    this.email,
    this.companyName,
    required this.hostName,
    this.hostEmail,
    required this.purpose,
    required this.status,
    this.badgeNumber,
    this.passCode,
    this.photoUrl,
    required this.expectedArrival,
    this.checkInTime,
    this.checkOutTime,
    this.locationName,
    this.isOverstay = false,
    this.overstayMinutes = 0,
  });

  factory VisitorModel.fromJson(Map<String, dynamic> json) {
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

    return VisitorModel(
      id: json['_id'] ?? json['id'] ?? '',
      fullName: json['fullName'] ?? json['name'] ?? 'Visitor',
      phone: json['phone'] ?? json['mobileNumber'] ?? '',
      email: json['email'],
      companyName: json['companyName'] ?? json['fromCompany'] ?? 'Visitor Co.',
      hostName: json['hostName'] ?? json['host']?['name'] ?? 'Host Employee',
      hostEmail: json['hostEmail'] ?? json['host']?['email'],
      purpose: json['purpose'] ?? json['visitPurpose'] ?? 'Business Meeting',
      status: json['status'] ?? 'pre_registered',
      badgeNumber: json['badgeNumber'] ?? json['passNumber'],
      passCode: json['passCode'] ?? json['qrCode'],
      photoUrl: json['photoUrl'] ?? json['avatarUrl'],
      expectedArrival: parseDate(json['expectedArrival'] ?? json['scheduledAt'] ?? json['createdAt']),
      checkInTime: parseNullableDate(json['checkInTime'] ?? json['checkedInAt']),
      checkOutTime: parseNullableDate(json['checkOutTime'] ?? json['checkedOutAt']),
      locationName: json['locationName'] ?? json['facilityName'] ?? 'Main Plant',
      isOverstay: json['isOverstay'] == true || json['status'] == 'overstay',
      overstayMinutes: json['overstayMinutes'] is int ? json['overstayMinutes'] : 0,
    );
  }
}

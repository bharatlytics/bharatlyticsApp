class CctvAlertModel {
  final String id;
  final String title;
  final String eventType; // 'intrusion', 'no_helmet', 'no_vest', 'vehicle_anpr', 'unauthorized_access', 'overcrowding'
  final String severity; // 'critical', 'warning', 'info'
  final String cameraName;
  final String location;
  final DateTime timestamp;
  final String? snapshotUrl;
  final String? videoClipUrl;
  final bool isAcknowledged;
  final String? acknowledgedBy;
  final DateTime? acknowledgedAt;
  final double? confidence;
  final String? licensePlate;
  final String? personName;

  CctvAlertModel({
    required this.id,
    required this.title,
    required this.eventType,
    required this.severity,
    required this.cameraName,
    required this.location,
    required this.timestamp,
    this.snapshotUrl,
    this.videoClipUrl,
    this.isAcknowledged = false,
    this.acknowledgedBy,
    this.acknowledgedAt,
    this.confidence,
    this.licensePlate,
    this.personName,
  });

  factory CctvAlertModel.fromJson(Map<String, dynamic> json) {
    DateTime parseDate(dynamic val) {
      if (val == null) return DateTime.now();
      if (val is DateTime) return val;
      return DateTime.tryParse(val.toString()) ?? DateTime.now();
    }

    return CctvAlertModel(
      id: json['_id'] ?? json['id'] ?? '',
      title: json['title'] ?? json['eventDescription'] ?? 'AI Security Detection',
      eventType: json['eventType'] ?? json['type'] ?? 'intrusion',
      severity: json['severity'] ?? (json['priority'] == 'high' ? 'critical' : 'warning'),
      cameraName: json['cameraName'] ?? json['meta']?['cameraName'] ?? json['camera']?['name'] ?? 'CAM-01 (Main Perimeter)',
      location: json['location'] ?? json['facility'] ?? 'Plant 1',
      timestamp: parseDate(json['timestamp'] ?? json['createdAt']),
      snapshotUrl: json['snapshotUrl'] ?? json['imageUrl'] ?? json['thumbnailUrl'],
      videoClipUrl: json['videoClipUrl'] ?? json['clipUrl'],
      isAcknowledged: json['isAcknowledged'] == true || json['status'] == 'acknowledged',
      acknowledgedBy: json['acknowledgedBy'] ?? json['ackByName'] ?? json['ackBy'],
      confidence: (json['confidence'] ?? json['meta']?['confidence']) != null
          ? ((json['confidence'] ?? json['meta']?['confidence']) as num).toDouble()
          : null,
      licensePlate: json['licensePlate'] ?? json['plateNumber'],
      personName: json['personName'] ?? json['matchedName'],
    );
  }
}

// People Tracking & CCTV data models.
//
// Mirrors the response shapes of `server/modules/people-tracking/routes/*`.
// Parsing is tolerant (`_id` vs `id`, string vs number) because the edge
// ingest paths write slightly different shapes. Counts default to 0 via `??`
// so a legitimate zero is never replaced by a fallback.

String _str(dynamic v, [String fallback = '']) {
  if (v == null) return fallback;
  final s = v.toString().trim();
  return s.isEmpty ? fallback : s;
}

int _int(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.round();
  return int.tryParse(v?.toString() ?? '') ?? double.tryParse(v?.toString() ?? '')?.round() ?? 0;
}

double _double(dynamic v) {
  if (v is num) return v.toDouble();
  return double.tryParse(v?.toString() ?? '') ?? 0;
}

bool _bool(dynamic v) => v == true || v?.toString().toLowerCase() == 'true';

DateTime? _date(dynamic v) {
  if (v == null) return null;
  if (v is int) return DateTime.fromMillisecondsSinceEpoch(v, isUtc: true);
  if (v is Map && v[r'$date'] != null) return _date(v[r'$date']);
  return DateTime.tryParse(v.toString());
}

/// Normalises FR confidence to a 0-100 percentage (edge sends 0-1 or 0-100).
double _confidencePct(dynamic v) {
  final c = _double(v);
  if (c <= 0) return 0;
  if (c <= 1) return c * 100;
  if (c > 100) return c / 100;
  return c;
}

/// IN / OUT from an explicit direction, falling back to the camera class.
String _direction(dynamic direction, dynamic classification) {
  final d = _str(direction).toUpperCase();
  if (d == 'IN' || d == 'OUT') return d;
  final c = _str(classification).toUpperCase();
  return c == 'EXIT' ? 'OUT' : 'IN';
}

// ─────────────────────────────────────────────────────────────────────────────
// Cameras
// ─────────────────────────────────────────────────────────────────────────────

enum PtCameraHealth { live, frameLoss, authFailure, offline }

class PtCamera {
  final String id;
  final String name;
  final String location;
  final String ipAddress;
  final int port;
  final String rtspUrl; // credentials masked by the server in lite mode
  final String sourceType;
  final String? nvrChannel;
  final String manufacturer;
  final String model;
  final String resolution;
  final int fps;
  final String classification; // ENTRY | EXIT | BIDIRECTIONAL | INTERNAL
  final List<String> aiModules;
  final bool isOnline;
  final bool isFrameLoss;
  final int frameLossDurationSec;
  final String? offlineReason;
  final int? networkLatencyMs;
  final bool authFailure;
  final bool hasFrame;
  final DateTime? lastFrameAt;
  final String? orgUnitId;

  /// Inline base64 frame, present only when the list was fetched WITHOUT
  /// `lite=1` (fallback path for servers lacking the /frame endpoint). Null in
  /// lite responses.
  final String? inlineFrame;

  const PtCamera({
    required this.id,
    required this.name,
    required this.location,
    required this.ipAddress,
    required this.port,
    required this.rtspUrl,
    required this.sourceType,
    required this.nvrChannel,
    required this.manufacturer,
    required this.model,
    required this.resolution,
    required this.fps,
    required this.classification,
    required this.aiModules,
    required this.isOnline,
    required this.isFrameLoss,
    required this.frameLossDurationSec,
    required this.offlineReason,
    required this.networkLatencyMs,
    required this.authFailure,
    required this.hasFrame,
    required this.lastFrameAt,
    required this.orgUnitId,
    this.inlineFrame,
  });

  factory PtCamera.fromJson(Map<String, dynamic> j) {
    final status = _str(j['status']).toLowerCase();
    final net = _str(j['networkStatus']).toLowerCase();
    final authFail = _str(j['authStatus']) == '401_unauthorized' ||
        _str(j['errorCode']) == '401_UNAUTHORIZED' ||
        _str(j['lastNetworkError']).contains('401');
    final modules = j['aiModules'];
    return PtCamera(
      id: _str(j['_id'] ?? j['id']),
      name: _str(j['name'] ?? j['cameraName'], 'CCTV Camera'),
      location: _str(j['location'], 'Unassigned location'),
      ipAddress: _str(j['ipAddress']),
      port: _int(j['port']) == 0 ? 554 : _int(j['port']),
      rtspUrl: _str(j['rtspUrl']),
      sourceType: _str(j['sourceType'], 'DIRECT_CAMERA'),
      nvrChannel: j['nvrChannel']?.toString(),
      manufacturer: _str(j['manufacturer']),
      model: _str(j['model']),
      resolution: _str(j['resolution']),
      fps: _int(j['fps']),
      classification: _str(j['cameraClassification'] ?? j['direction'], 'ENTRY').toUpperCase(),
      aiModules: modules is List ? modules.map((e) => e.toString()).toList() : const [],
      // Prefer the server's authoritative computed liveness; fall back to the
      // legacy string status for older API responses.
      isOnline: j['isOnline'] is bool
          ? j['isOnline'] as bool
          : (j['liveness'] is Map && (j['liveness'] as Map)['isOnline'] is bool
              ? (j['liveness'] as Map)['isOnline'] as bool
              : (status == 'online' || net == 'online')),
      isFrameLoss: j['liveness'] is Map && (j['liveness'] as Map)['isFrameLoss'] is bool
          ? (j['liveness'] as Map)['isFrameLoss'] as bool
          : _bool(j['isFrameLoss']),
      frameLossDurationSec: _int(j['frameLossDurationSec']),
      offlineReason: j['offlineReason']?.toString(),
      networkLatencyMs: j['networkLatency'] == null ? null : _int(j['networkLatency']),
      authFailure: authFail,
      // Full (non-lite) responses carry lastFrame; lite responses carry hasFrame.
      hasFrame: _bool(j['hasFrame']) || _str(j['lastFrame']).isNotEmpty,
      lastFrameAt: _date(j['lastFrameAt']),
      orgUnitId: j['orgUnitId']?.toString(),
      inlineFrame: _str(j['lastFrame']).isEmpty ? null : j['lastFrame'].toString(),
    );
  }

  /// Same rule as the web monitor wall: online AND frames flowing.
  bool get isLive => isOnline && !isFrameLoss && !authFailure;

  PtCameraHealth get health {
    if (authFailure) return PtCameraHealth.authFailure;
    if (isLive) return PtCameraHealth.live;
    if (isOnline && isFrameLoss) return PtCameraHealth.frameLoss;
    return PtCameraHealth.offline;
  }

  String get directionLabel {
    switch (classification) {
      case 'EXIT':
        return 'EXIT';
      case 'BIDIRECTIONAL':
        return 'DUAL';
      case 'INTERNAL':
        return 'INTERNAL';
      default:
        return 'ENTRY';
    }
  }
}

/// Live frame for a single camera (`GET /cameras/:id/frame`).
class PtCameraFrame {
  final String? frame;
  final DateTime? lastFrameAt;
  final bool isOnline;
  final bool isFrameLoss;
  final int frameLossDurationSec;
  final String? offlineReason;
  final int? networkLatencyMs;
  final bool authFailure;

  const PtCameraFrame({
    required this.frame,
    required this.lastFrameAt,
    required this.isOnline,
    required this.isFrameLoss,
    required this.frameLossDurationSec,
    required this.offlineReason,
    required this.networkLatencyMs,
    required this.authFailure,
  });

  factory PtCameraFrame.fromJson(Map<String, dynamic> j) => PtCameraFrame(
        frame: _str(j['frame']).isEmpty ? null : j['frame'].toString(),
        lastFrameAt: _date(j['lastFrameAt']),
        isOnline: _str(j['status']).toLowerCase() == 'online',
        isFrameLoss: _bool(j['isFrameLoss']),
        frameLossDurationSec: _int(j['frameLossDurationSec']),
        offlineReason: j['offlineReason']?.toString(),
        networkLatencyMs: j['networkLatency'] == null ? null : _int(j['networkLatency']),
        authFailure: _str(j['authStatus']) == '401_unauthorized',
      );

  bool get isLive => isOnline && !isFrameLoss && !authFailure;
}

class PtOfflineCamera {
  final String id;
  final String name;
  final String location;
  final String reason;
  final int downtimeSec;

  const PtOfflineCamera({
    required this.id,
    required this.name,
    required this.location,
    required this.reason,
    required this.downtimeSec,
  });

  factory PtOfflineCamera.fromJson(Map<String, dynamic> j) => PtOfflineCamera(
        id: _str(j['_id'] ?? j['id']),
        name: _str(j['name'], 'CCTV Feed'),
        location: _str(j['location']),
        reason: _str(j['reason'], 'Heartbeat timeout'),
        downtimeSec: _int(j['downtimeDurationSec']),
      );
}

class PtCameraStats {
  final int total;
  final int online;
  final int offline;
  final int frameLossCount;
  final int authFailureCount;
  final bool hasEscalation;
  final String escalationSeverity; // CRITICAL | HIGH | NORMAL
  final List<PtOfflineCamera> offlineCameras;

  const PtCameraStats({
    this.total = 0,
    this.online = 0,
    this.offline = 0,
    this.frameLossCount = 0,
    this.authFailureCount = 0,
    this.hasEscalation = false,
    this.escalationSeverity = 'NORMAL',
    this.offlineCameras = const [],
  });

  factory PtCameraStats.fromJson(Map<String, dynamic> j) => PtCameraStats(
        total: _int(j['total']),
        online: _int(j['online']),
        offline: _int(j['offline']),
        frameLossCount: _int(j['frameLossCount']),
        authFailureCount: _int(j['authFailureCount']),
        hasEscalation: _bool(j['hasEscalation']),
        escalationSeverity: _str(j['escalationSeverity'], 'NORMAL').toUpperCase(),
        offlineCameras: (j['offlineCameras'] is List)
            ? (j['offlineCameras'] as List)
                .whereType<Map>()
                .map((e) => PtOfflineCamera.fromJson(Map<String, dynamic>.from(e)))
                .toList()
            : const [],
      );

  double get uptimePct => total == 0 ? 0 : (online / total) * 100;
}

class PtDowntimeBucket {
  final DateTime? timestamp;
  final int uptimePct;
  final bool isCurrent;

  const PtDowntimeBucket({required this.timestamp, required this.uptimePct, required this.isCurrent});

  factory PtDowntimeBucket.fromJson(Map<String, dynamic> j) => PtDowntimeBucket(
        timestamp: _date(j['timestamp']),
        uptimePct: _int(j['uptimePct']),
        isCurrent: _bool(j['isCurrent']),
      );
}

class PtDowntimeIncident {
  final String type;
  final String reason;
  final DateTime? startedAt;
  final DateTime? endedAt;
  final bool isOngoing;
  final int durationMinutes;

  const PtDowntimeIncident({
    required this.type,
    required this.reason,
    required this.startedAt,
    required this.endedAt,
    required this.isOngoing,
    required this.durationMinutes,
  });

  factory PtDowntimeIncident.fromJson(Map<String, dynamic> j) => PtDowntimeIncident(
        type: _str(j['type'], 'FRAME_DROP_DOWNTIME'),
        reason: _str(j['reason'], 'Video frames stopped syncing'),
        startedAt: _date(j['startedAt'] ?? j['timestamp']),
        endedAt: _date(j['endedAt']),
        isOngoing: _bool(j['isOngoing']),
        durationMinutes: _int(j['durationMinutes']),
      );
}

class PtCameraDowntime {
  final double uptimePercentage;
  final int totalDowntimeMinutes;
  final bool isFrameLoss;
  final int currentFrameAgeSec;
  final List<PtDowntimeBucket> buckets;
  final List<PtDowntimeIncident> incidents;

  const PtCameraDowntime({
    required this.uptimePercentage,
    required this.totalDowntimeMinutes,
    required this.isFrameLoss,
    required this.currentFrameAgeSec,
    required this.buckets,
    required this.incidents,
  });

  factory PtCameraDowntime.fromJson(Map<String, dynamic> j) => PtCameraDowntime(
        uptimePercentage: _double(j['uptimePercentage']),
        totalDowntimeMinutes: _int(j['totalDowntimeMinutes']),
        isFrameLoss: _bool(j['isFrameLoss']),
        currentFrameAgeSec: _int(j['currentFrameAgeSec']),
        buckets: (j['hourlyBuckets'] is List)
            ? (j['hourlyBuckets'] as List)
                .whereType<Map>()
                .map((e) => PtDowntimeBucket.fromJson(Map<String, dynamic>.from(e)))
                .toList()
            : const [],
        incidents: (j['incidents'] is List)
            ? (j['incidents'] as List)
                .whereType<Map>()
                .map((e) => PtDowntimeIncident.fromJson(Map<String, dynamic>.from(e)))
                .toList()
            : const [],
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Detections / movement
// ─────────────────────────────────────────────────────────────────────────────

/// One face-recognition sighting from `GET /events`.
class PtEvent {
  final String id;
  final String employeeId;
  final String name;
  final String department;
  final bool isVisitor;
  final String cameraId;
  final String cameraName;
  final String location;
  final String direction; // IN | OUT
  final double confidence; // 0-100
  final DateTime? timestamp;
  final bool hasFrame;
  final String eventType;
  final bool isEscalation;
  final String? escalationReason;
  final bool hasValidVisit;
  final String? visitHostName;
  final String? visitPurpose;

  const PtEvent({
    required this.id,
    required this.employeeId,
    required this.name,
    required this.department,
    required this.isVisitor,
    required this.cameraId,
    required this.cameraName,
    required this.location,
    required this.direction,
    required this.confidence,
    required this.timestamp,
    required this.hasFrame,
    required this.eventType,
    required this.isEscalation,
    required this.escalationReason,
    required this.hasValidVisit,
    required this.visitHostName,
    required this.visitPurpose,
  });

  factory PtEvent.fromJson(Map<String, dynamic> j) {
    final visit = j['visitInfo'] is Map ? Map<String, dynamic>.from(j['visitInfo']) : const <String, dynamic>{};
    final isVisitor = _bool(j['isVisitor']) || _str(j['actorType']).toLowerCase() == 'visitor';
    return PtEvent(
      id: _str(j['_id'] ?? j['eventId'] ?? j['id']),
      employeeId: _str(j['employeeId']),
      name: _str(j['employeeName'] ?? j['name'], 'Unknown Subject'),
      department: _str(j['department'], isVisitor ? 'Visitor' : 'General'),
      isVisitor: isVisitor,
      cameraId: _str(j['cameraId']),
      cameraName: _str(j['cameraName'], 'CCTV Camera'),
      location: _str(j['location']),
      direction: _direction(j['direction'], j['cameraClassification']),
      confidence: _confidencePct(j['confidence']),
      timestamp: _date(j['timestamp']),
      hasFrame: _bool(j['hasFrame']) || _str(j['frame']).isNotEmpty,
      eventType: _str(j['eventType'], 'identified'),
      isEscalation: _bool(j['isEscalation']) || _str(j['escalationStatus']).toUpperCase() == 'ESCALATION',
      escalationReason: j['escalationReason']?.toString(),
      hasValidVisit: j['hasValidVisit'] != false,
      visitHostName: visit['hostName']?.toString(),
      visitPurpose: visit['purpose']?.toString(),
    );
  }

  bool get isWatchlist => eventType == 'watchlist_incident';
}

/// One sighting inside a subject's movement history (`reports/employee-fr`).
class PtSighting {
  final String eventId;
  final String cameraId;
  final String cameraName;
  final String location;
  final String direction; // IN | OUT
  final double confidence;
  final DateTime timestamp;
  final bool hasFrame;

  const PtSighting({
    required this.eventId,
    required this.cameraId,
    required this.cameraName,
    required this.location,
    required this.direction,
    required this.confidence,
    required this.timestamp,
    required this.hasFrame,
  });

  static PtSighting? fromJson(Map<String, dynamic> j) {
    final ts = _date(j['timestamp']);
    if (ts == null) return null;
    return PtSighting(
      eventId: _str(j['eventId'] ?? j['_id']),
      cameraId: _str(j['cameraId']),
      cameraName: _str(j['cameraName'], 'CCTV Camera'),
      location: _str(j['location']),
      direction: _direction(j['direction'], j['cameraClassification']),
      confidence: _confidencePct(j['confidence']),
      timestamp: ts,
      hasFrame: _bool(j['hasFrame']) || _str(j['frame']).isNotEmpty,
    );
  }
}

/// A person (employee or visitor) with all sightings in the report window.
class PtSubject {
  final String key;
  final String employeeId;
  final String name;
  final String department;
  final bool isVisitor;
  final bool isEscalation;
  final String? escalationReason;
  final String? registeredPhoto;
  final List<PtSighting> sightings; // ascending by time

  const PtSubject({
    required this.key,
    required this.employeeId,
    required this.name,
    required this.department,
    required this.isVisitor,
    required this.isEscalation,
    required this.escalationReason,
    required this.registeredPhoto,
    required this.sightings,
  });

  factory PtSubject.fromJson(Map<String, dynamic> j) {
    final hist = (j['history'] is List)
        ? (j['history'] as List)
            .whereType<Map>()
            .map((e) => PtSighting.fromJson(Map<String, dynamic>.from(e)))
            .whereType<PtSighting>()
            .toList()
        : <PtSighting>[];
    hist.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    final empId = _str(j['employeeId']);
    final name = _str(j['employeeName'], 'Unknown Subject');
    final isVisitor = _bool(j['isVisitor']) || _str(j['actorType']).toLowerCase() == 'visitor';
    return PtSubject(
      key: (empId.isNotEmpty && empId != 'EMP-N/A' && empId != 'EMP-UNKNOWN') ? empId : name,
      employeeId: empId,
      name: name,
      department: _str(j['department'], isVisitor ? 'Visitor' : 'General'),
      isVisitor: isVisitor,
      isEscalation: _bool(j['isEscalation']),
      escalationReason: j['escalationReason']?.toString(),
      registeredPhoto: j['registeredPhoto']?.toString(),
      sightings: hist,
    );
  }

  bool get isUnknown => name == 'Unknown Subject' || name == 'Unknown Employee';
}

/// Presence anomaly flags for the in/out report.
enum PtPresenceFlag { balanced, exitOnly, noExitRecorded, escalation }

/// Computed in/out summary for one subject on one day.
class PtPresenceRow {
  final PtSubject subject;
  final DateTime firstSeen;
  final DateTime lastSeen;
  final String firstCamera;
  final String lastCamera;
  final DateTime? firstIn;
  final DateTime? lastOut;
  final bool isInside;
  final Duration timeOnSite;
  final bool isActiveSession;
  final int inCount;
  final int outCount;
  final int passes; // sightings clubbed within 3 minutes
  final PtPresenceFlag flag;

  const PtPresenceRow({
    required this.subject,
    required this.firstSeen,
    required this.lastSeen,
    required this.firstCamera,
    required this.lastCamera,
    required this.firstIn,
    required this.lastOut,
    required this.isInside,
    required this.timeOnSite,
    required this.isActiveSession,
    required this.inCount,
    required this.outCount,
    required this.passes,
    required this.flag,
  });

  /// Builds the row from a subject's sightings. [isToday] controls whether a
  /// subject still inside accrues time up to [now].
  static PtPresenceRow? compute(PtSubject s, {required bool isToday, DateTime? now}) {
    final list = s.sightings;
    if (list.isEmpty) return null;
    final clock = now ?? DateTime.now();
    final first = list.first;
    final last = list.last;
    final ins = list.where((e) => e.direction == 'IN').toList();
    final outs = list.where((e) => e.direction == 'OUT').toList();
    final isInside = last.direction == 'IN';
    final firstIn = ins.isNotEmpty ? ins.first.timestamp : null;
    final lastOut = (!isInside && outs.isNotEmpty) ? outs.last.timestamp : null;

    final start = firstIn ?? first.timestamp;
    Duration onSite;
    var active = false;
    if (lastOut != null) {
      onSite = lastOut.difference(start);
    } else if (isToday && isInside) {
      onSite = clock.difference(start);
      active = true;
    } else {
      onSite = last.timestamp.difference(start);
    }
    if (onSite.isNegative) onSite = Duration.zero;

    var passes = 1;
    for (var i = 1; i < list.length; i++) {
      if (list[i].timestamp.difference(list[i - 1].timestamp) > const Duration(minutes: 3)) passes++;
    }

    PtPresenceFlag flag;
    if (s.isVisitor && s.isEscalation) {
      flag = PtPresenceFlag.escalation;
    } else if (ins.isEmpty && outs.isNotEmpty) {
      flag = PtPresenceFlag.exitOnly;
    } else if (!isToday && isInside) {
      flag = PtPresenceFlag.noExitRecorded;
    } else {
      flag = PtPresenceFlag.balanced;
    }

    return PtPresenceRow(
      subject: s,
      firstSeen: first.timestamp,
      lastSeen: last.timestamp,
      firstCamera: first.cameraName,
      lastCamera: last.cameraName,
      firstIn: firstIn,
      lastOut: lastOut,
      isInside: isInside,
      timeOnSite: onSite,
      isActiveSession: active,
      inCount: ins.length,
      outCount: outs.length,
      passes: passes,
      flag: flag,
    );
  }
}

/// Aggregate KPIs for the in/out report.
class PtPresenceSummary {
  final int totalPeople;
  final int inside;
  final int exited;
  final int employees;
  final int visitors;
  final int escalations;
  final int anomalies;
  final int totalIn;
  final int totalOut;
  final Duration avgTimeOnSite;
  final List<int> hourlyIn; // 24 IST hours
  final List<int> hourlyOut;

  const PtPresenceSummary({
    this.totalPeople = 0,
    this.inside = 0,
    this.exited = 0,
    this.employees = 0,
    this.visitors = 0,
    this.escalations = 0,
    this.anomalies = 0,
    this.totalIn = 0,
    this.totalOut = 0,
    this.avgTimeOnSite = Duration.zero,
    this.hourlyIn = const [],
    this.hourlyOut = const [],
  });
}

// ─────────────────────────────────────────────────────────────────────────────
// Zones
// ─────────────────────────────────────────────────────────────────────────────

class PtZone {
  final String id;
  final String name;
  final String type;
  final String level;
  final int maxOccupancy;
  final int currentOccupancy;
  final int inCount;
  final int outCount;
  final int cameraCount;
  final String description;

  const PtZone({
    required this.id,
    required this.name,
    required this.type,
    required this.level,
    required this.maxOccupancy,
    required this.currentOccupancy,
    required this.inCount,
    required this.outCount,
    required this.cameraCount,
    required this.description,
  });

  factory PtZone.fromJson(Map<String, dynamic> j) => PtZone(
        id: _str(j['_id'] ?? j['id']),
        name: _str(j['name'], 'Zone'),
        type: _str(j['type'], 'general'),
        level: _str(j['level'], 'Ground'),
        maxOccupancy: _int(j['maxOccupancy']),
        currentOccupancy: _int(j['currentOccupancy']),
        inCount: _int(j['inCount']),
        outCount: _int(j['outCount']),
        cameraCount: j['cameraPlacements'] is List ? (j['cameraPlacements'] as List).length : 0,
        description: _str(j['description']),
      );

  double get loadPct => maxOccupancy <= 0 ? 0 : (currentOccupancy / maxOccupancy * 100).clamp(0, 100).toDouble();
}

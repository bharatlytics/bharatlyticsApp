import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../platform/client_platform.dart';
import '../utils/log.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../constants/app_constants.dart';
import '../network/api_client.dart';
import '../security/device_fingerprint_service.dart';
import '../../models/user_model.dart';

enum LocationTraceStatus {
  idle,
  syncing,
  synced,
  queuedOffline,
  error,
}

class LocationTraceItem {
  final String id;
  final DateTime timestamp;
  final double latitude;
  final double longitude;
  final double accuracy;
  final String source;
  final String status;
  final String? address;

  LocationTraceItem({
    required this.id,
    required this.timestamp,
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    required this.source,
    required this.status,
    this.address,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'timestamp': timestamp.toIso8601String(),
    'latitude': latitude,
    'longitude': longitude,
    'accuracy': accuracy,
    'source': source,
    'status': status,
    if (address != null) 'address': address,
  };

  factory LocationTraceItem.fromJson(Map<String, dynamic> json) => LocationTraceItem(
    id: json['id']?.toString() ?? 'trace_${DateTime.now().millisecondsSinceEpoch}',
    timestamp: json['timestamp'] != null
        ? DateTime.tryParse(json['timestamp'].toString()) ?? DateTime.now()
        : DateTime.now(),
    latitude: (json['latitude'] as num?)?.toDouble() ?? 0.0,
    longitude: (json['longitude'] as num?)?.toDouble() ?? 0.0,
    accuracy: (json['accuracy'] as num?)?.toDouble() ?? 0.0,
    source: json['source']?.toString() ?? 'UNKNOWN',
    status: json['status']?.toString() ?? 'SYNCED',
    address: json['address']?.toString(),
  );
}

/// Continuous 30-Minute Location Trace Service
///
/// Automatically tracks authenticated user locations at 30-minute intervals,
/// transmits live coordinates & telemetry to the Bharatlytics server,
/// and stores breadcrumb trails with offline-queuing resiliency.
class LocationTraceService extends ChangeNotifier {
  static final LocationTraceService _instance = LocationTraceService._internal();
  factory LocationTraceService() => _instance;
  LocationTraceService._internal() {
    _loadPersistedTraceLogs();
  }

  final ApiClient _apiClient = ApiClient();

  Timer? _periodicTimer;
  UserModel? _currentUser;
  String? _deviceId;

  /// Offline queue cap — prevents unbounded SharedPreferences growth.
  static const int maxPendingTraces = 200;

  /// Queued traces older than this are dropped on flush: the heartbeat route
  /// stamps points with server time, so replaying stale fixes would record a
  /// wrong "current" location.
  static const Duration maxReplayAge = Duration(minutes: 10);

  bool _isTracking = false;
  LocationTraceStatus _status = LocationTraceStatus.idle;
  DateTime? _lastTraceTime;
  DateTime? _nextScheduledTraceTime;
  Map<String, dynamic>? _lastLocation;
  int _totalTracesSent = 0;
  String? _lastError;
  final List<LocationTraceItem> _traceLogs = [];

  // Getters
  bool get isTracking => _isTracking;
  LocationTraceStatus get status => _status;
  /// The live session token (ApiClient attaches it to every request; kept for
  /// existing callers).
  String? get currentToken => ApiClient.currentToken;
  DateTime? get lastTraceTime => _lastTraceTime;
  DateTime? get nextScheduledTraceTime => _nextScheduledTraceTime;
  Map<String, dynamic>? get lastLocation => _lastLocation;
  int get totalTracesSent => _totalTracesSent;
  String? get lastError => _lastError;
  List<LocationTraceItem> get traceLogs => List.unmodifiable(_traceLogs);

  static const Duration traceInterval = Duration(minutes: 30);

  /// Load cached trace logs from local persistent storage on launch
  Future<void> _loadPersistedTraceLogs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final logsJson = prefs.getString(AppConstants.keyLocationTraceLogs);
      if (logsJson != null && logsJson.isNotEmpty) {
        final decoded = jsonDecode(logsJson);
        if (decoded is List) {
          _traceLogs.clear();
          for (final item in decoded) {
            if (item is Map<String, dynamic>) {
              _traceLogs.add(LocationTraceItem.fromJson(item));
            } else if (item is Map) {
              _traceLogs.add(LocationTraceItem.fromJson(Map<String, dynamic>.from(item)));
            }
          }
        }
      }

      final lastTimeStr = prefs.getString(AppConstants.keyLastLocationTraceTime);
      if (lastTimeStr != null) {
        _lastTraceTime = DateTime.tryParse(lastTimeStr);
      }
      notifyListeners();
    } catch (e) {
      logDebug('[LocationTraceService] Error loading persisted trace logs: $e');
    }
  }

  /// Start 30-minute location tracking for an authenticated user session.
  /// [token] is accepted for API compatibility; requests always use the live
  /// [ApiClient.currentToken], so a refreshed token is picked up automatically.
  Future<void> startTracking({
    required UserModel user,
    String? token,
    String? deviceId,
  }) async {
    _currentUser = user;
    _deviceId = deviceId ?? 'mob_dev_${user.id}';
    _isTracking = true;

    // Flush any pending offline traces first
    _flushOfflineTraces();

    // Trigger initial immediate trace ping upon session start
    await _executeTracePing(isInitial: true);

    // Schedule periodic 30-minute timer
    _periodicTimer?.cancel();
    _nextScheduledTraceTime = DateTime.now().add(traceInterval);
    _periodicTimer = Timer.periodic(traceInterval, (_) async {
      await _executeTracePing();
      _nextScheduledTraceTime = DateTime.now().add(traceInterval);
      notifyListeners();
    });

    notifyListeners();
  }

  /// Update current user or session info if refreshed
  void updateUser(UserModel user, {String? token}) {
    _currentUser = user;
    notifyListeners();
  }

  /// Stop location tracking on logout
  void stopTracking() {
    _periodicTimer?.cancel();
    _periodicTimer = null;
    _isTracking = false;
    _status = LocationTraceStatus.idle;
    _nextScheduledTraceTime = null;
    _currentUser = null;
    notifyListeners();
  }

  /// Manually force an immediate location trace sync
  Future<bool> forceSyncLocation() async {
    if (_currentUser == null) return false;
    return await _executeTracePing(isManual: true);
  }

  /// Core location acquisition and telemetry dispatch logic
  Future<bool> _executeTracePing({bool isInitial = false, bool isManual = false}) async {
    if (_currentUser == null) return false;

    _status = LocationTraceStatus.syncing;
    _lastError = null;
    notifyListeners();

    try {
      // 1. Acquire fresh hardware GPS coordinates with fallback
      final locationData = await DeviceFingerprintService.acquireDeviceLocation(forceFresh: true);
      _lastLocation = locationData;

      final now = DateTime.now();
      final traceId = 'trace_${now.millisecondsSinceEpoch}';
      final lat = (locationData['latitude'] as num?)?.toDouble() ?? 0.0;
      final lng = (locationData['longitude'] as num?)?.toDouble() ?? 0.0;
      final accuracy = (locationData['accuracy'] as num?)?.toDouble() ?? 0.0;
      final source = locationData['source']?.toString() ?? 'GPS_ACQUIRED';

      // 2. Location breadcrumb via the session heartbeat — the server's only
      // location ingestion path (it pushes a trace point per heartbeat).
      final tracePayload = _heartbeatPayload(
        location: {
          'latitude': lat,
          'longitude': lng,
          'accuracy': accuracy,
          'altitude': locationData['altitude'],
          'heading': locationData['heading'],
          'speed': locationData['speed'],
          'source': source,
          'timestamp': now.toUtc().toIso8601String(),
        },
        triggerType: isInitial ? 'SESSION_INITIAL' : (isManual ? 'MANUAL_FORCE_SYNC' : 'PERIODIC_30MIN_TRACE'),
        clientTimestamp: now,
      );

      // 3. Dispatch
      bool networkSuccess = false;
      try {
        await _apiClient.post(AppConfig.authHeartbeatEndpoint, data: tracePayload);
        networkSuccess = true;
      } catch (hbErr) {
        logDebug('[LocationTraceService] heartbeat trace dispatch failed: $hbErr');
      }

      final traceItem = LocationTraceItem(
        id: traceId,
        timestamp: now,
        latitude: lat,
        longitude: lng,
        accuracy: accuracy,
        source: source,
        status: networkSuccess ? 'SYNCED' : 'QUEUED_OFFLINE',
        address: _formatApproxLocation(lat, lng),
      );

      // Add to in-memory log list (keep last 50)
      _traceLogs.insert(0, traceItem);
      if (_traceLogs.length > 50) {
        _traceLogs.removeLast();
      }

      _lastTraceTime = now;
      if (networkSuccess) {
        _totalTracesSent++;
        _status = LocationTraceStatus.synced;
        _saveTraceLogsToStorage();
        _flushOfflineTraces();
      } else {
        _status = LocationTraceStatus.queuedOffline;
        _queueOfflineTrace(tracePayload);
        _saveTraceLogsToStorage();
      }

      notifyListeners();
      return networkSuccess;
    } catch (e) {
      logDebug('[LocationTraceService] Trace execution exception: $e');
      _lastError = e.toString();
      _status = LocationTraceStatus.error;
      notifyListeners();
      return false;
    }
  }

  Map<String, dynamic> _heartbeatPayload({
    required Map<String, dynamic> location,
    required String triggerType,
    required DateTime clientTimestamp,
  }) {
    return {
      'companyId': _currentUser?.companyId,
      'userId': _currentUser?.id,
      'activePage': '/mobile/location-trace',
      'activeAppId': 'location_tracker_30m',
      'activeAppName': 'Enterprise Mobile App Hub',
      'activeScreenName': 'Location Trace',
      'deviceType': ClientPlatform.deviceTypeLabel,
      'deviceId': _deviceId,
      'os': ClientPlatform.osName,
      'browser': 'Flutter Native App',
      'screenResolution': ClientPlatform.screenResolution,
      'viewportSize': ClientPlatform.viewportSize,
      // Not page-open time; keep the presence counter from inflating.
      'sessionDurationSeconds': 1,
      'location': location,
      'triggerType': triggerType,
      'clientTimestamp': clientTimestamp.toUtc().toIso8601String(),
    };
  }

  /// Format approximate location coordinates
  String _formatApproxLocation(double lat, double lng) {
    if (lat == 0.0 && lng == 0.0) return 'Location pending';
    return '${lat.toStringAsFixed(4)}° N, ${lng.toStringAsFixed(4)}° E';
  }

  /// Save recent trace logs to SharedPreferences
  Future<void> _saveTraceLogsToStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final logsJson = jsonEncode(_traceLogs.map((e) => e.toJson()).toList());
      await prefs.setString(AppConstants.keyLocationTraceLogs, logsJson);
      if (_lastTraceTime != null) {
        await prefs.setString(AppConstants.keyLastLocationTraceTime, _lastTraceTime!.toIso8601String());
      }
    } catch (e) {
      logDebug('[LocationTraceService] Error saving trace logs: $e');
    }
  }

  /// Queue an offline trace packet to SharedPreferences
  Future<void> _queueOfflineTrace(Map<String, dynamic> tracePayload) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(AppConstants.keyPendingLocationTraces);
      List<dynamic> pending = [];
      if (raw != null && raw.isNotEmpty) {
        pending = jsonDecode(raw) as List;
      }
      pending.add(tracePayload);
      if (pending.length > maxPendingTraces) {
        pending.removeRange(0, pending.length - maxPendingTraces); // Cap queue
      }
      await prefs.setString(AppConstants.keyPendingLocationTraces, jsonEncode(pending));
    } catch (e) {
      logDebug('[LocationTraceService] Error queueing offline trace: $e');
    }
  }

  /// Flush any queued offline trace packets once connection returns
  Future<void> _flushOfflineTraces() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(AppConstants.keyPendingLocationTraces);
      if (raw == null || raw.isEmpty) return;

      final List<dynamic> pending = jsonDecode(raw);
      if (pending.isEmpty) return;

      final remaining = <dynamic>[];
      final cutoff = DateTime.now().toUtc().subtract(maxReplayAge);
      for (final item in pending) {
        // Drop stale fixes (see [maxReplayAge]) and payloads from older builds.
        final ts = item is Map ? DateTime.tryParse(item['clientTimestamp']?.toString() ?? '') : null;
        if (ts == null || ts.isBefore(cutoff) || item['userId'] == null) continue;
        if (_currentUser != null && item['userId'] != _currentUser!.id) continue;
        try {
          await _apiClient.post(AppConfig.authHeartbeatEndpoint, data: item);
        } catch (_) {
          remaining.add(item);
        }
      }

      if (remaining.isEmpty) {
        await prefs.remove(AppConstants.keyPendingLocationTraces);
      } else {
        await prefs.setString(AppConstants.keyPendingLocationTraces, jsonEncode(remaining));
      }
    } catch (e) {
      logDebug('[LocationTraceService] Error flushing offline traces: $e');
    }
  }
}

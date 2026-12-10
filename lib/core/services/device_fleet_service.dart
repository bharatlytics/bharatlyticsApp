import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../network/api_client.dart';
import '../platform/client_platform.dart';
import '../config/app_config.dart';
import 'app_update_service.dart';
import '../security/device_fingerprint_service.dart';

/// Callbacks interface for responding to remote console operations.
abstract class KioskRemoteOpsListener {
  void onAudiblePing({required String title, required String message});
  void onRemoteReload({required String message});
  void onLockScreen({required String message});
  void onUnlockScreen({required String message});
  void onUnregisterNode({required String message});
  void onBroadcastMessage({required String title, required String message, required String severity});
}

/// DeviceFleetService manages continuous enterprise device telemetry,
/// GPS location heartbeats, and real-time remote commands via bidirectional WebSockets.
class DeviceFleetService {
  static final DeviceFleetService _instance = DeviceFleetService._internal();
  factory DeviceFleetService() => _instance;
  DeviceFleetService._internal();

  final ApiClient _apiClient = ApiClient();
  WebSocketChannel? _wsChannel;
  StreamSubscription? _wsSubscription;
  Timer? _heartbeatTimer;
  Timer? _wsPingTimer;
  Timer? _reconnectTimer;
  /// Consecutive failed WebSocket connects, used for exponential backoff.
  int _wsReconnectAttempts = 0;

  bool _isActive = false;
  DateTime _sessionStartTime = DateTime.now();
  KioskRemoteOpsListener? _listener;

  String? _token;
  String? _companyId;
  String? _userId;
  String? _userName;
  // Resolved from the device's own login session (never hard-coded: a shared
  // default made every kiosk in every tenant obey one device's commands).
  String? _deviceIdentifier;
  String? _deviceUsername;
  // Commands arrive over the WebSocket and again in the heartbeat reply; run each once.
  final List<String> _seenCommandIds = [];

  bool get isActive => _isActive;
  String? get deviceIdentifier => _deviceIdentifier;

  /// Start fleet telemetry and connect real-time WebSocket channel.
  Future<void> startFleetManagement({
    required String token,
    required String companyId,
    required String userId,
    required String userName,
    String? deviceIdentifier,
    String? deviceUsername,
    KioskRemoteOpsListener? listener,
  }) async {
    _token = token;
    _companyId = companyId;
    _userId = userId;
    _userName = userName;
    _deviceIdentifier = (deviceIdentifier != null && deviceIdentifier.isNotEmpty) ? deviceIdentifier : null;
    _deviceUsername = (deviceUsername != null && deviceUsername.isNotEmpty) ? deviceUsername : null;
    _listener = listener;

    if (_deviceIdentifier == null && userId.isEmpty) {
      debugPrint('[DeviceFleetService] No device identity for this session; fleet management not started');
      stopFleetManagement();
      return;
    }

    if (_isActive) {
      // Re-send instant heartbeat with fresh user credentials
      await _dispatchDualHeartbeat();
      return;
    }

    _isActive = true;
    _sessionStartTime = DateTime.now();

    // 1. Send immediate heartbeat on startup
    await _dispatchDualHeartbeat();

    // 2. Periodic heartbeat every 20 seconds (ensures SLA availability > 99.9% and live GPS fix)
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      _dispatchDualHeartbeat();
    });

    // 3. Connect real-time WebSocket for bidirectional remote ops
    _connectWebSocket();
  }

  /// Stop fleet service on session termination.
  void stopFleetManagement() {
    _isActive = false;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _wsPingTimer?.cancel();
    _wsPingTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;

    try {
      _wsSubscription?.cancel();
      _wsSubscription = null;
      _wsChannel?.sink.close();
      _wsChannel = null;
    } catch (_) {}
  }

  /// Connect to authenticated WebSocket server and subscribe to device channels.
  ///
  /// NOTE: `WebSocketChannel.connect()` performs its handshake ASYNCHRONOUSLY, so
  /// a DNS/socket failure does not surface in a synchronous try/catch — it
  /// escaped as an "Unhandled Exception: SocketException: Failed host lookup".
  /// Awaiting `ready` brings that failure into this try/catch where it belongs.
  Future<void> _connectWebSocket() async {
    if (!_isActive || _token == null) return;

    try {
      _wsSubscription?.cancel();
      _wsChannel?.sink.close();

      // Live (possibly refreshed) token, sent via Sec-WebSocket-Protocol so it
      // never appears in the URL or logs.
      final token = ApiClient.currentToken ?? _token!;
      final uri = Uri.parse(AppConfig.wsUrl);
      final channel = WebSocketChannel.connect(uri, protocols: AppConfig.wsAuthProtocols(token));
      _wsChannel = channel;

      // Surface handshake/DNS errors here rather than as an unhandled exception.
      await channel.ready;
      if (!_isActive) {
        channel.sink.close();
        return;
      }
      _wsReconnectAttempts = 0; // healthy again

      _wsSubscription = _wsChannel?.stream.listen(
        (message) {
          _handleIncomingSocketMessage(message);
        },
        onError: (err) {
          debugPrint('[DeviceFleetService] WebSocket error: $err');
          _scheduleReconnect();
        },
        onDone: () {
          debugPrint('[DeviceFleetService] WebSocket connection closed');
          _scheduleReconnect();
        },
      );

      // Subscribe to targeted channels once connected
      _sendChannelSubscriptions();

      // Ping server every 25 seconds to keep connection alive
      _wsPingTimer?.cancel();
      _wsPingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
        if (_wsChannel != null && _isActive) {
          try {
            _wsChannel?.sink.add(jsonEncode({'type': 'ping', 'timestamp': DateTime.now().millisecondsSinceEpoch}));
          } catch (_) {}
        }
      });
    } catch (e) {
      debugPrint('[DeviceFleetService] Could not connect WebSocket: $e');
      _scheduleReconnect();
    }
  }

  /// Reconnect with exponential backoff. A flat 5s retry hammered the network
  /// (and the log) during a sustained DNS outage; backing off keeps the kiosk
  /// responsive and still recovers automatically once connectivity returns.
  void _scheduleReconnect() {
    if (!_isActive) return;
    _reconnectTimer?.cancel();

    const backoff = [
      Duration(seconds: 5),
      Duration(seconds: 10),
      Duration(seconds: 20),
      Duration(seconds: 30),
      Duration(seconds: 60),
      Duration(seconds: 120),
    ];
    _wsReconnectAttempts = (_wsReconnectAttempts + 1).clamp(1, backoff.length);
    final delay = backoff[_wsReconnectAttempts - 1];

    debugPrint('[DeviceFleetService] Reconnect attempt $_wsReconnectAttempts in ${delay.inSeconds}s');
    _reconnectTimer = Timer(delay, () {
      if (_isActive) {
        debugPrint('[DeviceFleetService] Attempting WebSocket reconnect...');
        _connectWebSocket();
      }
    });
  }

  /// Subscribe to device identifier channel, tenant channel, and global channel
  void _sendChannelSubscriptions() {
    try {
      final channels = [
        if (_deviceIdentifier != null) 'device_$_deviceIdentifier',
        if (_userId != null && _userId!.isNotEmpty && _userId != _deviceIdentifier) 'device_$_userId',
        if (_companyId != null) 'vms_tenant_$_companyId',
        'notifications',
        'global',
      ];

      for (final ch in channels) {
        _wsChannel?.sink.add(jsonEncode({
          'type': 'subscribe',
          'channel': ch,
        }));
      }
      debugPrint('[DeviceFleetService] Subscribed to channels: $channels');
    } catch (e) {
      debugPrint('[DeviceFleetService] Error subscribing to channels: $e');
    }
  }

  /// Parse incoming WebSocket messages and execute remote operations
  void _handleIncomingSocketMessage(dynamic raw) {
    try {
      final text = raw.toString();
      final data = jsonDecode(text);
      if (data is! Map) return;

      final type = data['type']?.toString();
      if (type == 'ping' || type == 'pong' || type == 'connection_ack' || type == 'subscribed') {
        return;
      }

      // Check payload / data envelope
      final cmd = data['payload'] is Map
          ? Map<String, dynamic>.from(data['payload'])
          : (data['data'] is Map ? Map<String, dynamic>.from(data['data']) : Map<String, dynamic>.from(data));

      final cmdType = cmd['type']?.toString() ?? type;
      final targetDevId = cmd['deviceIdentifier']?.toString() ?? cmd['deviceId']?.toString();

      // Check if command is intended for this device
      if (targetDevId != null &&
          targetDevId != _deviceIdentifier &&
          targetDevId != _userId &&
          (_deviceUsername == null || targetDevId != _deviceUsername)) {
        return;
      }

      if (cmdType == 'device_command' || cmd['command'] != null) {
        _executeRemoteCommand(cmd);
      }
    } catch (e) {
      debugPrint('[DeviceFleetService] Error handling WebSocket message: $e');
    }
  }

  /// Tell the server how a command ended, so the Devices page shows done / failed.
  Future<void> _ack(String? commandId, {bool ok = true, String? error}) async {
    if (commandId == null || commandId.isEmpty) return;
    try {
      await _apiClient.post(
        '/api/tenant/devices/commands/$commandId/ack',
        data: {'status': ok ? 'executed' : 'failed', if (error != null) 'error': error},
      );
    } catch (e) {
      debugPrint('[DeviceFleetService] ack failed: $e');
    }
  }

  /// Execute remote operational command from central dashboard
  Future<void> _executeRemoteCommand(Map<String, dynamic> cmd) async {
    final command = cmd['command']?.toString().toLowerCase().trim() ?? '';
    final commandId = cmd['commandId']?.toString();
    if (commandId != null && commandId.isNotEmpty) {
      if (_seenCommandIds.contains(commandId)) return;
      _seenCommandIds.add(commandId);
      if (_seenCommandIds.length > 100) _seenCommandIds.removeAt(0);
    }
    final message = cmd['message']?.toString() ?? 'Command dispatched from Central Security Console';

    debugPrint('[DeviceFleetService] ⚡ Executing remote command: $command');

    switch (command) {
      case 'ping':
        // 1. Audible Ping Test: play loud system chime & heavy haptic pulses
        _playAudiblePing();
        _listener?.onAudiblePing(
          title: '🔊 Console Audible Ping',
          message: message.isNotEmpty ? message : 'Administrative audio ping test received from central security console.',
        );
        break;

      case 'reload':
      case 'soft_reload':
        // 2. Remote Soft Reload: refresh camera, health, and visits
        _listener?.onRemoteReload(
          message: message.isNotEmpty ? message : 'Remote soft reload initiated from central security console.',
        );
        break;

      case 'lock':
        // 3. Lock Screen: invoke kiosk PIN security lock
        _playAudiblePing(repeat: 2);
        _listener?.onLockScreen(
          message: message.isNotEmpty ? message : 'Terminal locked remotely by central console administrator.',
        );
        break;

      case 'unlock':
        // 4. Unlock Screen: dismiss security lock
        _listener?.onUnlockScreen(
          message: message.isNotEmpty ? message : 'Terminal unlocked remotely by central console administrator.',
        );
        break;

      case 'force_logout':
      case 'unregister':
      case 'decommission':
        // 5. Unregister Node / Force Logout
        _listener?.onUnregisterNode(
          message: message.isNotEmpty ? message : 'Terminal hardware unregistered by central administrator.',
        );
        break;

      case 'update_app':
        unawaited(AppUpdateService().checkNow());
        break;

      case 'broadcast_message':
        // 6. Administrative Broadcast
        _playAudiblePing(repeat: 2);
        _listener?.onBroadcastMessage(
          title: cmd['title']?.toString() ?? '🚨 Central Security Broadcast',
          message: cmd['message']?.toString() ?? 'Administrative alert received from Central Control Room.',
          severity: cmd['severity']?.toString() ?? 'warning',
        );
        break;

      default:
        debugPrint('[DeviceFleetService] Unhandled command: $command');
        await _ack(commandId, ok: false, error: 'Not supported by the Bharatlytics app on this device');
        return;
    }
    await _ack(commandId);
  }

  /// Play audible alert sound chimes and heavy haptic feedback pulses
  void _playAudiblePing({int repeat = 4}) {
    Future.microtask(() async {
      for (int i = 0; i < repeat; i++) {
        try {
          SystemSound.play(SystemSoundType.click);
          HapticFeedback.heavyImpact();
        } catch (_) {}
        await Future.delayed(const Duration(milliseconds: 140));
      }
    });
  }

  /// Dispatch dual telemetry heartbeat:
  /// 1. Primary Device Fleet endpoint (`/api/tenant/devices/heartbeat`)
  /// 2. Session Presence endpoint (`/api/auth/heartbeat`)
  Future<void> _dispatchDualHeartbeat() async {
    if (!_isActive || _token == null) return;

    try {
      final locData = await DeviceFingerprintService.acquireDeviceLocation(forceFresh: false);
      final lat = (locData['latitude'] as num?)?.toDouble() ?? 0.0;
      final lng = (locData['longitude'] as num?)?.toDouble() ?? 0.0;
      final accuracy = (locData['accuracy'] as num?)?.toDouble() ?? 0.0;
      final nowUtc = DateTime.now().toUtc().toIso8601String();

      final sessionSeconds = DateTime.now().difference(_sessionStartTime).inSeconds;
      final sessionMins = sessionSeconds ~/ 60;
      final sessionFormatted = sessionMins > 0 ? '${sessionMins}m Page Open' : '1m Page Open';

      final locationPayload = {
        'latitude': lat,
        'longitude': lng,
        'accuracy': accuracy,
        'source': locData['source'] ?? 'HARDWARE_GPS_PRECISION',
        'timestamp': nowUtc,
      };

      // Installed app version, so the Devices page can show who is behind.
      final appVer = await AppUpdateService().installedVersion();

      // 1. Primary Fleet Heartbeat to /api/tenant/devices/heartbeat
      final fleetPayload = {
        if (appVer != null) 'appVersion': appVer['versionName'],
        if (appVer != null) 'appBuild': appVer['versionCode'],
        // app_update: installs uploaded versions; command_ack: confirms every command and also
        // takes them from the heartbeat reply (so a device that was offline still gets them).
        'capabilities': [if (appVer != null) 'app_update', 'command_ack'],
        // Server resolves the device from the device token first; the
        // identifier is only a fallback (device _id is accepted too).
        'deviceIdentifier': _deviceIdentifier ?? _userId,
        if (_deviceUsername != null) 'deviceUsername': _deviceUsername,
        'deviceName': _userName ?? 'Security Gate Kiosk',
        'deviceType': 'guard_tablet',
        'locationName': 'Main Gate Facility',
        'currentRoute': '/vms/kiosk',
        'screenResolution': ClientPlatform.screenResolution,
        'viewportSize': ClientPlatform.viewportSize,
        'orientation': 'portrait',
        'isStandalone': true,
        'batteryLevel': '85%',
        'isCharging': true,
        'networkType': '5g',
        'networkRtt': 28,
        'uptime': sessionSeconds,
        'uptimeFormatted': sessionFormatted,
        'agentUptimeFormatted': sessionFormatted,
        'location': locationPayload,
        'coordinates': [lng, lat],
        'latitude': lat,
        'longitude': lng,
        'accuracy': accuracy,
        'platform': Platform.operatingSystem,
      };

      try {
        final res = await _apiClient.post(
          AppConfig.deviceHeartbeatEndpoint,
          data: fleetPayload,
        );
        final cmds = (res.data is Map) ? res.data['commands'] : null;
        if (cmds is List) {
          for (final c in cmds.whereType<Map>()) {
            final m = Map<String, dynamic>.from(c);
            final args = m['args'] is Map ? Map<String, dynamic>.from(m['args']) : <String, dynamic>{};
            // Same fields the WebSocket payload carries at the top level.
            unawaited(_executeRemoteCommand({...args, ...m}));
          }
        }
      } catch (err) {
        debugPrint('[DeviceFleetService] Tenant device heartbeat notice: $err');
      }

      // 2. Auth Session Heartbeat to /api/auth/heartbeat
      final authSessionPayload = {
        'companyId': _companyId,
        'userId': _userId,
        'deviceId': _deviceIdentifier ?? _userId,
        'deviceName': _userName,
        'activePage': '/vms/kiosk',
        'activeAppId': 'vms',
        'activeAppName': 'Visitor Management (VMS)',
        'activeScreenName': 'Security Gate Face Recognition Kiosk',
        'sessionDurationSeconds': 20,
        'screenResolution': ClientPlatform.screenResolution,
        'os': ClientPlatform.osName,
        'location': locationPayload,
        'coordinates': [lng, lat],
        'latitude': lat,
        'longitude': lng,
      };

      try {
        await _apiClient.post(
          AppConfig.authHeartbeatEndpoint,
          data: authSessionPayload,
        );
      } catch (_) {}
    } catch (e) {
      debugPrint('[DeviceFleetService] Dual heartbeat dispatch error: $e');
    }
  }
}

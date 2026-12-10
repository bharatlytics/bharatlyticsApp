import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../config/app_config.dart';
import '../constants/app_constants.dart';
import '../network/api_client.dart';
import '../utils/log.dart';
import '../../models/user_model.dart';

class PushNotificationItem {
  final String id;
  final String title;
  final String body;
  final String type; // moduleId: 'vms', 'hrms', 'access-control', ...
  final String? moduleName;
  final String severity; // 'info' | 'success' | 'warning' | 'error'
  final DateTime timestamp;
  final bool isRead;
  final Map<String, dynamic> data;

  PushNotificationItem({
    required this.id,
    required this.title,
    required this.body,
    required this.type,
    this.moduleName,
    this.severity = 'info',
    required this.timestamp,
    this.isRead = false,
    this.data = const {},
  });

  /// Event kind for routing, e.g. 'approval_required', 'checked_in'.
  String? get kind => data['kind']?.toString();

  /// Target route from notification, e.g. '/vms/approvals'. The server sends
  /// `actionUrl`; `route` / `link` / `url` are accepted as aliases.
  String? get actionUrl => NotificationTap.routeFrom(data);

  /// Visit this notification is about (VMS), if any.
  String? get visitId {
    final v = data['visitId']?.toString();
    return (v == null || v.isEmpty) ? null : v;
  }

  bool get isVms => type.toLowerCase().contains('vms') || (moduleName ?? '').toLowerCase().contains('visitor');

  PushNotificationItem copyWith({bool? isRead}) => PushNotificationItem(
        id: id,
        title: title,
        body: body,
        type: type,
        moduleName: moduleName,
        severity: severity,
        timestamp: timestamp,
        isRead: isRead ?? this.isRead,
        data: data,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'body': body,
        'type': type,
        'moduleName': moduleName,
        'severity': severity,
        'timestamp': timestamp.toIso8601String(),
        'isRead': isRead,
        'data': data,
      };

  factory PushNotificationItem.fromJson(Map<String, dynamic> json) {
    final rawId = json['_id'] ?? json['id'] ?? 'notif_${DateTime.now().microsecondsSinceEpoch}';
    DateTime ts = DateTime.now();
    final rawDate = json['createdAt'] ?? json['timestamp'];
    if (rawDate != null) ts = DateTime.tryParse(rawDate.toString())?.toLocal() ?? DateTime.now();
    return PushNotificationItem(
      id: rawId.toString(),
      title: json['title']?.toString() ?? 'Notification',
      body: json['message']?.toString() ?? json['body']?.toString() ?? '',
      type: json['moduleId']?.toString() ?? json['type']?.toString() ?? 'system',
      moduleName: json['moduleName']?.toString(),
      severity: json['severity']?.toString() ?? 'info',
      timestamp: ts,
      isRead: json['read'] == true || json['isRead'] == true,
      data: {
        ...(json['metadata'] is Map
            ? Map<String, dynamic>.from(json['metadata'])
            : (json['data'] is Map ? Map<String, dynamic>.from(json['data']) : const <String, dynamic>{})),
        // Top-level route fields (server: notification.actionUrl) must survive.
        for (final k in const ['actionUrl', 'route', 'link'])
          if (json[k] != null && json[k].toString().trim().isNotEmpty) k: json[k].toString(),
      },
    );
  }
}

/// What a notification tap should open.
class NotificationTap {
  final String moduleId;
  final String? kind;
  final String? visitId;
  final String? notificationId;
  final String? actionUrl;
  const NotificationTap({
    required this.moduleId,
    this.kind,
    this.visitId,
    this.notificationId,
    this.actionUrl,
  });

  factory NotificationTap.fromMap(Map<String, dynamic> m) => NotificationTap(
        moduleId: (m['moduleId'] ?? m['type'] ?? '').toString(),
        kind: m['kind']?.toString(),
        visitId: (m['visitId']?.toString().isEmpty ?? true) ? null : m['visitId'].toString(),
        notificationId: (m['notificationId'] ?? m['id'])?.toString(),
        actionUrl: routeFrom(m),
      );

  /// First non-empty navigation target among the server's route fields.
  static String? routeFrom(Map<String, dynamic> m) {
    for (final k in const ['route', 'actionUrl', 'link', 'url']) {
      final v = m[k]?.toString().trim();
      if (v != null && v.isNotEmpty && v != '/') return v;
    }
    return null;
  }

  Map<String, dynamic> toMap() => {
        'moduleId': moduleId,
        'kind': kind,
        'visitId': visitId,
        'notificationId': notificationId,
        'actionUrl': actionUrl,
      };
}

/// Personal notifications for the signed-in user.
///
/// Delivery paths, all de-duplicated by notification id:
///  1. Authenticated WebSocket (`notifications` channel, addressed to this user
///     only by the server) — real time while the app process is alive.
///  2. Firebase Cloud Messaging — when the app is backgrounded or killed. Active
///     only once the app is configured for Firebase (see [_initFirebase]).
///  3. REST `/api/notifications` — the history list and catch-up after reconnect.
/// While the app is open, a new notification is also shown as an OS banner.
class NotificationService extends ChangeNotifier {
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal() {
    _loadStoredNotifications();
  }

  final ApiClient _apiClient = ApiClient();
  final FlutterLocalNotificationsPlugin _local = FlutterLocalNotificationsPlugin();

  /// Taps on notifications (OS banners, FCM, in-app list) — the app navigates.
  static final StreamController<NotificationTap> _tapController = StreamController<NotificationTap>.broadcast();
  static Stream<NotificationTap> get taps => _tapController.stream;

  /// A tap that launched the app before any listener existed.
  NotificationTap? _pendingLaunchTap;
  NotificationTap? takePendingLaunchTap() {
    final t = _pendingLaunchTap;
    _pendingLaunchTap = null;
    return t;
  }

  /// Bumped whenever VMS data changed server-side (screens re-fetch on change).
  final ValueNotifier<int> vmsRevision = ValueNotifier(0);

  /// Bumped when a visitor profile was created, edited, deleted or re-enrolled
  /// anywhere (web, another phone, kiosk). The visitor directory re-fetches.
  final ValueNotifier<int> visitorRevision = ValueNotifier(0);

  WebSocketChannel? _wsChannel;
  StreamSubscription? _wsSubscription;
  Timer? _pingTimer;
  Timer? _reconnectTimer;
  int _reconnectAttempt = 0;
  bool _wsConnected = false;

  UserModel? _currentUser;
  String? _authToken;
  String? _pushToken;
  bool _isRegistered = false;
  bool _isLoading = false;
  bool _localReady = false;
  bool _firebaseReady = false;
  final List<PushNotificationItem> _notifications = [];
  final Set<String> _seenIds = {};
  StreamSubscription? _fcmMessageSub, _fcmOpenSub, _fcmTokenSub;

  // ── Getters ────────────────────────────────────────────────────────────────
  String? get pushToken => _pushToken;
  bool get isRegistered => _isRegistered;
  bool get isLoading => _isLoading;
  bool get isRealtimeConnected => _wsConnected;
  bool get isPushEnabled => _firebaseReady && _pushToken != null;
  List<PushNotificationItem> get notifications => List.unmodifiable(_notifications);
  int get unreadCount => _notifications.where((n) => !n.isRead).length;

  int getUnreadCountForApp(String appId) {
    final clean = appId.toLowerCase();
    return _notifications.where((n) {
      if (n.isRead) return false;
      final type = n.type.toLowerCase();
      final mod = (n.moduleName ?? '').toLowerCase();
      if (clean.contains('vms')) return n.isVms;
      if (clean.contains('hrms') || clean.contains('employee')) {
        return type.contains('hrms') || mod.contains('hrms') || type.contains('attendance') || type.contains('employee');
      }
      if (clean.contains('device') || clean.contains('edge')) {
        return type.contains('device') || mod.contains('device') || type.contains('iot') || type.contains('edge');
      }
      return type == clean || mod == clean;
    }).length;
  }

  static const String _keyNotifications = 'bharatlytics_notifications_history';

  Future<void> _loadStoredNotifications() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _pushToken = prefs.getString(AppConstants.keyPushDeviceToken);
      // Legacy builds stored a FAKE token ('fcm_tok_...'); never register that.
      if (_pushToken != null && _pushToken!.startsWith('fcm_tok_')) {
        _pushToken = null;
        await prefs.remove(AppConstants.keyPushDeviceToken);
      }
      final raw = prefs.getString(_keyNotifications);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _notifications
            ..clear()
            ..addAll(decoded.whereType<Map>().map((m) => PushNotificationItem.fromJson(Map<String, dynamic>.from(m))));
          _seenIds.addAll(_notifications.map((n) => n.id));
        }
      }
      notifyListeners();
    } catch (e) {
      logDebug('[NotificationService] load stored: $e');
    }
  }

  // ── Lifecycle ──────────────────────────────────────────────────────────────

  /// [token] is the login-time token; reconnects always prefer the live
  /// [ApiClient.currentToken] so a refreshed token is used.
  Future<void> initializeForUser({required UserModel user, required String token, String? deviceId}) async {
    // Device/terminal sessions do not receive personal notifications.
    if (user.isDevice) return;
    final switched = _currentUser != null && _currentUser!.id != user.id;
    _currentUser = user;
    _authToken = token;
    if (switched) await _clearLocalHistory();

    await _initLocalNotifications();
    await _initFirebase();
    await _registerDeviceTokenWithServer(deviceId: deviceId);
    await fetchNotifications(isSilent: true);
    _connectRealtimeWebSocket();
    notifyListeners();
  }

  /// Unregisters this phone's FCM token from the server. Must run while the
  /// session token is still valid — call BEFORE clearing tokens on logout.
  Future<void> unregisterPushToken() async {
    final token = _pushToken;
    if (_currentUser == null || token == null || !_isRegistered) return;
    try {
      await _apiClient
          .post('/api/notifications/unregister-device-token', data: {'fcmToken': token})
          .timeout(const Duration(seconds: 6));
    } catch (e) {
      logDebug('[NotificationService] unregister failed (ignored): $e');
    }
    _isRegistered = false;
  }

  /// Called on sign-out: stop push to this phone and forget this user's data.
  void disposeService() {
    final token = _pushToken;
    if (_currentUser != null && token != null && _isRegistered) {
      // Fallback path (session ended server-side); best effort.
      unawaited(_apiClient
          .post('/api/notifications/unregister-device-token', data: {'fcmToken': token})
          .then((_) {}, onError: (_) {}));
    }
    _teardownSocket();
    _currentUser = null;
    _authToken = null;
    _isRegistered = false;
    unawaited(_clearLocalHistory());
    unawaited(_local.cancelAll().catchError((_) {}));
  }

  Future<void> _clearLocalHistory() async {
    _notifications.clear();
    _seenIds.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyNotifications);
    notifyListeners();
  }

  // ── OS notifications ───────────────────────────────────────────────────────

  static final AndroidNotificationChannel _vmsChannel = AndroidNotificationChannel(
    'vms_alerts',
    'Visitor alerts',
    description: 'Visitors waiting for your approval and visit updates',
    importance: Importance.max,
    enableVibration: true,
    vibrationPattern: Int64List.fromList([0, 250, 150, 250]),
    ledColor: const Color(0xFF4338CA),
    enableLights: true,
    showBadge: true,
  );
  static const AndroidNotificationChannel _generalChannel = AndroidNotificationChannel(
    'general',
    'General',
    description: 'Platform notifications',
    importance: Importance.high,
    enableVibration: true,
    ledColor: Color(0xFF4338CA),
    enableLights: true,
    showBadge: true,
  );

  Future<void> _initLocalNotifications() async {
    if (_localReady || kIsWeb) return;
    try {
      await _local.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: DarwinInitializationSettings(),
        ),
        onDidReceiveNotificationResponse: (resp) => _emitTapFromPayload(resp.payload),
      );
      final android = _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await android?.createNotificationChannel(_vmsChannel);
      await android?.createNotificationChannel(_generalChannel);
      await android?.requestNotificationsPermission(); // Android 13+
      final launch = await _local.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true) {
        _pendingLaunchTap = _tapFromPayload(launch!.notificationResponse?.payload);
      }
      _localReady = true;
    } catch (e) {
      logDebug('[NotificationService] local notifications unavailable: $e');
    }
  }

  NotificationTap? _tapFromPayload(String? payload) {
    if (payload == null || payload.isEmpty) return null;
    try {
      return NotificationTap.fromMap(Map<String, dynamic>.from(jsonDecode(payload) as Map));
    } catch (_) {
      return null;
    }
  }

  void _emitTapFromPayload(String? payload) {
    final t = _tapFromPayload(payload);
    if (t != null) _tapController.add(t);
  }

  /// Tap from the in-app notification list.
  void openNotification(PushNotificationItem n) {
    unawaited(markAsRead(n.id));
    _tapController.add(NotificationTap(
      moduleId: n.type,
      kind: n.kind,
      visitId: n.visitId,
      notificationId: n.id,
      actionUrl: n.actionUrl,
    ));
  }

  Future<void> _showOsBanner(PushNotificationItem n) async {
    if (!_localReady) return;
    try {
      final isVms = n.isVms;
      final urgent = n.severity == 'warning' || n.severity == 'error' || n.kind == 'approval_required';
      final channel = isVms ? _vmsChannel : _generalChannel;
      final summaryText = isVms ? 'Gate Notice' : 'Bharatlytics Platform';
      final subText = isVms ? 'Visitor Management' : 'Platform Alert';

      await _local.show(
        id: _bannerId(n.visitId ?? n.id),
        title: n.title,
        body: n.body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            channel.id,
            channel.name,
            channelDescription: channel.description,
            importance: urgent ? Importance.max : Importance.high,
            priority: urgent ? Priority.max : Priority.high,
            category: isVms ? AndroidNotificationCategory.event : AndroidNotificationCategory.status,
            color: const Color(0xFF4338CA),
            subText: subText,
            ticker: n.title,
            styleInformation: BigTextStyleInformation(
              n.body,
              contentTitle: n.title,
              summaryText: summaryText,
            ),
            // One banner per visit: a later update replaces the earlier one.
            tag: n.visitId,
          ),
          iOS: const DarwinNotificationDetails(presentAlert: true, presentSound: true, badgeNumber: 1),
        ),
        payload: jsonEncode(NotificationTap(
          moduleId: n.type,
          kind: n.kind,
          visitId: n.visitId,
          notificationId: n.id,
          actionUrl: n.actionUrl,
        ).toMap()),
      );
    } catch (e) {
      logDebug('[NotificationService] banner failed: $e');
    }
  }

  // ── Firebase Cloud Messaging ───────────────────────────────────────────────

  /// FCM is enabled when the build is configured for Firebase, either:
  ///  • android/app/google-services.json + the com.google.gms.google-services
  ///    Gradle plugin, or
  ///  • --dart-define FIREBASE_API_KEY / FIREBASE_APP_ID / FIREBASE_SENDER_ID /
  ///    FIREBASE_PROJECT_ID.
  /// Without either, the app runs on WebSocket delivery alone.
  Future<void> _initFirebase() async {
    if (_firebaseReady || kIsWeb) return;
    try {
      if (Firebase.apps.isEmpty) {
        const apiKey = String.fromEnvironment('FIREBASE_API_KEY');
        const appId = String.fromEnvironment('FIREBASE_APP_ID');
        const senderId = String.fromEnvironment('FIREBASE_SENDER_ID');
        const projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
        if (apiKey.isNotEmpty && appId.isNotEmpty && senderId.isNotEmpty && projectId.isNotEmpty) {
          await Firebase.initializeApp(
            options: const FirebaseOptions(apiKey: apiKey, appId: appId, messagingSenderId: senderId, projectId: projectId),
          );
        } else {
          await Firebase.initializeApp(); // google-services.json path
        }
      }
      final fm = FirebaseMessaging.instance;
      await fm.requestPermission(alert: true, badge: true, sound: true);
      final token = await fm.getToken();
      if (token == null || token.isEmpty) throw StateError('no FCM token');
      await _storeToken(token);

      _fcmTokenSub?.cancel();
      _fcmTokenSub = fm.onTokenRefresh.listen((t) async {
        await _storeToken(t);
        await _registerDeviceTokenWithServer();
      });
      // Foreground: show it unless the WebSocket already delivered the same id.
      _fcmMessageSub?.cancel();
      _fcmMessageSub = FirebaseMessaging.onMessage.listen((m) {
        final id = m.data['notificationId']?.toString();
        if (id != null && id.isNotEmpty && _seenIds.contains(id)) return;
        _ingest(PushNotificationItem(
          id: id?.isNotEmpty == true ? id! : 'fcm_${m.messageId ?? DateTime.now().microsecondsSinceEpoch}',
          title: m.notification?.title ?? 'Bharatlytics',
          body: m.notification?.body ?? '',
          type: m.data['moduleId']?.toString() ?? 'system',
          severity: m.data['severity']?.toString() ?? 'info',
          timestamp: DateTime.now(),
          data: Map<String, dynamic>.from(m.data),
        ));
      });
      // Background → user tapped the system notification.
      _fcmOpenSub?.cancel();
      _fcmOpenSub = FirebaseMessaging.onMessageOpenedApp.listen((m) {
        _tapController.add(NotificationTap.fromMap(Map<String, dynamic>.from(m.data)));
      });
      final initial = await fm.getInitialMessage();
      if (initial != null) _pendingLaunchTap = NotificationTap.fromMap(Map<String, dynamic>.from(initial.data));
      _firebaseReady = true;
    } catch (e) {
      logDebug('[NotificationService] FCM not configured ($e) — using real-time WebSocket delivery.');
    }
  }

  Future<void> _storeToken(String token) async {
    _pushToken = token;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppConstants.keyPushDeviceToken, token);
  }

  Future<void> _registerDeviceTokenWithServer({String? deviceId}) async {
    if (_currentUser == null || _pushToken == null) return;
    try {
      await _apiClient.post(AppConfig.registerPushTokenEndpoint, data: {
        'fcmToken': _pushToken,
        'platform': defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android',
        'deviceId': deviceId,
        'appVersion': AppConfig.appVersion,
      });
      _isRegistered = true;
    } catch (e) {
      logDebug('[NotificationService] token registration failed: $e');
    }
  }

  // ── REST history ───────────────────────────────────────────────────────────

  Future<void> fetchNotifications({bool isSilent = false}) async {
    if (_currentUser == null) return;
    try {
      if (!isSilent) {
        _isLoading = true;
        notifyListeners();
      }
      final res = await _apiClient.get(AppConfig.userNotificationsEndpoint, queryParameters: {'limit': 50});
      if (res.statusCode == 200 && res.data is Map && res.data['notifications'] is List) {
        final list = (res.data['notifications'] as List).whereType<Map>()
            .map((m) => PushNotificationItem.fromJson(Map<String, dynamic>.from(m)))
            .toList();
        _notifications
          ..clear()
          ..addAll(list);
        _seenIds.addAll(list.map((n) => n.id));
        await _saveNotificationsToStorage();
      }
    } catch (e) {
      logDebug('[NotificationService] fetch: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // ── Real-time WebSocket ────────────────────────────────────────────────────

  void _connectRealtimeWebSocket() {
    // Live token (refreshed by ApiClient), not the login-time copy.
    final token = ApiClient.currentToken ?? _authToken;
    if (token == null || _currentUser == null) return;
    _teardownSocket(keepUser: true);
    unawaited(() async {
      try {
        // Token in Sec-WebSocket-Protocol, never in the URL.
        final ch = WebSocketChannel.connect(
          Uri.parse(AppConfig.wsUrl),
          protocols: AppConfig.wsAuthProtocols(token),
        );
        _wsChannel = ch;
        await ch.ready;
        _wsConnected = true;
        _reconnectAttempt = 0;
        notifyListeners();
        for (final c in ['notifications', if ((_currentUser?.companyId ?? '').isNotEmpty) 'vms_tenant_${_currentUser!.companyId}']) {
          ch.sink.add(jsonEncode({'type': 'subscribe', 'channel': c}));
        }
        _pingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
          try {
            ch.sink.add(jsonEncode({'type': 'ping', 'timestamp': DateTime.now().millisecondsSinceEpoch}));
          } catch (_) {}
        });
        _wsSubscription = ch.stream.listen(
          _handleSocketMessage,
          onError: (_) => _scheduleReconnect(),
          onDone: _scheduleReconnect,
          cancelOnError: true,
        );
        // Catch up on anything missed while disconnected.
        unawaited(fetchNotifications(isSilent: true));
      } catch (e) {
        logDebug('[NotificationService] WebSocket connect failed: $e');
        _scheduleReconnect();
      }
    }());
  }

  void _scheduleReconnect() {
    _wsConnected = false;
    _pingTimer?.cancel();
    if (_currentUser == null || (ApiClient.currentToken ?? _authToken) == null) return;
    _reconnectTimer?.cancel();
    final secs = min(60, 2 * (1 << min(_reconnectAttempt, 5))) + Random().nextInt(3);
    _reconnectAttempt++;
    _reconnectTimer = Timer(Duration(seconds: secs), _connectRealtimeWebSocket);
    notifyListeners();
  }

  void _teardownSocket({bool keepUser = false}) {
    _pingTimer?.cancel();
    if (!keepUser) _reconnectTimer?.cancel();
    _wsSubscription?.cancel();
    _wsSubscription = null;
    try {
      _wsChannel?.sink.close();
    } catch (_) {}
    _wsChannel = null;
    _wsConnected = false;
  }

  void _handleSocketMessage(dynamic raw) {
    try {
      final msg = jsonDecode(raw.toString());
      if (msg is! Map) return;
      // Server frames: { channel, payload: { type, ... }, timestamp }.
      final payload = msg['payload'] is Map ? Map<String, dynamic>.from(msg['payload']) : Map<String, dynamic>.from(msg);
      final type = payload['type']?.toString();
      switch (type) {
        case 'notification_created':
          final n = payload['notification'];
          if (n is Map) {
            final item = PushNotificationItem.fromJson(Map<String, dynamic>.from(n));
            _ingest(item);
          }
          break;
        case 'visit_update':
          vmsRevision.value++;
          break;
        case 'visitor_update':
        case 'watchlist_updated':
          visitorRevision.value++;
          break;
        default:
          break; // acks, pongs, unrelated channels
      }
    } catch (e) {
      logDebug('[NotificationService] bad socket frame: $e');
    }
  }

  /// Single entry point for a NEW notification from any transport.
  void _ingest(PushNotificationItem item) {
    if (_seenIds.contains(item.id)) return;
    _seenIds.add(item.id);
    _notifications.insert(0, item);
    if (_notifications.length > 100) _notifications.removeLast();
    unawaited(_saveNotificationsToStorage());
    if (item.isVms) vmsRevision.value++;
    unawaited(_showOsBanner(item));
    notifyListeners();
  }

  /// Kept for existing callers.
  void addNotification(PushNotificationItem item) => _ingest(item);

  // ── Read state ─────────────────────────────────────────────────────────────

  Future<void> markAsRead(String id) async {
    final idx = _notifications.indexWhere((n) => n.id == id);
    if (idx == -1 || _notifications[idx].isRead) return;
    _notifications[idx] = _notifications[idx].copyWith(isRead: true);
    await _saveNotificationsToStorage();
    notifyListeners();
    try {
      await _apiClient.put('/api/notifications/$id/read');
    } catch (_) {}
  }

  /// Mark every notification about [visitId] as read (the visit was handled).
  Future<void> markVisitRead(String visitId) async {
    final ids = _notifications.where((n) => !n.isRead && n.visitId == visitId).map((n) => n.id).toList();
    for (final id in ids) {
      await markAsRead(id);
    }
    try {
      await _local.cancel(id: _bannerId(visitId), tag: visitId);
    } catch (_) {}
  }

  /// Stable OS-notification id: one banner per visit (later updates replace it).
  static int _bannerId(String key) => key.hashCode & 0x7fffffff;

  Future<void> markAllAsRead() async {
    for (var i = 0; i < _notifications.length; i++) {
      _notifications[i] = _notifications[i].copyWith(isRead: true);
    }
    await _saveNotificationsToStorage();
    notifyListeners();
    try {
      await _apiClient.put('/api/notifications/read-all');
    } catch (_) {}
  }

  Future<void> clearAll() async {
    _notifications.removeWhere((n) => n.isRead);
    await _saveNotificationsToStorage();
    notifyListeners();
    try {
      await _apiClient.delete('/api/notifications/clear-read');
    } catch (_) {}
  }

  Future<void> _saveNotificationsToStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyNotifications, jsonEncode(_notifications.map((n) => n.toJson()).toList()));
    } catch (_) {}
  }
}

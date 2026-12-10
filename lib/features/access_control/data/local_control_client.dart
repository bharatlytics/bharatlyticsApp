import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'access_terminal_api.dart';

/// Talks to a door controller directly over its offline hotspot
/// (firmware ac-edge-4.3.x, `http://192.168.4.1`):
///   POST /login {pin}            → Set-Cookie: bl_s=<session>
///   POST /act   {relay, action}  → {ok, relay, action}   (needs the cookie)
///
/// Firmware rules this client respects: one operator session at a time, the
/// session expires after 120s idle, and 5 wrong PINs lock the controller for 60s.
class LocalControlClient {
  LocalControlClient({required this.host});

  final String host;
  String? _sessionCookie;
  DateTime? _lastActivity;

  static const Duration _firmwareIdleTimeout = Duration(seconds: 120);

  late final Dio _dio = Dio(BaseOptions(
    baseUrl: 'http://$host',
    connectTimeout: const Duration(seconds: 5),
    receiveTimeout: const Duration(seconds: 6),
    sendTimeout: const Duration(seconds: 5),
    headers: {'Content-Type': 'application/json'},
    // We read error bodies ourselves.
    validateStatus: (_) => true,
  ));

  bool get isSignedIn =>
      _sessionCookie != null &&
      _lastActivity != null &&
      DateTime.now().difference(_lastActivity!) < _firmwareIdleTimeout;

  /// Quick reachability probe of the controller's local page.
  Future<bool> isReachable() async {
    try {
      final r = await _dio.get('/', options: Options(receiveTimeout: const Duration(seconds: 3), followRedirects: false));
      return (r.statusCode ?? 0) > 0 && (r.statusCode ?? 500) < 500;
    } catch (_) {
      return false;
    }
  }

  /// Returns null on success, otherwise a user-facing error.
  Future<String?> signIn(String pin) async {
    final clean = pin.trim().toUpperCase();
    if (clean.length != 8) return 'The control PIN has 8 characters.';
    try {
      final r = await _dio.post('/login', data: jsonEncode({'pin': clean}));
      if (r.statusCode == 200) {
        final cookie = _extractCookie(r.headers['set-cookie']);
        if (cookie == null) return 'The controller did not open a session. Try again.';
        _sessionCookie = cookie;
        _lastActivity = DateTime.now();
        return null;
      }
      if (r.statusCode == 429) return 'Too many wrong PINs. The controller is locked for 60 seconds.';
      if (r.statusCode == 401) return 'Incorrect PIN.';
      if (r.statusCode == 503) return 'This controller is not paired, so offline control is disabled.';
      return 'Controller refused sign-in (${r.statusCode}).';
    } on DioException catch (e) {
      return _transportError(e);
    }
  }

  /// Drives one relay. Returns null on success, otherwise a user-facing error.
  /// `needsSignIn` tells the UI to ask for the PIN again (session expired or
  /// taken over by another operator).
  Future<({String? error, bool needsSignIn})> act({required int relay, required String action}) async {
    if (_sessionCookie == null) return (error: 'Sign in with the control PIN first.', needsSignIn: true);
    try {
      final r = await _dio.post(
        '/act',
        data: jsonEncode({'relay': relay, 'action': action}),
        options: Options(headers: {'Cookie': 'bl_s=$_sessionCookie'}),
      );
      if (r.statusCode == 200) {
        _lastActivity = DateTime.now();
        return (error: null, needsSignIn: false);
      }
      if (r.statusCode == 401) {
        _sessionCookie = null;
        return (error: 'The local session ended (idle for 2 minutes or another operator signed in).', needsSignIn: true);
      }
      final body = r.data is Map ? r.data as Map : (r.data is String ? _tryJson(r.data as String) : null);
      return (error: (body?['error'] ?? 'Controller rejected the command (${r.statusCode}).').toString(), needsSignIn: false);
    } on DioException catch (e) {
      return (error: _transportError(e), needsSignIn: false);
    }
  }

  void signOut() {
    _sessionCookie = null;
    _lastActivity = null;
  }

  static String? _extractCookie(List<String>? setCookie) {
    for (final h in setCookie ?? const <String>[]) {
      final m = RegExp(r'bl_s=([A-Za-z0-9]+)').firstMatch(h);
      if (m != null) return m.group(1);
    }
    return null;
  }

  static Map? _tryJson(String s) {
    try {
      final v = jsonDecode(s);
      return v is Map ? v : null;
    } catch (_) {
      return null;
    }
  }

  static String _transportError(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.sendTimeout:
        return 'The controller did not respond. Stay close to the door and check you are on its Wi-Fi.';
      default:
        return 'Cannot reach the controller at 192.168.4.1. Join its Wi-Fi hotspot first.';
    }
  }
}

/// Persistent queue of actions taken offline, uploaded to the platform
/// (`/terminal-offline-events`) once the cloud is reachable again. Survives
/// app restarts; each event has a client id so retries never double-log.
class OfflineEventStore {
  OfflineEventStore._();
  static final OfflineEventStore instance = OfflineEventStore._();

  static const String _key = 'ac_terminal_offline_events';
  static const int _maxQueued = 500;

  Future<List<Map<String, dynamic>>> pending() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> record({required int relay, required String action, required bool ok, String? note}) async {
    final list = await pending();
    list.add({
      'clientEventId': '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${Random().nextInt(1 << 32).toRadixString(36)}',
      'relay': relay,
      'action': action,
      'at': DateTime.now().toUtc().toIso8601String(),
      'result': ok ? 'ok' : 'failed',
      if (note != null && note.trim().isNotEmpty) 'operatorNote': note.trim(),
    });
    final trimmed = list.length > _maxQueued ? list.sublist(list.length - _maxQueued) : list;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(trimmed));
  }

  /// Uploads in batches of 100. Returns how many are still waiting.
  Future<int> sync() async {
    var list = await pending();
    while (list.isNotEmpty) {
      final batch = list.take(100).toList();
      final ok = await AccessTerminalApi.instance.uploadOfflineEvents(batch);
      if (!ok) break;
      list = list.skip(batch.length).toList();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(list));
    }
    return list.length;
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}

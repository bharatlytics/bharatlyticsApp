import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/app_config.dart';
import '../../../core/network/api_client.dart';

/// One relay on the bound controller (display-only, no GPIO).
class AcRelay {
  final int index;
  final String label;
  final String actionVerb;
  final String purpose;
  final int defaultSeconds;

  const AcRelay({
    required this.index,
    required this.label,
    required this.actionVerb,
    required this.purpose,
    required this.defaultSeconds,
  });

  factory AcRelay.fromJson(Map<String, dynamic> j) => AcRelay(
        index: (j['index'] as num?)?.toInt() ?? 1,
        label: (j['label'] ?? 'Relay ${j['index'] ?? 1}').toString(),
        actionVerb: (j['actionVerb'] ?? 'Trigger').toString(),
        purpose: (j['purpose'] ?? '').toString(),
        defaultSeconds: (j['defaultSeconds'] as num?)?.toInt() ?? 5,
      );

  Map<String, dynamic> toJson() => {
        'index': index,
        'label': label,
        'actionVerb': actionVerb,
        'purpose': purpose,
        'defaultSeconds': defaultSeconds,
      };
}

/// The door controller this terminal session is bound to (`GET /kiosk-whoami`).
class AcController {
  final String deviceId;
  final String name;
  final String? location;
  final bool online;
  final int? offlineForSec;
  final String? actionSummary;
  final String actionVerb;
  final String? actionPurpose;
  final int actionSeconds;
  final int? primaryRelay;
  final List<AcRelay> relays;
  final bool offlineEnabled;
  final String ssid;
  final String localHost;
  final bool bluetoothSupported;
  final DateTime fetchedAt;

  const AcController({
    required this.deviceId,
    required this.name,
    required this.location,
    required this.online,
    required this.offlineForSec,
    required this.actionSummary,
    required this.actionVerb,
    required this.actionPurpose,
    required this.actionSeconds,
    required this.primaryRelay,
    required this.relays,
    required this.offlineEnabled,
    required this.ssid,
    required this.localHost,
    required this.bluetoothSupported,
    required this.fetchedAt,
  });

  factory AcController.fromJson(Map<String, dynamic> j, {DateTime? fetchedAt}) {
    final action = j['action'] is Map ? Map<String, dynamic>.from(j['action']) : const <String, dynamic>{};
    final offline = j['offlineAccess'] is Map ? Map<String, dynamic>.from(j['offlineAccess']) : const <String, dynamic>{};
    final deviceId = (j['deviceId'] ?? '').toString();
    return AcController(
      deviceId: deviceId,
      name: (j['name'] ?? 'Door controller').toString(),
      location: j['location']?.toString(),
      online: j['online'] == true,
      offlineForSec: (j['offlineForSec'] as num?)?.toInt(),
      actionSummary: j['actionSummary']?.toString(),
      actionVerb: (action['verb'] ?? 'Unlock').toString(),
      actionPurpose: action['purpose']?.toString(),
      actionSeconds: (action['seconds'] as num?)?.toInt() ?? 5,
      primaryRelay: (action['relay'] as num?)?.toInt(),
      relays: (j['relays'] is List)
          ? (j['relays'] as List).whereType<Map>().map((r) => AcRelay.fromJson(Map<String, dynamic>.from(r))).toList()
          : const [],
      // Older servers don't send offlineAccess; the firmware still raises the
      // hotspot by default, so assume available with the standard SSID.
      offlineEnabled: offline.isEmpty ? true : offline['enabled'] == true,
      ssid: (offline['ssid'] ?? 'BL-AC-$deviceId').toString(),
      localHost: (offline['host'] ?? '192.168.4.1').toString(),
      bluetoothSupported: offline['bluetooth'] == true,
      fetchedAt: fetchedAt ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'deviceId': deviceId,
        'name': name,
        'location': location,
        'online': online,
        'offlineForSec': offlineForSec,
        'actionSummary': actionSummary,
        'action': {'verb': actionVerb, 'purpose': actionPurpose, 'seconds': actionSeconds, 'relay': primaryRelay},
        'relays': relays.map((r) => r.toJson()).toList(),
        'offlineAccess': {
          'enabled': offlineEnabled,
          'ssid': ssid,
          'host': localHost,
          'bluetooth': bluetoothSupported,
        },
      };

  /// Relays the operator may drive offline (falls back to the access relay).
  List<AcRelay> get controllableRelays {
    if (relays.isNotEmpty) return relays;
    final idx = primaryRelay ?? 1;
    return [AcRelay(index: idx, label: actionPurpose ?? 'Relay $idx', actionVerb: actionVerb, purpose: '', defaultSeconds: actionSeconds)];
  }
}

/// Outcome of one face → door attempt (`POST /recognize-open`).
///
/// The server never actuates late: a command is only sent to a connected
/// controller and is cancelled if not taken within seconds. So there is no
/// "opens when it reconnects" state:
///   granted              controller confirmed the relay fired
///   grantedUnconfirmed   controller took the command; its ack is still pending
///   authorizedNotOpened  the person is allowed, but the door could not be opened
///                        (controller offline / relay fault / not delivered / queue down)
///   inactive             recognised, but no longer entitled (inactive employee,
///                        visitor without an active visit)
enum AcDecision {
  granted,
  grantedUnconfirmed,
  duplicate,
  authorizedNotOpened,
  denied,
  inactive,
  notRecognized,
  noFace,
  watchlisted,
  conflict,
  unavailable,
  error,
}

class AcAttempt {
  final AcDecision decision;
  final String headline;
  final String detail;
  final String? personName;
  final String? personType;
  final double? confidence;
  final String? reason;
  final bool networkError;

  const AcAttempt({
    required this.decision,
    required this.headline,
    required this.detail,
    this.personName,
    this.personType,
    this.confidence,
    this.reason,
    this.networkError = false,
  });

  bool get isGranted =>
      decision == AcDecision.granted || decision == AcDecision.grantedUnconfirmed || decision == AcDecision.duplicate;

  /// Authorised but nothing opened — the operator should ask security.
  bool get isAuthorizedNotOpened => decision == AcDecision.authorizedNotOpened;

  /// Silent outcomes (no face / not recognised) shouldn't hold the screen long.
  bool get isQuiet => decision == AcDecision.noFace;
}

class AccessTerminalApi {
  AccessTerminalApi._();
  static final AccessTerminalApi instance = AccessTerminalApi._();

  final ApiClient _api = ApiClient();
  static const String _base = '/api/modules/access-control';
  static const String _cacheKey = 'ac_terminal_controller_cache';

  /// Resolves the bound controller. Falls back to the last good copy when the
  /// network is down so the terminal (and offline mode) still knows its door.
  Future<({AcController? controller, String? error, bool fromCache})> whoAmI() async {
    try {
      final res = await _api.get('$_base/kiosk-whoami');
      final data = res.data;
      if (data is Map && data['ok'] == true) {
        final c = AcController.fromJson(Map<String, dynamic>.from(data));
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_cacheKey, jsonEncode({...c.toJson(), 'cachedAt': DateTime.now().toIso8601String()}));
        return (controller: c, error: null, fromCache: false);
      }
      return (controller: null, error: 'Unexpected controller response.', fromCache: false);
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final msg = _msg(e);
      if (status == 404 || status == 403 || status == 400) {
        // Authoritative: the binding is gone or wrong — never use a stale cache.
        return (controller: null, error: msg ?? 'This terminal is not linked to a controller.', fromCache: false);
      }
      final cached = await cachedController();
      return (controller: cached, error: cached == null ? (msg ?? 'Cannot reach the platform.') : null, fromCache: cached != null);
    } catch (_) {
      final cached = await cachedController();
      return (controller: cached, error: cached == null ? 'Cannot reach the platform.' : null, fromCache: cached != null);
    }
  }

  Future<AcController?> cachedController() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw == null) return null;
      final m = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final at = DateTime.tryParse(m['cachedAt']?.toString() ?? '');
      // Cached copy reflects the last known state; never claim it is online.
      return AcController.fromJson({...m, 'online': false}, fetchedAt: at);
    } catch (_) {
      return null;
    }
  }

  Future<void> clearCache() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cacheKey);
  }

  /// Sends one face frame. Maps every server outcome to a terminal message.
  Future<AcAttempt> recognizeOpen({required String deviceId, required String frameBase64}) async {
    try {
      final res = await _api.dio.post(
        '$_base/recognize-open',
        data: {'deviceId': deviceId, 'frame_base64': frameBase64},
        options: Options(receiveTimeout: const Duration(seconds: 18), sendTimeout: const Duration(seconds: 12)),
      );
      final data = res.data is Map ? Map<String, dynamic>.from(res.data) : <String, dynamic>{};
      return _mapResult(data);
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final data = e.response?.data is Map ? Map<String, dynamic>.from(e.response!.data) : <String, dynamic>{};
      if (e.response == null) {
        return const AcAttempt(
          decision: AcDecision.error,
          headline: 'No connection',
          detail: 'Cannot reach the platform. Use offline access if the door must be opened.',
          networkError: true,
        );
      }
      if (status == 503 && data['granted'] == true) {
        return _mapResult(data); // granted but the actuation queue failed
      }
      if (status == 503 || status == 502) {
        return const AcAttempt(
          decision: AcDecision.unavailable,
          headline: 'Face recognition unavailable',
          detail: 'The recognition service is not responding. Try again in a moment.',
          reason: 'fr_unavailable',
        );
      }
      if (status == 403 && data['reason'] == 'terminal_not_bound') {
        return AcAttempt(
          decision: AcDecision.error,
          headline: 'Terminal not linked',
          detail: (data['error'] ?? 'This terminal can only operate the controller whose QR it scanned.').toString(),
          reason: 'terminal_not_bound',
        );
      }
      if (status == 413) {
        return const AcAttempt(decision: AcDecision.error, headline: 'Image too large', detail: 'Retrying with a smaller frame.');
      }
      return AcAttempt(
        decision: AcDecision.error,
        headline: 'Request failed',
        detail: (data['error'] ?? data['message'] ?? 'Unexpected error ($status).').toString(),
      );
    } catch (e) {
      return AcAttempt(decision: AcDecision.error, headline: 'Request failed', detail: e.toString());
    }
  }

  AcAttempt _mapResult(Map<String, dynamic> d) {
    final person = d['person'] is Map ? Map<String, dynamic>.from(d['person']) : const <String, dynamic>{};
    final name = person['name']?.toString();
    final type = person['type']?.toString();
    final conf = (person['confidence'] as num?)?.toDouble();
    final reason = d['reason']?.toString();
    final verb = (d['actionVerb'] ?? 'Unlock').toString();
    final label = (d['relayLabel'] ?? d['actionSummary'] ?? 'door').toString();
    final secs = (d['pulseSeconds'] as num?)?.toInt();

    if (d['granted'] == true) {
      if (d['duplicate'] == true) {
        return AcAttempt(
          decision: AcDecision.duplicate,
          headline: 'Already opened',
          detail: '${name ?? 'You'} were granted a moment ago.',
          personName: name, personType: type, confidence: conf, reason: reason,
        );
      }
      if (d['queued'] == false || d['deviceOnline'] == false) {
        // Granted on paper, but no command reached the controller. Nothing will
        // fire later — the server never actuates late.
        return AcAttempt(
          decision: AcDecision.authorizedNotOpened,
          headline: 'Access approved, but the door could not be opened',
          detail: 'Ask security.',
          personName: name, personType: type, confidence: conf, reason: reason ?? 'actuation_queue_unavailable',
        );
      }
      if (d['unconfirmed'] == true || reason == 'granted_unconfirmed') {
        return AcAttempt(
          decision: AcDecision.grantedUnconfirmed,
          headline: 'Welcome${name != null ? ', $name' : ''}',
          detail: '$verb · $label sent — waiting for the controller to confirm.',
          personName: name, personType: type, confidence: conf, reason: reason ?? 'granted_unconfirmed',
        );
      }
      return AcAttempt(
        decision: AcDecision.granted,
        headline: 'Welcome${name != null ? ', $name' : ''}',
        detail: '$verb · $label${secs != null ? ' for ${secs}s' : ''}',
        personName: name, personType: type, confidence: conf, reason: reason,
      );
    }

    // Authorised, but the door did not open (never queued for later).
    if (d['authorized'] == true ||
        reason == 'controller_offline' ||
        reason == 'actuation_failed' ||
        reason == 'actuation_not_delivered') {
      final why = switch (reason) {
        'controller_offline' => 'The door controller is offline. Ask security.',
        'actuation_failed' => 'The controller reported a relay fault. Ask security.',
        'actuation_not_delivered' => 'The controller did not respond in time. Ask security.',
        _ => 'Ask security.',
      };
      return AcAttempt(
        decision: AcDecision.authorizedNotOpened,
        headline: 'Access approved, but the door could not be opened',
        detail: why,
        personName: name, personType: type, confidence: conf, reason: reason,
      );
    }

    switch (reason) {
      case 'person_inactive':
        return AcAttempt(
          decision: AcDecision.inactive,
          headline: 'Access denied',
          detail: '${name ?? 'This person'} is not active on the roster. Contact HR or security.',
          personName: name, personType: type, confidence: conf, reason: reason,
        );
      case 'visit_not_active':
        return AcAttempt(
          decision: AcDecision.inactive,
          headline: 'No active visit',
          detail: '${name ?? 'Visitor'}, please check in at reception first.',
          personName: name, personType: type, confidence: conf, reason: reason,
        );
      case 'no_face':
        return const AcAttempt(decision: AcDecision.noFace, headline: 'No face detected', detail: 'Look straight at the camera.', reason: 'no_face');
      case 'not_recognized':
        return const AcAttempt(
          decision: AcDecision.notRecognized,
          headline: 'Not recognised',
          detail: 'You are not enrolled for this door. Contact security.',
          reason: 'not_recognized',
        );
      case 'watchlisted':
        return AcAttempt(
          decision: AcDecision.watchlisted,
          headline: 'Access denied',
          detail: 'Please wait. Security has been notified.',
          personName: name, personType: type, confidence: conf, reason: reason,
        );
      case 'presence_conflict':
        final conflict = d['conflict'] is Map ? Map<String, dynamic>.from(d['conflict']) : const <String, dynamic>{};
        return AcAttempt(
          decision: AcDecision.conflict,
          headline: 'Access denied',
          detail: '${name ?? 'This person'} was just granted at ${conflict['deviceName'] ?? 'another door'}'
              '${conflict['secondsAgo'] != null ? ' ${conflict['secondsAgo']}s ago' : ''}.',
          personName: name, personType: type, confidence: conf, reason: reason,
        );
      case 'relay_unavailable':
        return AcAttempt(
          decision: AcDecision.unavailable,
          headline: 'Door not configured',
          detail: 'The access relay is disabled on this controller. Contact the administrator.',
          personName: name, personType: type, confidence: conf, reason: reason,
        );
      case 'no_access_rule':
      default:
        return AcAttempt(
          decision: AcDecision.denied,
          headline: 'Access denied',
          detail: '${name ?? 'You'} ${name != null ? 'is' : 'are'} not allowed through this door at this time.',
          personName: name, personType: type, confidence: conf, reason: reason ?? 'no_access_rule',
        );
    }
  }

  /// Keeps the terminal's single-active-session presence alive. Returns
  /// 'locked' when an administrator locked the terminal, 'ok' otherwise.
  Future<String> heartbeat({required String deviceIdentifier, required String controllerName}) async {
    try {
      final res = await _api.post(AppConfig.deviceHeartbeatEndpoint, data: {
        'deviceIdentifier': deviceIdentifier,
        'deviceType': 'mobile_access_terminal',
        'currentRoute': '/access-control/kiosk',
        'locationName': controllerName,
        'orientation': 'portrait',
        'isStandalone': true,
        'esp32Relay': true,
        'appVersion': AppConfig.appVersion,
      });
      final data = res.data;
      if (data is Map && data['status'] == 'locked') return 'locked';
      return 'ok';
    } catch (_) {
      return 'unreachable';
    }
  }

  /// Uploads offline (hotspot) actions. Returns ids the server acknowledged.
  Future<bool> uploadOfflineEvents(List<Map<String, dynamic>> events) async {
    if (events.isEmpty) return true;
    try {
      final res = await _api.post('$_base/terminal-offline-events', data: {'events': events});
      return res.data is Map && res.data['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  static String? _msg(DioException e) {
    final d = e.response?.data;
    if (d is Map) return (d['error'] ?? d['message'])?.toString();
    return null;
  }
}

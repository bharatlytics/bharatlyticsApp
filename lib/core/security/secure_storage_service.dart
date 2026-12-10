import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/app_constants.dart';
import '../utils/log.dart';

/// Session secrets (access token, refresh tokens, company id, session type)
/// live in the platform keystore via flutter_secure_storage — Android Keystore
/// backed ciphers / iOS Keychain. Everything is cached in memory after [init]
/// so hot paths (the Dio interceptor) never pay an async keystore read.
///
/// Non-secret data (cached user profile JSON, server URL) stays in
/// SharedPreferences as before.
class SecureStorageService {
  static final SecureStorageService _instance = SecureStorageService._internal();
  factory SecureStorageService() => _instance;
  SecureStorageService._internal();

  // flutter_secure_storage >= 10 replaced Jetpack EncryptedSharedPreferences
  // (deprecated upstream) with RSA-OAEP + AES-GCM keystore ciphers; the default
  // AndroidOptions() is the secure, recommended configuration.
  static const FlutterSecureStorage _secure = FlutterSecureStorage(
    aOptions: AndroidOptions(),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );

  /// SharedPreferences keys that held secrets in earlier builds.
  static const List<String> _legacyTokenKeys = [AppConstants.keyLegacyAuthToken, AppConstants.keyAuthToken];
  static const List<String> _legacyCompanyKeys = [AppConstants.keyLegacyCompanyId, AppConstants.keyCompanyId];
  static const List<String> _legacyRefreshKeys = [AppConstants.keyRefreshToken, 'bharatlytics_device_refresh_token'];

  SharedPreferences? _prefs;
  final Map<String, String?> _cache = {};
  Future<void>? _initFuture;

  Future<SharedPreferences> get _storage async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  /// Loads secrets into memory and migrates legacy SharedPreferences secrets
  /// on first run. Safe to call many times; work happens once.
  Future<void> init() => _initFuture ??= _doInit();

  Future<void> _doInit() async {
    final prefs = await _storage;
    try {
      for (final k in const [
        AppConstants.secureKeyAccessToken,
        AppConstants.secureKeyRefreshToken,
        AppConstants.secureKeyDeviceRefreshToken,
        AppConstants.secureKeyCompanyId,
        AppConstants.secureKeySessionType,
      ]) {
        _cache[k] = await _secure.read(key: k);
      }
    } catch (e) {
      // Corrupt keystore entry (e.g. restored from an old backup): start clean.
      logDebug('[SecureStorage] read failed, resetting secure session: $e');
      _cache.clear();
      try {
        await _secure.deleteAll();
      } catch (_) {}
    }
    await _migrateLegacy(prefs);
  }

  Future<void> _migrateLegacy(SharedPreferences prefs) async {
    String? firstOf(List<String> keys) {
      for (final k in keys) {
        final v = prefs.getString(k);
        if (v != null && v.isNotEmpty) return v;
      }
      return null;
    }

    final legacyToken = firstOf(_legacyTokenKeys);
    final legacyCompany = firstOf(_legacyCompanyKeys);
    final legacyRefresh = firstOf(_legacyRefreshKeys);
    if (legacyToken == null && legacyCompany == null && legacyRefresh == null) return;

    try {
      if (legacyToken != null && (_cache[AppConstants.secureKeyAccessToken] ?? '').isEmpty) {
        await _write(AppConstants.secureKeyAccessToken, legacyToken);
      }
      if (legacyCompany != null && (_cache[AppConstants.secureKeyCompanyId] ?? '').isEmpty) {
        await _write(AppConstants.secureKeyCompanyId, legacyCompany);
      }
      if (legacyRefresh != null) {
        // Legacy builds kept one refresh slot for both kinds of session; the
        // cached profile tells us which kind it was.
        final isDevice = _legacyUserIsDevice(prefs.getString(AppConstants.keyUserContext));
        final type = isDevice ? AppConstants.sessionTypeDevice : AppConstants.sessionTypeUser;
        final slot = isDevice ? AppConstants.secureKeyDeviceRefreshToken : AppConstants.secureKeyRefreshToken;
        if ((_cache[slot] ?? '').isEmpty) await _write(slot, legacyRefresh);
        if ((_cache[AppConstants.secureKeySessionType] ?? '').isEmpty) {
          await _write(AppConstants.secureKeySessionType, type);
        }
      }
      // Only delete plaintext copies once the secure write succeeded.
      for (final k in [..._legacyTokenKeys, ..._legacyCompanyKeys, ..._legacyRefreshKeys, 'bharatlytics_company_id']) {
        await prefs.remove(k);
      }
      logDebug('[SecureStorage] migrated legacy session secrets to secure storage');
    } catch (e) {
      logDebug('[SecureStorage] legacy migration failed (will retry next launch): $e');
    }
  }

  static bool _legacyUserIsDevice(String? userJson) {
    if (userJson == null || userJson.isEmpty) return false;
    try {
      final m = jsonDecode(userJson);
      if (m is! Map) return false;
      if (m['isDevice'] == true) return true;
      final roles = m['roles'];
      return (roles is List && roles.map((e) => e.toString()).contains('device_kiosk')) ||
          m['role']?.toString() == 'device_kiosk';
    } catch (_) {
      return false;
    }
  }

  Future<void> _write(String key, String? value) async {
    if (value == null || value.isEmpty) {
      _cache[key] = null;
      await _secure.delete(key: key);
    } else {
      _cache[key] = value;
      await _secure.write(key: key, value: value);
    }
  }

  // ── Synchronous cached reads (valid after init()) ──────────────────────────
  String? get cachedToken => _cache[AppConstants.secureKeyAccessToken];
  String? get cachedCompanyId => _cache[AppConstants.secureKeyCompanyId];
  String? get cachedRefreshToken => _cache[AppConstants.secureKeyRefreshToken];
  String? get cachedDeviceRefreshToken => _cache[AppConstants.secureKeyDeviceRefreshToken];
  String? get cachedSessionType => _cache[AppConstants.secureKeySessionType];

  // ── Public API (unchanged signatures + refresh/session-type additions) ─────

  Future<void> saveToken(String token) async {
    await init();
    await _write(AppConstants.secureKeyAccessToken, token);
  }

  Future<String?> getToken() async {
    await init();
    return cachedToken;
  }

  Future<void> saveRefreshToken(String? token) async {
    await init();
    await _write(AppConstants.secureKeyRefreshToken, token);
  }

  Future<String?> getRefreshToken() async {
    await init();
    return cachedRefreshToken;
  }

  Future<void> saveDeviceRefreshToken(String? token) async {
    await init();
    await _write(AppConstants.secureKeyDeviceRefreshToken, token);
  }

  Future<String?> getDeviceRefreshToken() async {
    await init();
    return cachedDeviceRefreshToken;
  }

  /// [type] is [AppConstants.sessionTypeUser] or [AppConstants.sessionTypeDevice].
  Future<void> saveSessionType(String? type) async {
    await init();
    await _write(AppConstants.secureKeySessionType, type);
  }

  Future<String?> getSessionType() async {
    await init();
    return cachedSessionType;
  }

  Future<void> saveUserContext(String userJson) async {
    final s = await _storage;
    await s.setString(AppConstants.keyUserContext, userJson);
  }

  Future<String?> getUserContext() async {
    final s = await _storage;
    return s.getString(AppConstants.keyUserContext);
  }

  Future<void> saveCompanyId(String companyId) async {
    await init();
    await _write(AppConstants.secureKeyCompanyId, companyId);
  }

  Future<String?> getCompanyId() async {
    await init();
    return cachedCompanyId;
  }

  Future<void> saveServerUrl(String url) async {
    final s = await _storage;
    await s.setString(AppConstants.keyCustomServerUrl, url);
  }

  Future<String?> getServerUrl() async {
    final s = await _storage;
    return s.getString(AppConstants.keyCustomServerUrl);
  }

  /// Removes every session secret (secure storage) plus legacy/plain copies.
  Future<void> clearSession() async {
    await init();
    for (final k in const [
      AppConstants.secureKeyAccessToken,
      AppConstants.secureKeyRefreshToken,
      AppConstants.secureKeyDeviceRefreshToken,
      AppConstants.secureKeyCompanyId,
      AppConstants.secureKeySessionType,
    ]) {
      try {
        await _write(k, null);
      } catch (_) {
        _cache[k] = null;
      }
    }
    final s = await _storage;
    for (final k in [
      ..._legacyTokenKeys,
      ..._legacyCompanyKeys,
      ..._legacyRefreshKeys,
      'bharatlytics_company_id',
      AppConstants.keyUserContext,
    ]) {
      await s.remove(k);
    }
  }
}

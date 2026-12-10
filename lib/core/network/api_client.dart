import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../constants/app_constants.dart';
import '../platform/client_platform.dart';
import '../security/device_fingerprint_service.dart';
import '../security/secure_storage_service.dart';
import '../utils/log.dart';

/// Why the server ended the current session. Published by [ApiClient] so the
/// auth layer can sign out and route back to login with a clear message.
class SessionInvalidation {
  final String code;
  final String message;
  const SessionInvalidation(this.code, this.message);
}

class ApiClient {
  late final Dio _dio;

  static final ApiClient _instance = ApiClient._internal();
  factory ApiClient() => _instance;

  /// Fires when the server rejects the session and it cannot be refreshed
  /// (expired token, DEVICE_LOCKED, SESSION_SUPERSEDED, SESSION_REVOKED, ...).
  static final ValueNotifier<SessionInvalidation?> sessionInvalidated = ValueNotifier(null);

  /// Server codes that mean "this session is over" — refreshing cannot help.
  static const Set<String> _terminalAuthCodes = {
    'DEVICE_LOCKED',
    'SESSION_SUPERSEDED',
    'SESSION_REVOKED',
    'DEVICE_REFRESH_INVALID',
    'QR_ROTATED',
  };

  /// Endpoints whose 401 means "bad credentials", not "session expired".
  static const List<String> _authEndpoints = [
    '/api/auth/login',
    '/api/auth/device-login',
    '/api/auth/kiosk-qr-login',
    '/api/auth/device-refresh',
    '/api/auth/refresh',
    '/api/auth/logout',
  ];

  /// The live access token. Every change (login, refresh, logout) is published
  /// here, so long-lived consumers (AuthProvider, WebSocket reconnects) always
  /// use the current token instead of a login-time copy.
  static final ValueNotifier<String?> tokenNotifier = ValueNotifier<String?>(null);

  /// Bearer token of the current session, kept in memory (loaded once from
  /// secure storage at startup) so requests never pay a keystore read.
  static String? get currentToken => tokenNotifier.value;
  static set currentToken(String? v) => tokenNotifier.value = (v == null || v.isEmpty) ? null : v;

  static String? currentCompanyId;

  /// Loads secrets from secure storage into memory once (and migrates legacy
  /// SharedPreferences secrets). Called from main() before runApp; the
  /// interceptor also awaits it so an early request can't go out unauthenticated.
  static Future<void>? _bootstrap;
  static Future<void> ensureSessionLoaded() => _bootstrap ??= () async {
        final store = SecureStorageService();
        await store.init();
        currentToken ??= store.cachedToken;
        currentCompanyId ??= store.cachedCompanyId;
      }();

  /// Single-flight refresh: concurrent 401s share one refresh call.
  Future<({String? token, bool networkFailed})>? _refreshInFlight;

  ApiClient._internal() {
    _dio = Dio(
      BaseOptions(
        baseUrl: AppConfig.baseUrl,
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 12),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
      ),
    );

    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          try {
            await ensureSessionLoaded();
          } catch (e) {
            logDebug('[ApiClient] secure session load failed: $e');
          }
          final token = currentToken;
          final companyId = currentCompanyId;
          if (token != null && token.isNotEmpty && options.headers['Authorization'] == null) {
            options.headers['Authorization'] = 'Bearer $token';
          }
          if (companyId != null && companyId.isNotEmpty) {
            options.headers['x-company-id'] = companyId;
          }

          // Platform telemetry headers (real OS, not hardcoded)
          options.headers['User-Agent'] = ClientPlatform.userAgent(AppConfig.appVersion);
          options.headers['x-device-type'] = ClientPlatform.deviceTypeLabel;
          options.headers['x-client-platform'] = ClientPlatform.osName;
          options.headers['x-client-version'] = AppConfig.appVersion;

          // Use ONLY cached GPS — NEVER block a network call waiting for hardware
          final cached = DeviceFingerprintService.getCachedLocation();
          options.headers['x-geo-lat'] = cached['latitude']?.toString() ?? '0';
          options.headers['x-geo-lng'] = cached['longitude']?.toString() ?? '0';
          options.headers['x-geo-accuracy'] = '${cached['accuracy'] ?? 0}m';

          // Ensure path routes through /blgroup
          if (!options.path.startsWith('http')) {
            final cleanPath = options.path.startsWith('/') ? options.path.substring(1) : options.path;
            final base = AppConfig.baseUrl.endsWith('/') ? AppConfig.baseUrl : '${AppConfig.baseUrl}/';
            options.path = '$base$cleanPath';
          }

          return handler.next(options);
        },
        onResponse: (response, handler) async {
          await _captureRefreshCookie(response);
          return handler.next(response);
        },
        onError: (DioException e, handler) async {
          if (e.response?.statusCode != 401 || _isAuthEndpoint(e.requestOptions.path)) {
            return handler.next(e);
          }
          final data = e.response?.data;
          final code = data is Map ? data['code']?.toString() : null;
          final serverMsg = data is Map ? (data['error'] ?? data['message'])?.toString() : null;

          // Renew once (user or device refresh, by session type) and replay.
          if (!_terminalAuthCodes.contains(code) && e.requestOptions.extra['bl_retried'] != true) {
            final outcome = await _refreshSession();
            if (outcome.token != null) {
              final opts = e.requestOptions;
              opts.extra['bl_retried'] = true;
              opts.headers['Authorization'] = 'Bearer ${outcome.token}';
              // A FormData body is finalized once sent; replaying the same
              // instance throws "FormData has already been finalized".
              if (opts.data is FormData) {
                opts.data = (opts.data as FormData).clone();
              }
              try {
                return handler.resolve(await _dio.fetch(opts));
              } on DioException catch (retryErr) {
                return handler.next(retryErr);
              }
            }
            // Refresh unreachable (network / 5xx): keep the refresh token and the
            // session; the next call retries. Signing out over a blip is worse.
            if (outcome.networkFailed) return handler.next(e);
          }

          await _clearStoredSession();
          sessionInvalidated.value = SessionInvalidation(
            code ?? 'SESSION_EXPIRED',
            _friendlyAuthMessage(code, serverMsg),
          );
          return handler.next(e);
        },
      ),
    );
  }

  Dio get dio => _dio;

  bool _isAuthEndpoint(String path) => _authEndpoints.any((p) => path.contains(p));

  // ── User refresh token transport ──────────────────────────────────────────
  // The backend issues the user refresh token ONLY as an httpOnly cookie
  // (`bl_refresh_token`, auth.js /login + /refresh) and reads it ONLY from the
  // cookie on /refresh and /logout. Dio has no cookie jar, so we capture the
  // Set-Cookie value into secure storage and replay it as a Cookie header on
  // those two calls. It is never sent anywhere else.
  static const String refreshCookieName = 'bl_refresh_token';

  /// Returns the refresh token from a response's Set-Cookie headers:
  /// a non-empty value when issued/rotated, '' when the server cleared it,
  /// null when the response did not touch the cookie.
  static String? refreshTokenFromSetCookie(Headers headers) {
    final cookies = headers.map['set-cookie'];
    if (cookies == null) return null;
    String? found;
    for (final raw in cookies) {
      final first = raw.split(';').first.trim();
      final eq = first.indexOf('=');
      if (eq <= 0 || first.substring(0, eq).trim() != refreshCookieName) continue;
      final value = Uri.decodeComponent(first.substring(eq + 1).trim());
      final expired = raw.toLowerCase().contains('expires=thu, 01 jan 1970');
      // clearRefreshCookie emits one cleared cookie per path; a real value wins.
      if (value.isNotEmpty && !expired) return value;
      found = '';
    }
    return found;
  }

  /// Cookie header carrying the user refresh token (for /refresh and /logout).
  static Map<String, String> refreshCookieHeader(String? refreshToken) =>
      (refreshToken == null || refreshToken.isEmpty) ? const {} : {'Cookie': '$refreshCookieName=$refreshToken'};

  Future<void> _captureRefreshCookie(Response response) async {
    final path = response.requestOptions.path;
    if (!path.contains(AppConfig.loginEndpoint) && !path.contains(AppConfig.refreshEndpoint)) return;
    final value = refreshTokenFromSetCookie(response.headers);
    if (value == null || value.isEmpty) return;
    try {
      await SecureStorageService().saveRefreshToken(value);
    } catch (e) {
      logDebug('[ApiClient] could not persist refresh token: $e');
    }
  }

  static String _friendlyAuthMessage(String? code, String? serverMsg) {
    switch (code) {
      case 'DEVICE_LOCKED':
        return 'This terminal was locked or deactivated by an administrator.';
      case 'SESSION_SUPERSEDED':
        return 'This terminal was signed in on another device. Scan the QR again to take it back.';
      case 'SESSION_REVOKED':
        return serverMsg ?? 'Your session was ended by an administrator. Please sign in again.';
      case 'QR_ROTATED':
        return 'The controller QR was replaced. Scan the new QR to sign in.';
      case 'DEVICE_REFRESH_INVALID':
        return 'The terminal session expired. Scan the device QR to sign in again.';
      default:
        return 'Your session expired. Please sign in again.';
    }
  }

  /// Exchanges the stored refresh token for a new access token, using the
  /// endpoint that matches the persisted session type:
  ///  * 'user'   → POST /api/auth/refresh        Cookie: bl_refresh_token=…
  ///  * 'device' → POST /api/auth/device-refresh {deviceRefreshToken}
  /// No cross-endpoint fallback. `networkFailed` is set for transport errors,
  /// timeouts and 5xx (the refresh token is kept for a later attempt).
  Future<({String? token, bool networkFailed})> _refreshSession() {
    return _refreshInFlight ??= () async {
      final store = SecureStorageService();
      String? type;
      try {
        await store.init();
        type = store.cachedSessionType;
        // Sessions persisted before session-type existed: infer from which
        // refresh slot holds a token (never try both).
        if (type == null || type.isEmpty) {
          if ((store.cachedDeviceRefreshToken ?? '').isNotEmpty) {
            type = AppConstants.sessionTypeDevice;
          } else if ((store.cachedRefreshToken ?? '').isNotEmpty) {
            type = AppConstants.sessionTypeUser;
          }
        }
        final isDevice = type == AppConstants.sessionTypeDevice;
        final refresh = isDevice ? store.cachedDeviceRefreshToken : store.cachedRefreshToken;
        if (type == null || refresh == null || refresh.isEmpty) return (token: null, networkFailed: false);

        // Bare client: must not recurse through this interceptor.
        final bare = Dio(BaseOptions(
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 10),
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            'User-Agent': ClientPlatform.userAgent(AppConfig.appVersion),
          },
        ));
        final base = AppConfig.baseUrl.endsWith('/') ? AppConfig.baseUrl.substring(0, AppConfig.baseUrl.length - 1) : AppConfig.baseUrl;

        final Response res = isDevice
            ? await bare.post('$base${AppConfig.deviceRefreshEndpoint}', data: {'deviceRefreshToken': refresh})
            // User refresh is cookie-only on the server (no body fallback).
            : await bare.post('$base${AppConfig.refreshEndpoint}',
                data: const <String, dynamic>{}, options: Options(headers: refreshCookieHeader(refresh)));

        final data = res.data;
        final token = (data is Map ? (data['token'] ?? data['accessToken']) : null)?.toString();
        if (token == null || token.isEmpty) return (token: null, networkFailed: false);
        await store.saveToken(token);
        // Device refresh rotates in the body; user refresh rotates via Set-Cookie.
        // (In the server's concurrent-refresh grace case no new cookie is set,
        // and the current token stays valid.)
        final nextRefresh = isDevice
            ? (data is Map ? (data['deviceRefreshToken'] ?? data['refreshToken'])?.toString() : null)
            : refreshTokenFromSetCookie(res.headers);
        if (nextRefresh != null && nextRefresh.isNotEmpty) {
          // Rotated on every use.
          if (isDevice) {
            await store.saveDeviceRefreshToken(nextRefresh);
          } else {
            await store.saveRefreshToken(nextRefresh);
          }
        }
        if ((store.cachedSessionType ?? '').isEmpty) await store.saveSessionType(type);
        currentToken = token; // publishes to tokenNotifier listeners
        return (token: token, networkFailed: false);
      } on DioException catch (e) {
        final status = e.response?.statusCode;
        // Transport failures, timeouts and server errors are not an answer
        // about the refresh token — keep it.
        if (e.response == null || (status != null && status >= 500)) {
          return (token: null, networkFailed: true);
        }
        // Authoritative rejection (4xx): the refresh token is dead. Clear the
        // slot that was actually used (type may have been inferred above).
        if (type == AppConstants.sessionTypeDevice) {
          await store.saveDeviceRefreshToken(null);
        } else {
          await store.saveRefreshToken(null);
        }
        return (token: null, networkFailed: false);
      } catch (e) {
        logDebug('[ApiClient] refresh error: $e');
        return (token: null, networkFailed: true);
      } finally {
        _refreshInFlight = null;
      }
    }();
  }

  Future<void> _clearStoredSession() async {
    currentToken = null;
    currentCompanyId = null;
    try {
      await SecureStorageService().clearSession();
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    for (final k in [
      AppConstants.keyLegacyAuthToken,
      AppConstants.keyAuthToken,
      AppConstants.keyLegacyCompanyId,
      AppConstants.keyCompanyId,
      'bharatlytics_company_id',
      AppConstants.keyUserContext,
      AppConstants.keyRefreshToken,
      AppConstants.keyDeviceDefaultRoute,
      AppConstants.keyDeviceName,
    ]) {
      await prefs.remove(k);
    }
  }

  Future<Response> get(String path, {Map<String, dynamic>? queryParameters, Options? options}) async {
    return _dio.get(path, queryParameters: queryParameters, options: options);
  }

  Future<Response> post(String path, {dynamic data, Map<String, dynamic>? queryParameters, Options? options}) async {
    return _dio.post(path, data: data, queryParameters: queryParameters, options: options);
  }

  Future<Response> put(String path, {dynamic data, Map<String, dynamic>? queryParameters, Options? options}) async {
    return _dio.put(path, data: data, queryParameters: queryParameters, options: options);
  }

  Future<Response> patch(String path, {dynamic data, Map<String, dynamic>? queryParameters, Options? options}) async {
    return _dio.patch(path, data: data, queryParameters: queryParameters, options: options);
  }

  Future<Response> delete(String path, {dynamic data, Map<String, dynamic>? queryParameters, Options? options}) async {
    return _dio.delete(path, data: data, queryParameters: queryParameters, options: options);
  }
}

import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/config/app_config.dart';
import '../core/constants/app_constants.dart';
import '../core/network/api_client.dart';
import '../core/security/device_fingerprint_service.dart';
import '../core/security/rbac_policy.dart';
import '../core/security/secure_storage_service.dart';
import '../core/services/location_trace_service.dart';
import '../core/services/notification_service.dart';
import '../core/services/offline_employee_service.dart';
import '../core/services/app_update_service.dart';
import '../models/user_model.dart';

class AuthProvider extends ChangeNotifier {
  final ApiClient _apiClient = ApiClient();
  final SecureStorageService _secureStorage = SecureStorageService();
  
  UserModel? _user;
  String? _token;
  bool _isLoading = false;
  bool _initialized = false;
  String? _errorMessage;
  Timer? _heartbeatTimer;
  String? _deviceId;
  String? _sessionId;
  String? _deviceDefaultRoute;
  String? _deviceName;
  String? _sessionEndReason;

  static const String _kDeviceDefaultRoute = 'bl_device_default_route';
  static const String _kDeviceName = 'bl_device_name';
  static const String _kDeviceIdentifier = 'bl_device_identifier';
  String? _deviceIdentifier;

  /// Fleet identifier of this provisioned device (device sessions only).
  String? get deviceIdentifier => _deviceIdentifier;

  /// Server-assigned landing route for a device session (e.g. '/vms/kiosk',
  /// '/access-control/kiosk'). Null for user sessions.
  String? get deviceDefaultRoute => _deviceDefaultRoute;
  String? get deviceName => _deviceName;

  /// True when this device session is an Access Control terminal (signed in by
  /// scanning a door controller's Login QR) rather than a VMS gate kiosk.
  bool get isAccessControlTerminal {
    if (_user?.isDevice != true) return false;
    final route = _deviceDefaultRoute ?? '';
    if (route.startsWith('/access-control')) return true;
    // Fallback for sessions restored before the route was persisted: AC
    // terminals are provisioned as ac-<controllerId>@device.local.
    final email = (_user?.email ?? '').toLowerCase();
    return email.startsWith('ac-') && email.endsWith('@device.local');
  }

  /// Why the last session ended on the server side (shown once on the login screen).
  String? get sessionEndReason => _sessionEndReason;
  void clearSessionEndReason() {
    if (_sessionEndReason == null) return;
    _sessionEndReason = null;
    notifyListeners();
  }

  UserModel? get user => _user;
  String? get token => _token;
  String? get deviceId => _deviceId;
  String? get sessionId => _sessionId;
  bool get isLoading => _isLoading;
  /// True once the saved-session restore attempt has completed (success or not).
  /// The root AuthGate waits on this before deciding login vs portal.
  bool get isInitialized => _initialized;
  String? get errorMessage => _errorMessage;
  bool get isAuthenticated => _token != null && _token!.isNotEmpty;

  /// Client-side RBAC policy for the current user, mirroring backend rules.
  RbacPolicy get rbac => RbacPolicy(_user);

  // Role checks for client screens
  bool get isSuperAdmin => _user?.role == 'super_admin' || (_user?.roles.contains('super_admin') ?? false);
  bool get isClientAdmin => !isSuperAdmin && (_user?.role == 'client_admin' || _user?.role == 'admin' || _user?.role == 'company_super_admin');
  bool get isSecurityGuard => _user?.role == 'security_guard' || _user?.role == 'guard' || _user?.role == 'kiosk';
  bool get isEmployee => _user?.role == 'employee' || _user?.role == 'host' || _user?.role == 'operator';

  AuthProvider() {
    ApiClient.sessionInvalidated.addListener(_onSessionInvalidated);
    ApiClient.tokenNotifier.addListener(_onTokenRotated);
    _loadSavedSession();
  }

  @override
  void dispose() {
    _stopHeartbeat();
    ApiClient.sessionInvalidated.removeListener(_onSessionInvalidated);
    ApiClient.tokenNotifier.removeListener(_onTokenRotated);
    super.dispose();
  }

  /// ApiClient silently refreshes the access token; keep our copy (and the
  /// services that were handed the login-time token) in step with it.
  void _onTokenRotated() {
    final t = ApiClient.currentToken;
    if (t == null || t.isEmpty || t == _token || _token == null) return;
    _token = t;
    if (_user != null) LocationTraceService().updateUser(_user!, token: t);
  }

  /// Persists the tenant id to secure storage and the request header source.
  Future<void> _setCompanyId(String? companyId) async {
    if (companyId == null || companyId.isEmpty) return;
    ApiClient.currentCompanyId = companyId;
    try {
      await _secureStorage.saveCompanyId(companyId);
    } catch (_) {}
  }

  /// The server rejected the session and it could not be refreshed. Sign out
  /// locally (the token is already dead, so no server call) and let AuthGate
  /// route to the login screen with the reason.
  void _onSessionInvalidated() {
    final inv = ApiClient.sessionInvalidated.value;
    if (inv == null || !isAuthenticated) return;
    ApiClient.sessionInvalidated.value = null;
    debugPrint('[AuthProvider] Session invalidated by server: ${inv.code}');
    _sessionEndReason = inv.message;
    unawaited(_signOutLocally());
  }

  static final List<VoidCallback> _sessionPurgeCallbacks = [];
  static void registerSessionPurgeCallback(VoidCallback cb) {
    if (!_sessionPurgeCallbacks.contains(cb)) {
      _sessionPurgeCallbacks.add(cb);
    }
  }
  static void unregisterSessionPurgeCallback(VoidCallback cb) {
    _sessionPurgeCallbacks.remove(cb);
  }
  static void notifySessionPurge() {
    debugPrint('[AuthProvider] 🚨 PURGING ALL SESSION & COMPANY CACHES ACROSS PROVIDERS');
    for (final cb in List<VoidCallback>.from(_sessionPurgeCallbacks)) {
      try {
        cb();
      } catch (e) {
        debugPrint('[AuthProvider] Session purge callback error: $e');
      }
    }
  }

  Future<void> _signOutLocally() async {
    _stopHeartbeat();
    LocationTraceService().stopTracking();
    NotificationService().disposeService();
    _token = null;
    ApiClient.currentToken = null;
    ApiClient.currentCompanyId = null;
    _user = null;
    _deviceDefaultRoute = null;
    _deviceName = null;
    _deviceIdentifier = null;

    notifySessionPurge();
    await OfflineEmployeeService().clearAll();
    try {
      await _secureStorage.clearSession();
    } catch (_) {}

    final prefs = await SharedPreferences.getInstance();
    final allKeys = prefs.getKeys().toList();
    for (final k in allKeys) {
      if (k.startsWith('bharatlytics_') || k.startsWith('offline_') || [
        'auth_token', AppConstants.keyAuthToken, AppConstants.keyLegacyAuthToken,
        'company_id', AppConstants.keyCompanyId, AppConstants.keyLegacyCompanyId,
        AppConstants.keyUserContext, AppConstants.keyRefreshToken, _kDeviceDefaultRoute, _kDeviceName,
        _kDeviceIdentifier,
      ].contains(k)) {
        await prefs.remove(k);
      }
    }
    notifyListeners();
  }

  Future<void> _persistDeviceSession(Map data) async {
    final prefs = await SharedPreferences.getInstance();
    final refresh = data['deviceRefreshToken']?.toString();
    if (refresh != null && refresh.isNotEmpty) {
      // Secure storage only: a device refresh token is a long-lived credential.
      try {
        await _secureStorage.saveDeviceRefreshToken(refresh);
        await _secureStorage.saveRefreshToken(null);
        await _secureStorage.saveSessionType(AppConstants.sessionTypeDevice);
      } catch (_) {}
    }
    final userMap = data['user'];
    final route = (data['defaultRoute'] ?? (userMap is Map ? userMap['defaultRoute'] : null))?.toString();
    _deviceDefaultRoute = (route != null && route.isNotEmpty) ? route : '/vms/kiosk';
    await prefs.setString(_kDeviceDefaultRoute, _deviceDefaultRoute!);
    _deviceName = (data['deviceName'] ?? (userMap is Map ? userMap['name'] : null))?.toString();
    if (_deviceName != null) await prefs.setString(_kDeviceName, _deviceName!);
    // Fleet identity (non-secret). /me does not return it, so keep the login copy.
    final ident = (data['deviceIdentifier'] ?? (userMap is Map ? userMap['deviceIdentifier'] : null))?.toString();
    _deviceIdentifier = (ident != null && ident.isNotEmpty) ? ident : null;
    if (_deviceIdentifier != null) {
      await prefs.setString(_kDeviceIdentifier, _deviceIdentifier!);
    } else {
      await prefs.remove(_kDeviceIdentifier);
    }
  }

  Future<void> _initDeviceSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _deviceId = prefs.getString(AppConstants.keyDeviceId) ?? prefs.getString('bl_device_id');
      if (_deviceId == null || _deviceId!.isEmpty) {
        _deviceId = 'mob_dev_${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';
        await prefs.setString(AppConstants.keyDeviceId, _deviceId!);
        await prefs.setString('bl_device_id', _deviceId!);
      }
      
      _sessionId = prefs.getString(AppConstants.keySessionId) ?? prefs.getString('bl_session_id');
      if (_sessionId == null || _sessionId!.isEmpty) {
        _sessionId = 'mob_sess_${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';
        await prefs.setString(AppConstants.keySessionId, _sessionId!);
        await prefs.setString('bl_session_id', _sessionId!);
      }
    } catch (_) {}
  }

  Future<void> _loadSavedSession() async {
    _isLoading = true;
    notifyListeners();

    try {
      await _initDeviceSession();

      // Secrets live in secure storage (legacy plaintext copies are migrated
      // and deleted on first load), so restore from there — never from prefs.
      await ApiClient.ensureSessionLoaded();
      final prefs = await SharedPreferences.getInstance();
      _token = ApiClient.currentToken ?? _secureStorage.cachedToken;
      ApiClient.currentToken = _token;
      _deviceDefaultRoute = prefs.getString(_kDeviceDefaultRoute);
      _deviceName = prefs.getString(_kDeviceName);
      _deviceIdentifier = prefs.getString(_kDeviceIdentifier);

      // Restore cached user profile JSON for instant offline startup
      final userJsonStr = prefs.getString(AppConstants.keyUserContext);
      if (userJsonStr != null && userJsonStr.isNotEmpty) {
        try {
          final userMap = jsonDecode(userJsonStr);
          if (userMap is Map<String, dynamic>) {
            _user = UserModel.fromJson(userMap);
          } else if (userMap is Map) {
            _user = UserModel.fromJson(Map<String, dynamic>.from(userMap));
          }
        } catch (e) {
          debugPrint('[AuthProvider] Error deserializing cached user: $e');
        }
      }

      if (_token != null && _token!.isNotEmpty) {
        ApiClient.currentToken = _token;

        // If we don't have a cached user yet, create a NEUTRAL provisional placeholder.
        // It must NOT carry any admin role or module entitlement: until fetchProfile()
        // returns the real record, the UI treats this as "restoring session" and shows
        // no privileged surfaces. A stale token with no cached user must never render
        // an admin portal.
        final storedCompId = ApiClient.currentCompanyId ?? _secureStorage.cachedCompanyId;
        ApiClient.currentCompanyId = storedCompId;
        _user ??= UserModel(
          id: 'usr_restored_session',
          email: 'user@bharatlytics.com',
          name: 'Restoring session…',
          role: '',
          roles: const [],
          effectiveRbacModules: const [],
          companyId: storedCompId,
          companyName: '',
          companyCode: '',
          isProvisional: true,
        );

        _startHeartbeat();

        // Start 30-minute continuous location tracking
        if (_user != null) {
          LocationTraceService().startTracking(
            user: _user!,
            token: _token!,
            deviceId: _deviceId,
          );
          NotificationService().initializeForUser(
            user: _user!,
            token: _token!,
            deviceId: _deviceId,
          );
        }

        // Asynchronously refresh the profile in background without blocking initial render
        unawaited(fetchProfile());
      }
    } catch (e) {
      debugPrint('[AuthProvider] Error restoring session: $e');
    } finally {
      _isLoading = false;
      _initialized = true;
      notifyListeners();
    }
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    AppUpdateService().start();
    _sendHeartbeat();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 40), (_) => _sendHeartbeat());
  }

  void _stopHeartbeat() {
    AppUpdateService().stop();
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
  }

  Future<void> _sendHeartbeat() async {
    if (!isAuthenticated || _user == null) return;
    try {
      final loc = await DeviceFingerprintService.acquireDeviceLocation();
      await _apiClient.post(
        AppConfig.authHeartbeatEndpoint,
        data: {
          'companyId': _user?.companyId,
          'userId': _user?.id,
          'activePage': '/mobile/portal',
          'activeAppId': 'enterprise_mobile_hub',
          'activeAppName': 'Enterprise Mobile App Hub',
          'activeScreenName': 'Mobile Operations Portal',
          'screenResolution': '1080x2400',
          'viewportSize': '412x915',
          'deviceType': 'Mobile App (Android)',
          'deviceId': _deviceId,
          'tabSessionId': _sessionId,
          'os': 'Android',
          'browser': 'Flutter Native App',
          'location': loc,
          'sessionDurationSeconds': 40,
        },
      );
    } catch (_) {}
  }

  Future<bool> login({
    required String email,
    required String password,
    String? companyCode,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _initDeviceSession();
      final sessionTelemetry = DeviceFingerprintService.collectSessionTelemetry();
      final locationTelemetry = DeviceFingerprintService.getCachedLocation();

      // Don't carry a previous tenant's x-company-id into the new login.
      ApiClient.currentCompanyId = null;

      // ApiClient captures the httpOnly refresh cookie from this response into
      // secure storage (see ApiClient.refreshTokenFromSetCookie).
      final res = await _apiClient.post(
        AppConfig.loginEndpoint,
        data: {
          'email': email.trim(),
          'password': password,
          if (companyCode != null && companyCode.isNotEmpty) 'companyCode': companyCode.trim(),
          'deviceId': _deviceId,
          'sessionId': _sessionId,
          'tabSessionId': _sessionId,
          'deviceName': _deviceName ?? 'Mobile Device',
          'deviceType': 'Mobile App (Android)',
          'screenResolution': '1080x2400',
          'location': locationTelemetry,
          'website_hp_check': '',
          'platform': 'Android',
          'appVersion': AppConfig.appVersion,
          'deviceTelemetry': {
            ...sessionTelemetry,
            'deviceId': _deviceId,
            'location': locationTelemetry,
            'clientType': 'mobile_app',
            'clientVersion': AppConfig.appVersion,
            'channel': 'ENTERPRISE_MOBILE_ZERO_TRUST',
          },
        },
      );

      final data = res.data;
      String? extractedToken;
      Map<String, dynamic>? extractedUser;

      if (data is Map) {
        extractedToken = (data['token'] ??
                data['accessToken'] ??
                data['jwt'] ??
                data['data']?['token'] ??
                data['data']?['accessToken'])
            ?.toString();

        final rawUser = data['user'] ?? data['data']?['user'];
        if (rawUser is Map) {
          extractedUser = Map<String, dynamic>.from(rawUser);
        }
      }

      if (extractedToken != null && extractedToken.isNotEmpty) {
        _token = extractedToken;
        ApiClient.currentToken = _token;

        final prefs = await SharedPreferences.getInstance();
        // Clear previous tenant context (and any legacy plaintext secrets).
        for (final k in [
          'company_id',
          AppConstants.keyCompanyId,
          AppConstants.keyLegacyCompanyId,
          'bharatlytics_company_id',
          AppConstants.keyAuthToken,
          AppConstants.keyLegacyAuthToken,
          AppConstants.keyRefreshToken,
          AppConstants.keyUserContext,
        ]) {
          await prefs.remove(k);
        }

        try {
          await _secureStorage.saveToken(_token!);
          await _secureStorage.saveSessionType(AppConstants.sessionTypeUser);
          await _secureStorage.saveDeviceRefreshToken(null);
          await _secureStorage.saveCompanyId('');
        } catch (_) {}

        // Older servers may still return it in the body; current ones set the
        // cookie only (captured by ApiClient).
        final extractedRefresh = (data is Map ? (data['refreshToken'] ?? data['data']?['refreshToken']) : null)?.toString();
        if (extractedRefresh != null && extractedRefresh.isNotEmpty) {
          try {
            await _secureStorage.saveRefreshToken(extractedRefresh);
          } catch (_) {}
        }

        if (extractedUser != null) {
          _user = UserModel.fromJson(extractedUser);
          await prefs.setString(AppConstants.keyUserContext, jsonEncode(_user!.toJson()));
        }

        // Fetch fresh profile with company details from /api/auth/me
        await fetchProfile();

        await _setCompanyId(_user?.companyId);

        if (_user != null) {
          await prefs.setString(AppConstants.keyUserContext, jsonEncode(_user!.toJson()));
        }

        _startHeartbeat();

        // Start 30-minute continuous location tracking
        if (_user != null) {
          LocationTraceService().startTracking(
            user: _user!,
            token: _token!,
            deviceId: _deviceId,
          );
          NotificationService().initializeForUser(
            user: _user!,
            token: _token!,
            deviceId: _deviceId,
          );
        }

        _isLoading = false;
        notifyListeners();
        return true;
      } else {
        _errorMessage = data is Map ? (data['message'] ?? data['error'] ?? 'Invalid credentials') : 'Invalid credentials';
        _isLoading = false;
        notifyListeners();
        return false;
      }
    } on DioException catch (e) {
      _errorMessage = _extractDioError(e);
      _isLoading = false;
      notifyListeners();
      return false;
    } catch (e) {
      _errorMessage = 'Connection failed: ${e.toString()}';
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  String _extractDioError(DioException e) {
    if (e.response != null && e.response?.data != null) {
      final resData = e.response!.data;
      if (resData is Map) {
        return (resData['message'] ?? resData['error'] ?? 'Authentication failed (${e.response?.statusCode})').toString();
      }
      return 'Authentication failed (${e.response?.statusCode})';
    } else if (e.type == DioExceptionType.connectionTimeout || e.type == DioExceptionType.receiveTimeout) {
      return 'Connection timed out. Please verify server address and connectivity.';
    } else if (e.type == DioExceptionType.connectionError) {
      return 'Unable to connect to ${AppConfig.baseUrl}. Please verify your server host or network.';
    }
    return e.message ?? 'Network connection error occurred.';
  }

  Future<void> _handleSuccessfulSession({
    required String token,
    Map<String, dynamic>? userMap,
  }) async {
    _token = token;
    ApiClient.currentToken = token;
    try {
      await _secureStorage.saveToken(token);
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();

    if (userMap != null) {
      _user = UserModel.fromJson(userMap);
      await prefs.setString(AppConstants.keyUserContext, jsonEncode(_user!.toJson()));
    } else {
      await fetchProfile();
    }

    // Device/kiosk sessions previously never set the tenant header source.
    await _setCompanyId(_user?.companyId);

    if (_user != null) {
      await prefs.setString(AppConstants.keyUserContext, jsonEncode(_user!.toJson()));
    }

    _startHeartbeat();

    if (_user != null) {
      LocationTraceService().startTracking(
        user: _user!,
        token: _token!,
        deviceId: _deviceId,
      );
      NotificationService().initializeForUser(
        user: _user!,
        token: _token!,
        deviceId: _deviceId,
      );
    }
  }

  /// 1-Scan Login QR Authentication for Hardware Kiosks.
  /// Handles HTTP 409 session transfer conflict cleanly.
  Future<Map<String, dynamic>> loginWithKioskToken({
    required String kioskToken,
    bool forceTransfer = false,
    String deviceModel = 'Mobile Gate Kiosk Terminal',
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final sessionTelemetry = DeviceFingerprintService.collectSessionTelemetry();
      final locationTelemetry = DeviceFingerprintService.getCachedLocation();

      final res = await _apiClient.post(
        AppConfig.kioskQrLoginEndpoint,
        data: {
          'qrToken': kioskToken.trim(),
          'forceTransfer': forceTransfer,
          'hardwareFingerprint': _deviceId,
          'deviceUuid': _deviceId,
          'deviceModel': deviceModel,
          'website_hp_check': '',
          'deviceTelemetry': {
            ...sessionTelemetry,
            'location': locationTelemetry,
            'clientType': 'hardware_kiosk',
            'channel': 'DYNAMIC_KIOSK_QR',
          },
        },
      );

      final data = res.data;
      if (data is Map) {
        final token = (data['token'] ?? data['accessToken'])?.toString();
        final rawUser = data['user'];
        if (token != null && token.isNotEmpty) {
          await _persistDeviceSession(data);
          await _handleSuccessfulSession(
            token: token,
            userMap: rawUser is Map ? Map<String, dynamic>.from(rawUser) : null,
          );
          _sessionEndReason = null;
          _isLoading = false;
          notifyListeners();
          return {
            'success': true,
            'defaultRoute': _deviceDefaultRoute,
            'deviceName': data['deviceName'] ?? _user?.name ?? 'Kiosk Station',
          };
        }
      }

      _errorMessage = 'Invalid kiosk response format.';
      _isLoading = false;
      notifyListeners();
      return {'success': false, 'message': _errorMessage};
    } on DioException catch (e) {
      _isLoading = false;
      final resData = e.response?.data;
      if (e.response?.statusCode == 409 && resData is Map) {
        // Another phone currently holds this terminal session.
        if (resData['alreadyActive'] == true) {
          notifyListeners();
          return {
            'success': false,
            'alreadyActive': true,
            'message': resData['message'] ?? resData['error'] ?? 'Terminal is active on another device.',
            'activeDeviceIp': resData['activeDeviceIp'],
            'lastActiveSecondsAgo': resData['lastActiveSecondsAgo'],
            'deviceId': resData['deviceId'],
          };
        }
        // The terminal is bound to different hardware (trust-on-first-use).
        if (resData['fingerprintMismatch'] == true || resData['code'] == 'DEVICE_FINGERPRINT_MISMATCH') {
          notifyListeners();
          return {
            'success': false,
            'alreadyActive': true, // same remedy: explicit, confirmed transfer
            'fingerprintMismatch': true,
            'message': resData['message'] ?? resData['error'] ??
                'This terminal is registered to a different phone. Transfer it to this phone?',
            'deviceId': resData['deviceId'],
          };
        }
      }
      if (e.response?.statusCode == 401 && resData is Map && resData['code'] == 'QR_ROTATED') {
        _errorMessage = 'This QR was replaced by a newer one. Scan the current QR on the controller.';
        notifyListeners();
        return {'success': false, 'code': 'QR_ROTATED', 'message': _errorMessage};
      }

      final errorMsg = _extractDioError(e);
      _errorMessage = errorMsg;
      notifyListeners();
      return {'success': false, 'message': errorMsg};
    } catch (e) {
      _isLoading = false;
      _errorMessage = 'Connection failed: $e';
      notifyListeners();
      return {'success': false, 'message': _errorMessage};
    }
  }

  /// Authenticate device terminal via hardware credentials (deviceUsername / passcode)
  Future<Map<String, dynamic>> loginWithDeviceCredentials({
    required String deviceUsername,
    required String devicePassword,
    bool forceTransfer = false,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final res = await _apiClient.post(
        AppConfig.deviceLoginEndpoint,
        data: {
          'deviceUsername': deviceUsername.trim(),
          'devicePassword': devicePassword,
          'website_hp_check': '',
          'deviceType': 'Mobile Kiosk Station (Android)',
          // Confirmed takeover of a session that is live on another device.
          if (forceTransfer) 'forceTransfer': true,
        },
      );

      final data = res.data;
      if (data is Map) {
        final token = (data['token'] ?? data['accessToken'])?.toString();
        final rawUser = data['user'];
        if (token != null && token.isNotEmpty) {
          await _persistDeviceSession(data);
          await _handleSuccessfulSession(
            token: token,
            userMap: rawUser is Map ? Map<String, dynamic>.from(rawUser) : null,
          );
          _sessionEndReason = null;
          _isLoading = false;
          notifyListeners();
          return {
            'success': true,
            'defaultRoute': _deviceDefaultRoute,
            'deviceName': data['deviceName'] ?? _user?.name ?? 'Kiosk Station',
          };
        }
      }

      _errorMessage = 'Invalid device login response.';
      _isLoading = false;
      notifyListeners();
      return {'success': false, 'message': _errorMessage};
    } on DioException catch (e) {
      _isLoading = false;
      final resData = e.response?.data;
      // Terminal is live on another device — offer a confirmed transfer, same
      // remedy as the QR path.
      if (e.response?.statusCode == 409 && resData is Map &&
          (resData['alreadyActive'] == true || resData['code'] == 'DEVICE_SESSION_ACTIVE')) {
        notifyListeners();
        return {
          'success': false,
          'alreadyActive': true,
          'message': resData['message'] ?? resData['error'] ?? 'This terminal is active on another device.',
          'activeDeviceIp': resData['activeDeviceIp'],
          'lastActiveSecondsAgo': resData['lastActiveSecondsAgo'],
          'deviceId': resData['deviceId'],
        };
      }
      final errorMsg = _extractDioError(e);
      _errorMessage = errorMsg;
      notifyListeners();
      return {'success': false, 'message': errorMsg};
    } catch (e) {
      _isLoading = false;
      _errorMessage = 'Connection failed: $e';
      notifyListeners();
      return {'success': false, 'message': _errorMessage};
    }
  }

  Future<void> fetchProfile() async {
    try {
      final res = await _apiClient.get(AppConfig.userProfileEndpoint);
      final data = res.data;
      if (data is Map) {
        final rawUser = data['user'] ?? data['data']?['user'] ?? data['data'];
        if (rawUser is Map<String, dynamic>) {
          _user = UserModel.fromJson(rawUser);
        } else if (rawUser is Map) {
          _user = UserModel.fromJson(Map<String, dynamic>.from(rawUser));
        }

        final prefs = await SharedPreferences.getInstance();
        await _setCompanyId(_user?.companyId);
        if (_user != null) {
          await prefs.setString(AppConstants.keyUserContext, jsonEncode(_user!.toJson()));
          LocationTraceService().updateUser(_user!, token: _token);
        }
        notifyListeners();
      }
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) {
        // ApiClient already attempted a device refresh and, if the session is
        // truly over, published sessionInvalidated → _onSessionInvalidated.
        // Don't sign out here: when the refresh endpoint was unreachable the
        // ApiClient deliberately keeps the session, and a dead session is
        // already reported via sessionInvalidated.
        debugPrint('[AuthProvider] Profile fetch 401 — session handled by ApiClient.');
      } else {
        debugPrint('[AuthProvider] Profile sync notice (non-fatal offline/network): ${e.message}');
      }
    } catch (e) {
      debugPrint('[AuthProvider] Failed to fetch profile: $e');
    }
  }

  Future<void> logout() async {
    _stopHeartbeat();
    LocationTraceService().stopTracking();

    // Unregister the push token BEFORE the access token is cleared, otherwise the
    // server can't authenticate the unregister call and stale tokens linger.
    try {
      await NotificationService().unregisterPushToken();
    } catch (_) {}
    NotificationService().disposeService();

    // Revoke the server session + refresh token while we still hold a valid access
    // token. /api/auth/logout clears the refresh-token family server-side; the
    // heartbeat 'status' field was never read by the server, so it is not a logout.
    try {
      if (_token != null) {
        // /logout revokes the refresh family from the cookie only.
        final refresh = await _secureStorage.getRefreshToken();
        await _apiClient.post(
          AppConfig.logoutEndpoint,
          data: {
            'userId': _user?.id,
            'sessionId': _sessionId,
            'deviceId': _deviceId,
          },
          options: Options(headers: ApiClient.refreshCookieHeader(refresh)),
        );
      }
    } catch (_) {}

    _token = null;
    ApiClient.currentToken = null;
    ApiClient.currentCompanyId = null;
    _user = null;
    _deviceDefaultRoute = null;
    _deviceName = null;
    _deviceIdentifier = null;

    notifySessionPurge();
    await OfflineEmployeeService().clearAll();

    final prefs = await SharedPreferences.getInstance();
    final allKeys = prefs.getKeys().toList();
    for (final k in allKeys) {
      if (k.startsWith('bharatlytics_') || k.startsWith('offline_') || [
        'auth_token', AppConstants.keyAuthToken, AppConstants.keyLegacyAuthToken,
        'company_id', AppConstants.keyCompanyId, AppConstants.keyLegacyCompanyId,
        AppConstants.keyUserContext, AppConstants.keyRefreshToken, _kDeviceDefaultRoute, _kDeviceName,
        _kDeviceIdentifier,
      ].contains(k)) {
        await prefs.remove(k);
      }
    }
    await _secureStorage.clearSession();

    notifyListeners();
  }
}


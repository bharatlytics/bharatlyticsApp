class AppConstants {
  static const String appName = 'Bharatlytics';
  static const String appTagline = 'Enterprise Smart Factory & Workforce OS';
  static const String appSubBadge = 'AI-POWERED INDUSTRIAL PLATFORM';
  static const String appVersion = '1.1.2';

  // API Endpoints
  static const String defaultBaseUrl = 'https://app.bharatlytics.com/blgroup';
  static const String loginEndpoint = '/api/auth/login';
  static const String deviceLoginEndpoint = '/api/auth/device-login';
  static const String kioskQrLoginEndpoint = '/api/auth/kiosk-qr-login';
  static const String resetRequestEndpoint = '/api/auth/request-password-reset';
  static const String resetExecuteEndpoint = '/api/auth/reset-password';
  static const String userProfileEndpoint = '/api/auth/me';

  // Storage Keys
  static const String keyAuthToken = 'bharatlytics_jwt_token';
  static const String keyLegacyAuthToken = 'auth_token';
  static const String keyRefreshToken = 'bharatlytics_refresh_token';
  static const String keyUserContext = 'bharatlytics_user_context';
  static const String keyCompanyId = 'bharatlytics_company_id';
  static const String keyLegacyCompanyId = 'company_id';
  static const String keyCustomServerUrl = 'bharatlytics_custom_server_url';
  static const String keyBiometricEnabled = 'bharatlytics_biometric_enabled';
  static const String keyLocationTraceLogs = 'bharatlytics_location_trace_logs';
  static const String keyPendingLocationTraces = 'bharatlytics_pending_location_traces';
  static const String keyLastLocationTraceTime = 'bharatlytics_last_location_trace_time';
  static const String keyPushDeviceToken = 'bharatlytics_push_device_token';
  static const String keyDeviceId = 'bl_device_id';
  static const String keySessionId = 'bl_session_id';
  /// Device-session landing route & name (non-secret, SharedPreferences).
  static const String keyDeviceDefaultRoute = 'bl_device_default_route';
  static const String keyDeviceName = 'bl_device_name';

  // Secure-storage keys (flutter_secure_storage — never SharedPreferences).
  static const String secureKeyAccessToken = 'bl_secure_access_token';
  static const String secureKeyRefreshToken = 'bl_secure_refresh_token';
  static const String secureKeyDeviceRefreshToken = 'bl_secure_device_refresh_token';
  static const String secureKeyCompanyId = 'bl_secure_company_id';
  /// 'user' | 'device' — decides which refresh endpoint is valid.
  static const String secureKeySessionType = 'bl_secure_session_type';
  static const String sessionTypeUser = 'user';
  static const String sessionTypeDevice = 'device';

  // Security Policy
  static const int maxFailedAttempts = 5;
  static const int defaultLockoutSeconds = 60;
}

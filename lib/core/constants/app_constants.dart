class AppConstants {
  static const String appName = 'Bharatlytics';
  static const String appTagline = 'Enterprise Smart Factory & Workforce OS';
  static const String appSubBadge = 'AI-POWERED INDUSTRIAL PLATFORM';
  static const String appVersion = '1.0.0';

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
  static const String keyRefreshToken = 'bharatlytics_refresh_token';
  static const String keyUserContext = 'bharatlytics_user_context';
  static const String keyCompanyId = 'bharatlytics_company_id';
  static const String keyCustomServerUrl = 'bharatlytics_custom_server_url';
  static const String keyBiometricEnabled = 'bharatlytics_biometric_enabled';

  // Security Policy
  static const int maxFailedAttempts = 5;
  static const int defaultLockoutSeconds = 60;
}

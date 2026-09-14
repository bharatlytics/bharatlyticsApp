class AppConfig {
  static const String appName = 'Bharatlytics Mobile';
  static const String appVersion = '1.0.0';

  // Default API server base URL
  static String defaultBaseUrl = 'https://app.bharatlytics.com/blgroup';
  static String localDevBaseUrl = 'http://10.0.2.2:5000/blgroup'; // For Android emulator local dev

  // Active base URL
  static String baseUrl = defaultBaseUrl;

  // Endpoint paths
  static const String loginEndpoint = '/api/auth/login';
  static const String userProfileEndpoint = '/api/auth/me';
  static const String companiesEndpoint = '/api/admin/companies';
  
  // Devices & Edge Fleet
  static const String devicesEndpoint = '/api/tenant/devices';
  static const String deviceUptimeEndpoint = '/api/tenant/devices/{id}/uptime-timeline';
  static const String edgeNodesEndpoint = '/api/admin/edge-nodes';

  // VMS (Visitor Management)
  static const String visitorsEndpoint = '/api/vms/visitors';
  static const String vmsCheckInEndpoint = '/api/vms/visitors/checkin';
  static const String vmsCheckOutEndpoint = '/api/vms/visitors/checkout';
  static const String vmsOverstayEndpoint = '/api/vms/overstay-alerts';

  // Smart CCTV & Security Alerts
  static const String alertsEndpoint = '/api/cctv/alerts';
  static const String acknowledgeAlertEndpoint = '/api/cctv/alerts/{id}/acknowledge';

  // HRMS & Attendance
  static const String attendanceEndpoint = '/api/hrms/attendance';
  static const String clockInEndpoint = '/api/hrms/attendance/clockin';

  // AI Nexus
  static const String nexusChatEndpoint = '/api/ai/chat';

  // WebSocket URL calculation
  static String get wsUrl {
    final uri = Uri.parse(baseUrl);
    final scheme = uri.scheme == 'https' ? 'wss' : 'ws';
    return '$scheme://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}${uri.path}/ws';
  }
}

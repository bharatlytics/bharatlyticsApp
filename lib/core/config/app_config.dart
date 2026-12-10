class AppConfig {
  static const String appName = 'Bharatlytics Mobile';
  static const String appVersion = '1.0.0';

  // Production Platform Base URL
  static const String baseUrl = 'https://app.bharatlytics.com/blgroup';

  // Endpoint paths
  static const String loginEndpoint = '/api/auth/login';
  static const String deviceLoginEndpoint = '/api/auth/device-login';
  static const String kioskQrLoginEndpoint = '/api/auth/kiosk-qr-login';
  static const String userProfileEndpoint = '/api/auth/me';
  static const String logoutEndpoint = '/api/auth/logout';
  static const String refreshEndpoint = '/api/auth/refresh';
  static const String deviceRefreshEndpoint = '/api/auth/device-refresh';
  static const String updateProfileEndpoint = '/api/auth/profile';
  static const String changePasswordEndpoint = '/api/auth/change-password';
  
  // HRMS & Employees Directory
  static const String employeesEndpoint = '/api/employees';
  
  // Devices & Edge Fleet
  static const String devicesEndpoint = '/api/tenant/devices';
  static const String deviceUptimeEndpoint = '/api/tenant/devices/{id}/uptime-timeline';
  static const String edgeNodesEndpoint = '/api/admin/edge-nodes';

  // VMS (Visitor Management System)
  static const String vmsVisitsEndpoint = '/api/modules/vms/visits';
  static const String vmsVisitsStatsEndpoint = '/api/modules/vms/visits/stats';
  static const String vmsApprovalsEndpoint = '/api/modules/vms/visits/my-approvals';
  static const String vmsVisitorsEndpoint = '/api/modules/vms/visitors';
  static const String vmsVisitorLookupEndpoint = '/api/modules/vms/visitors/lookup';
  static const String vmsOrgSuggestionsEndpoint = '/api/modules/vms/visitors/organizations/suggestions';
  static const String visitorsEndpoint = '/api/modules/vms/visitors';
  static const String vmsScanPassEndpoint = '/api/modules/vms/visitors/scan-pass';
  static const String vmsGateArrivalEndpoint = '/api/modules/vms/visits/gate-arrival';
  static const String frIdentifyEndpoint = '/api/face-recognition/identify';
  static const String frHealthEndpoint = '/api/face-recognition/health';
  static const String vmsAnalyticsEndpoint = '/api/modules/vms/reports/analytics';
  static const String vmsSettingsEndpoint = '/api/modules/vms/settings';

  // Smart CCTV & Security Alerts
  static const String alertsEndpoint = '/api/modules/people-tracking/alerts';
  static const String acknowledgeAlertEndpoint = '/api/modules/people-tracking/alerts/{id}/ack';

  // People Tracking & CCTV (append `lite=1` to skip heavy base64 frames)
  static const String ptCamerasEndpoint = '/api/modules/people-tracking/cameras';
  static const String ptCameraStatsEndpoint = '/api/modules/people-tracking/cameras/stats';
  static const String ptCameraByIdEndpoint = '/api/modules/people-tracking/cameras/{id}';
  static const String ptCameraFrameEndpoint = '/api/modules/people-tracking/cameras/{id}/frame';
  static const String ptCameraDowntimeEndpoint = '/api/modules/people-tracking/cameras/{id}/downtime';
  static const String ptEventsEndpoint = '/api/modules/people-tracking/events';
  static const String ptEventFrameEndpoint = '/api/modules/people-tracking/events/{id}/frame';
  static const String ptMovementReportEndpoint = '/api/modules/people-tracking/reports/employee-fr';
  static const String ptZonesEndpoint = '/api/modules/people-tracking/zones';
  static const String ptTrajectoryEndpoint = '/api/modules/people-tracking/zones/trajectory';

  // HRMS & Attendance
  static const String clockInEndpoint = '/api/modules/hrms/attendance/punch';
  static const String hrmsOverviewEndpoint = '/api/modules/hrms/dashboard/overview';
  static const String hrmsPunchEndpoint = '/api/modules/hrms/attendance/punch';
  static const String hrmsMusterEndpoint = '/api/modules/hrms/attendance/muster';
  static const String hrmsRegularizeEndpoint = '/api/modules/hrms/attendance/regularize';
  static const String hrmsRegularizationsEndpoint = '/api/modules/hrms/attendance/regularizations';
  static const String hrmsLeaveBalancesEndpoint = '/api/modules/hrms/leaves/balances';
  static const String hrmsLeaveApplyEndpoint = '/api/modules/hrms/leaves/apply';
  static const String hrmsLeaveRequestsEndpoint = '/api/modules/hrms/leaves/requests';
  static const String hrmsLeaveTypesEndpoint = '/api/modules/hrms/leaves/types';
  /// PATCH ${hrmsLeaveRequestsEndpoint}/:id/action — APPROVE | REJECT | APPROVE_CANCELLATION | REJECT_CANCELLATION
  static String hrmsLeaveActionEndpoint(String id) => '$hrmsLeaveRequestsEndpoint/$id/action';
  static String hrmsLeaveCancelEndpoint(String id) => '$hrmsLeaveRequestsEndpoint/$id/cancel';
  static const String hrmsMyPayslipEndpoint = '/api/modules/hrms/payroll/my-payslip';
  static const String hrmsPayrollSummaryEndpoint = '/api/modules/hrms/payroll/summary';

  // Telemetry & Continuous Location Trace. The server has no dedicated
  // location-trace route; location breadcrumbs are ingested by the heartbeat.
  static const String authHeartbeatEndpoint = '/api/auth/heartbeat';
  static const String deviceHeartbeatEndpoint = '/api/tenant/devices/heartbeat';
  // Push Notifications & Alerts
  static const String registerPushTokenEndpoint = '/api/notifications/register-device-token';
  static const String userNotificationsEndpoint = '/api/notifications';

  // AI Nexus
  static const String nexusChatEndpoint = '/api/ai/chat';

  // WebSocket URL calculation
  static String get wsUrl {
    final uri = Uri.parse(baseUrl);
    final scheme = uri.scheme == 'https' ? 'wss' : 'ws';
    return '$scheme://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}${uri.path}/ws';
  }

  /// WebSocket URL with auth token query parameter
  static String getWsUrlWithToken(String token) {
    final base = wsUrl;
    final sep = base.contains('?') ? '&' : '?';
    return '$base${sep}token=${Uri.encodeComponent(token)}';
  }

  /// WebSocket auth via `Sec-WebSocket-Protocol: auth.<token>` (supported by
  /// server/middleware/security.js verifyWebSocketToken). Keeps the JWT out of
  /// the URL, so it does not land in proxy/access logs.
  static List<String> wsAuthProtocols(String token) => ['auth.$token'];
}

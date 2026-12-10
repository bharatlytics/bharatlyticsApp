import 'package:flutter_test/flutter_test.dart';
import 'package:bharatlytics_mobile/core/config/app_config.dart';
import 'package:bharatlytics_mobile/models/user_model.dart';

void main() {
  group('VMS & Kiosk Endpoints Configuration Test', () {
    test('Verified device authentication endpoints are configured correctly', () {
      expect(AppConfig.deviceLoginEndpoint, equals('/api/auth/device-login'));
      expect(AppConfig.kioskQrLoginEndpoint, equals('/api/auth/kiosk-qr-login'));
    });

    test('Verified VMS pass scanner and gate arrival endpoints are configured', () {
      expect(AppConfig.vmsScanPassEndpoint, equals('/api/modules/vms/visitors/scan-pass'));
      expect(AppConfig.vmsGateArrivalEndpoint, equals('/api/modules/vms/visits/gate-arrival'));
      expect(AppConfig.vmsVisitsEndpoint, equals('/api/modules/vms/visits'));
      expect(AppConfig.vmsVisitorsEndpoint, equals('/api/modules/vms/visitors'));
    });
  });

  group('Kiosk Device Identity & RBAC Classification', () {
    test('UserModel marks device_kiosk as isDevice: true', () {
      final user = UserModel.fromJson({
        'id': 'dev_edge_358',
        'email': 'hsgate01@device.local',
        'name': 'HS Entry Gate (Kiosk)',
        'roles': ['device_kiosk'],
        'allowedModules': ['vms'],
        'allowedSubModules': ['vms-kiosk', 'vms-visitors'],
        'defaultRoute': '/vms/kiosk',
        'isDevice': true,
        'companyId': 'comp_hbs_01',
        'companyName': 'HUBER+SUHNER',
      });

      expect(user.isDevice, isTrue);
      expect(user.role, equals('device_kiosk'));
      expect(user.companyName, equals('HUBER+SUHNER'));
    });

    test('Kiosk QR URL parsing extracts token correctly', () {
      const url = 'https://app.bharatlytics.com/blgroup/login?kioskToken=DEV-EDGE-358';
      final uri = Uri.parse(url);
      expect(uri.queryParameters['kioskToken'], equals('DEV-EDGE-358'));

      const jwtToken = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.test';
      const encodedUrl = 'https://app.bharatlytics.com/blgroup/login?kioskToken=$jwtToken';
      final uri2 = Uri.parse(encodedUrl);
      expect(uri2.queryParameters['kioskToken'], equals(jwtToken));
    });
  });
}

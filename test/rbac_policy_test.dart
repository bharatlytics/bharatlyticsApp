import 'package:flutter_test/flutter_test.dart';
import 'package:bharatlytics_mobile/core/security/permissions.dart';
import 'package:bharatlytics_mobile/core/security/rbac_policy.dart';
import 'package:bharatlytics_mobile/models/user_model.dart';
import 'package:bharatlytics_mobile/models/vms_visit_model.dart';

// Grants as the server sends them (server/modules/vms/permissions.js presets).
const memberVms = [
  'vms.visits:view', 'vms.visits:create', 'vms.visits:edit', 'vms.visits:approve',
  'vms.visitors:view', 'vms.visitors:create', 'vms.visitors:edit',
  'vms.invites:view', 'vms.invites:create', 'vms.hosts:view', 'vms.settings:view',
  'core.ai_assistant:view',
];
const gateStaff = [...memberVms, 'vms.gate:manage', 'vms.watchlist:view', 'vms.watchlist:manage'];

RbacPolicy policy({
  List<String> roles = const ['employee'],
  List<String>? grants,
  List<String> modules = const ['vms'],
  bool isDevice = false,
  String id = 'u1',
  String email = 'me@example.test',
}) {
  final json = <String, dynamic>{
    'id': id,
    'email': email,
    'name': 'Test',
    'role': roles.first,
    'roles': roles,
    'allowedModules': modules,
    'isDevice': isDevice,
    if (grants != null) 'grants': grants,
  };
  return RbacPolicy(UserModel.fromJson(json));
}

VmsVisitModel visit({String status = 'scheduled', String? hostId, String? hostEmail}) => VmsVisitModel.fromJson({
      '_id': 'v1',
      'visitorName': 'Guest',
      'visitorMobile': '9800000000',
      'organization': '',
      'visitorCategory': '',
      'purpose': 'Meeting',
      'hostEmployeeName': 'Host',
      'hostEmployeeId': hostId,
      'hostEmail': hostEmail,
      'status': status,
    });

void main() {
  group('permission matching (same rules as the server)', () {
    test('exact keys and wildcards', () {
      expect(grantCovers('vms.visits:approve', 'vms.visits:approve'), isTrue);
      expect(grantCovers('vms.visits:*', 'vms.visits:approve'), isTrue);
      expect(grantCovers('vms.*:view', 'vms.visitors:view'), isTrue);
      expect(grantCovers('*', 'hrms.leave:approve'), isTrue);
      expect(grantCovers('vms.*:view', 'vms.visits:edit'), isFalse);
      expect(grantCovers('vms.visits:approve', 'hrms.visits:approve'), isFalse);
    });

    test('malformed grants or keys never match', () {
      expect(grantCovers('vms.visits', 'vms.visits:view'), isFalse);
      expect(grantCovers('VMS.visits:view', 'vms.visits:view'), isFalse);
      expect(grantCovers('vms.visits:view', 'not a key'), isFalse);
      expect(grantsCover(const [], 'vms.visits:view'), isFalse);
    });
  });

  group('VMS actions follow grants', () {
    test('a host employee cannot check visitors in or out, but can approve their own visit', () {
      final p = policy(grants: memberVms);
      final mine = visit(hostId: 'u1');
      final other = visit(hostId: 'someone-else');
      expect(p.canCheckIn(mine), isFalse);
      expect(p.canCheckOut(mine), isFalse);
      expect(p.canScanGatePass, isFalse);
      expect(p.canApprove(mine), isTrue);
      expect(p.canApprove(other), isFalse);
      expect(p.canExtend(mine), isTrue); // vms.visits:edit + host
      expect(p.canExtend(other), isFalse);
      expect(p.canViewAllVisits, isFalse);
      expect(p.canManageWatchlist, isFalse);
      expect(p.canEditVmsSettings, isFalse);
    });

    test('gate staff (any role name) can run the gate and manage the watchlist', () {
      final p = policy(roles: const ['custom_front_desk'], grants: gateStaff);
      final v = visit(hostId: 'someone-else');
      expect(p.canCheckIn(v), isTrue);
      expect(p.canCheckOut(v), isTrue);
      expect(p.canScanGatePass, isTrue);
      expect(p.canExtend(v), isTrue);
      expect(p.canViewAllVisits, isTrue);
      expect(p.canManageWatchlist, isTrue);
      expect(p.canEditVmsSettings, isFalse);
      expect(p.canLaunchKioskMode, isFalse);
    });

    test('a role name alone grants nothing when the server sent grants', () {
      final p = policy(roles: const ['security_guard'], grants: memberVms);
      expect(p.canCheckIn(visit()), isFalse);
      expect(p.canManageWatchlist, isFalse);
    });

    test('company admins hold everything', () {
      final p = policy(roles: const ['company_super_admin'], grants: const ['*']);
      expect(p.canCheckIn(visit()), isTrue);
      expect(p.canEditVmsSettings, isTrue);
      expect(p.canLaunchKioskMode, isTrue);
      expect(p.canManageCameras, isTrue);
      expect(p.canManageEmployees, isTrue);
    });

    test('a kiosk device runs the gate but never manages settings or employees', () {
      final p = policy(
        roles: const ['device_kiosk'],
        isDevice: true,
        grants: const ['vms.visits:view', 'vms.visits:create', 'vms.visits:edit', 'vms.gate:manage', 'vms.visitors:create', 'core.employees:view'],
      );
      expect(p.canCheckIn(visit()), isTrue);
      expect(p.canViewAllVisits, isTrue);
      expect(p.canEditVmsSettings, isFalse);
      expect(p.canLaunchKioskMode, isFalse);
      expect(p.canManageEmployees, isFalse);
    });

    test('no VMS module means no VMS actions, whatever the grants', () {
      final p = policy(grants: gateStaff, modules: const ['hrms']);
      expect(p.hasVmsModule, isFalse);
      expect(p.canCheckIn(visit()), isFalse);
    });
  });

  group('other apps', () {
    test('camera set-up needs people-tracking.cameras:manage and the exact module id', () {
      expect(policy(modules: const ['people-tracking'], grants: const ['people-tracking.cameras:manage']).canManageCameras, isTrue);
      expect(policy(modules: const ['people-tracking'], grants: const ['people-tracking.cameras:view']).canManageCameras, isFalse);
      expect(policy(modules: const ['cctv'], grants: const ['people-tracking.*:*']).hasPeopleTrackingModule, isFalse);
    });

    test('employee management follows core.employees grants', () {
      expect(policy(roles: const ['hr_clerk'], grants: const ['core.employees:edit']).canManageEmployees, isTrue);
      expect(policy(roles: const ['hr_admin'], grants: const ['core.employees:view']).canManageEmployees, isFalse);
      expect(policy(roles: const ['hr_clerk'], grants: const ['core.employees:delete']).canDeleteEmployees, isTrue);
    });
  });

  group('profiles without grants (older server or cached profile)', () {
    test('fall back to role names', () {
      final guard = policy(roles: const ['security_guard']);
      expect(guard.hasGrants, isFalse);
      expect(guard.canCheckIn(visit()), isTrue);
      expect(guard.canManageWatchlist, isTrue);
      final host = policy(roles: const ['employee']);
      expect(host.canCheckIn(visit(hostId: 'u1')), isFalse);
    });

    test('grants survive the profile cache (toJson / fromJson)', () {
      final u = UserModel.fromJson({'id': 'u1', 'email': 'a@b.c', 'name': 'A', 'role': 'employee', 'roles': ['employee'], 'grants': gateStaff});
      final again = UserModel.fromJson(u.toJson());
      expect(again.grants, equals(gateStaff));
    });
  });
}

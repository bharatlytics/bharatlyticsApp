import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bharatlytics_mobile/models/hrms_models.dart';

// test/fixtures/hrms_self_profile_old.json is a real /api/modules/hrms/dashboard/overview
// selfProfile (dumped from server/test/hrms-mobile-overview.test.js).
void main() {
  test('an older server reply (hours as text) still loads', () {
    final json = jsonDecode(File('test/fixtures/hrms_self_profile_old.json').readAsStringSync()) as Map<String, dynamic>;
    final p = HrmsSelfProfile.fromJson(json);
    expect(p.employeeId, '138');
    expect(p.dailyStrip.any((d) => d.totalHours > 0), true);
  });

  test('the home screen model reads what the server sends', () {
    final json = jsonDecode(File('test/fixtures/hrms_self_profile.json').readAsStringSync()) as Map<String, dynamic>;
    final p = HrmsSelfProfile.fromJson(json);
    expect(p.employeeId, '138');
    expect(p.employeeName, 'Pawan Test');
    expect(p.isClockedIn, false);
    expect(p.todayFirstIn, isNotNull);
    expect(p.todayLastOut, isNotNull);
    expect(p.monthPresentDays, 1);
    expect(p.monthTotalHours, 0.5);
    expect(p.todayPunches.length, 3);
    expect(p.leaveQuotas['CL'], 12);
    expect(p.totalLeaveDaysAvailable, 44);
  });
}

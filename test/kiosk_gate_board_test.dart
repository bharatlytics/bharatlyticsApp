import 'package:flutter_test/flutter_test.dart';
import 'package:bharatlytics_mobile/features/vms/presentation/widgets/kiosk_gate_board.dart';
import 'package:bharatlytics_mobile/models/vms_visit_model.dart';

VmsVisitModel _v(String id, String status, {String name = 'Guest', String mobile = '9876543210', DateTime? expected}) =>
    VmsVisitModel(
      id: id,
      visitorName: name,
      visitorMobile: mobile,
      organization: '',
      visitorCategory: '',
      purpose: '',
      hostEmployeeName: 'Host',
      status: status,
      expectedArrival: expected,
    );

void main() {
  test('groups today by gate status and drops other days / finished visits', () {
    final now = DateTime.now();
    final g = groupGateVisits([
      _v('1', 'pending_approval'),
      _v('2', 'approved', expected: now),
      _v('3', 'scheduled', expected: now.add(const Duration(days: 2))),
      _v('4', 'checked_in'),
      _v('5', 'rejected'),
      _v('6', 'checked_out'),
    ]);
    expect(g[GateGroup.waiting]!.map((v) => v.id), ['1']);
    expect(g[GateGroup.approved]!.map((v) => v.id), ['2']);
    expect(g[GateGroup.inside]!.map((v) => v.id), ['4']);
    expect(g[GateGroup.declined]!.map((v) => v.id), ['5']);
  });

  test('search matches name or mobile digits', () {
    final list = [_v('1', 'approved', name: 'Ravi Kumar', mobile: '+91 98111 22333'), _v('2', 'approved', name: 'Asha')];
    expect(groupGateVisits(list, query: 'ravi')[GateGroup.approved]!.length, 1);
    expect(groupGateVisits(list, query: '22333')[GateGroup.approved]!.single.id, '1');
  });
}

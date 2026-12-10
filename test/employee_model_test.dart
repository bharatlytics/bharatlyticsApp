import 'package:bharatlytics_mobile/models/employee_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('server department/manager win over stale legacy copies', () {
    final e = EmployeeModel.fromJson({
      '_id': '0123456789abcdef01234567',
      'employeeName': 'Asha',
      'department': 'Manufacturing Ops',
      'employeeDepartment': 'HR', // stale copy from an older app build
      'reportingManagerId': null,
      'reportingManagerName': '',
      'reportingStructure': 'Lead: Old Boss', // stale copy
    });
    expect(e.department, 'Manufacturing Ops');
    expect(e.reportingStructure, 'Direct Report to Top');
  });

  test('removing a name-only manager sends a clear', () {
    final before = EmployeeModel.fromJson({
      '_id': '0123456789abcdef01234567',
      'employeeName': 'Asha',
      'department': 'HR',
      'reportingManagerName': 'Abhishek Kumar', // no id on legacy record
    });
    final after = before.copyWith(department: 'Manufacturing Ops');
    final cleared = EmployeeModel(
      id: after.id,
      name: after.name,
      employeeCode: after.employeeCode,
      designation: after.designation,
      department: after.department,
      email: after.email,
      phone: after.phone,
      reportingStructure: 'Direct Report to Top',
      employmentType: after.employmentType,
      status: after.status,
      plantFacility: after.plantFacility,
    );
    final body = cleared.toUpdateJson(before);
    expect(body['department'], 'Manufacturing Ops');
    expect(body['employeeDepartment'], 'Manufacturing Ops');
    expect(body.containsKey('reportingManagerId'), isTrue);
    expect(body['reportingManagerId'], isNull);
    expect(before.toUpdateJson(before), isEmpty);
  });
}

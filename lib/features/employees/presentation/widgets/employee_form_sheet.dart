import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../models/employee_model.dart';
import '../../../../providers/employee_provider.dart';
import 'employee_biometric_capture_sheet.dart';

class EmployeeFormSheet extends StatefulWidget {
  final EmployeeModel? initialEmployee;

  const EmployeeFormSheet({super.key, this.initialEmployee});

  static Future<void> show(BuildContext context, {EmployeeModel? employee}) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => EmployeeFormSheet(initialEmployee: employee),
    );
  }

  @override
  State<EmployeeFormSheet> createState() => _EmployeeFormSheetState();
}

class _EmployeeFormSheetState extends State<EmployeeFormSheet> {
  final _formKey = GlobalKey<FormState>();

  late TextEditingController _nameController;
  late TextEditingController _codeController;
  late TextEditingController _designationController;
  late TextEditingController _departmentController;
  late TextEditingController _reportingController;
  late TextEditingController _emailController;
  late TextEditingController _phoneController;
  late TextEditingController _userAccountController;
  late TextEditingController _plantController;

  String _employmentType = 'Permanent';
  String _initialEmploymentType = 'Permanent';
  bool _isBiometricVerified = false;
  String _status = 'active';
  String? _selectedManagerName;
  String? _selectedManagerId;
  bool _isSubmitting = false;
  bool _isRecalculating = false;
  String? _serverError;
  String? _codeConflictWarning;

  final List<String> _departments = [];

  @override
  void initState() {
    super.initState();
    final e = widget.initialEmployee;
    final provider = context.read<EmployeeProvider>();
    final defaultDesig = provider.availableDesignations.isNotEmpty ? provider.availableDesignations.first : '';
    final defaultPlant = provider.availablePlants.isNotEmpty ? provider.availablePlants.first : '';

    _nameController = TextEditingController(text: e?.name ?? '');
    _codeController = TextEditingController(text: e?.employeeCode ?? '');
    _designationController = TextEditingController(text: e?.designation.isNotEmpty == true ? e!.designation : defaultDesig);

    // Initialize departments dynamically from provider master
    final masterDepts = provider.availableDepartments.where((d) => d.trim().isNotEmpty && d != 'All').toList();
    if (masterDepts.isNotEmpty) {
      _departments.addAll(masterDepts);
    } else {
      _departments.addAll([
        'General Administration',
        'Operations',
        'Human Resources',
        'Finance & Accounts',
        'Information Technology',
      ]);
    }

    final initialDept = (e?.department ?? (_departments.isNotEmpty ? _departments.first : 'General Administration')).trim();
    if (initialDept.isNotEmpty && !_departments.contains(initialDept)) {
      _departments.insert(0, initialDept);
    }
    _departmentController = TextEditingController(text: initialDept.isNotEmpty ? initialDept : (_departments.isNotEmpty ? _departments.first : 'General Administration'));

    // Work location / Facility defaults to Master
    final initialPlant = (e?.plantFacility ?? '').trim();
    _plantController = TextEditingController(
      text: initialPlant.isNotEmpty ? initialPlant : defaultPlant,
    );

    // Resolve any raw numeric IDs (like '3') to actual manager name in org
    final allEmps = provider.allEmployees;
    final initialReporting = e != null ? e.resolveManagerName(allEmps) : 'Direct Report to Top';
    _reportingController = TextEditingController(text: initialReporting);
    _selectedManagerName = e?.reportingManagerName ??
        (initialReporting.startsWith('Lead: ') ? initialReporting.replaceFirst('Lead: ', '').trim() : null);
    _selectedManagerId = e?.reportingManagerId;

    _emailController = TextEditingController(text: e?.email ?? '');
    _phoneController = TextEditingController(text: e?.phone ?? '');
    _userAccountController = TextEditingController(text: e?.userAccountEmail ?? '');

    final rawType = (e?.employmentType ?? 'Permanent').trim();
    if (rawType.toLowerCase().contains('contract') ||
        rawType.toLowerCase().contains('temp') ||
        rawType.toLowerCase().contains('third') ||
        rawType.toLowerCase().contains('agency') ||
        rawType.toLowerCase().contains('trainee')) {
      _employmentType = 'Contract';
    } else {
      _employmentType = 'Permanent';
    }
    _initialEmploymentType = _employmentType;

    // Step 1: Initial creation is WITHOUT biometrics. Editing preserves existing status.
    _isBiometricVerified = e?.isBiometricVerified ?? false;
    _status = e?.status ?? 'active';

    _codeController.addListener(_checkBadgeCollision);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        provider.fetchPlantsMaster().then((_) {
          if (mounted && _plantController.text.trim().isEmpty && provider.availablePlants.isNotEmpty) {
            setState(() {
              _plantController.text = provider.availablePlants.first;
            });
          }
        });
        provider.fetchDepartmentsMaster().then((_) {
          if (mounted) {
            final freshDepts = provider.availableDepartments.where((d) => d.trim().isNotEmpty && d != 'All').toList();
            setState(() {
              for (final d in freshDepts) {
                if (!_departments.contains(d)) _departments.add(d);
              }
            });
          }
        });
      }
    });
  }

  void _checkBadgeCollision() {
    final code = _codeController.text.trim();
    if (code.isEmpty) {
      if (_codeConflictWarning != null) setState(() => _codeConflictWarning = null);
      return;
    }
    final allEmps = context.read<EmployeeProvider>().allEmployees;
    final conflict = allEmps.where((emp) {
      if (widget.initialEmployee != null && emp.id == widget.initialEmployee!.id) {
        return false;
      }
      return emp.employeeCode.trim().toLowerCase() == code.toLowerCase();
    }).firstOrNull;

    final warning = conflict != null ? 'Badge #$code is already assigned to ${conflict.name}' : null;

    if (warning != _codeConflictWarning) {
      setState(() => _codeConflictWarning = warning);
    }
  }

  void _autoGenerateNextCode() {
    final allEmps = context.read<EmployeeProvider>().allEmployees;
    int maxNumeric = 0;
    for (final emp in allEmps) {
      final digits = emp.employeeCode.replaceAll(RegExp(r'[^0-9]'), '');
      final parsed = int.tryParse(digits);
      if (parsed != null && parsed > maxNumeric && parsed < 999999) {
        maxNumeric = parsed;
      }
    }
    final nextCode = maxNumeric > 0
        ? (maxNumeric + 1).toString()
        : 'EMP-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';
    setState(() {
      _codeController.text = nextCode;
      _codeConflictWarning = null;
      _serverError = null;
    });
  }

  @override
  void dispose() {
    _codeController.removeListener(_checkBadgeCollision);
    _nameController.dispose();
    _codeController.dispose();
    _designationController.dispose();
    _departmentController.dispose();
    _reportingController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _userAccountController.dispose();
    _plantController.dispose();
    super.dispose();
  }

  Future<void> _handleSubmit({bool proceedToBiometrics = false}) async {
    if (_isSubmitting) return;
    if (!_formKey.currentState!.validate()) return;
    if (_codeConflictWarning != null) {
      setState(() => _serverError = _codeConflictWarning);
      return;
    }

    setState(() {
      _isSubmitting = true;
      _serverError = null;
    });

    final isEdit = widget.initialEmployee != null;
    final provider = context.read<EmployeeProvider>();

    final rawReporting = _reportingController.text.trim();
    String? resolvedMgrName = _selectedManagerName;
    String? resolvedMgrId = _selectedManagerId;
    if (rawReporting == 'Direct Report to Top' || rawReporting.isEmpty) {
      resolvedMgrName = null;
      resolvedMgrId = null;
    } else if (resolvedMgrName == null && rawReporting.startsWith('Lead: ')) {
      resolvedMgrName = rawReporting.replaceFirst('Lead: ', '').trim();
    }

    // Clean phone number
    final rawPhone = _phoneController.text.trim();
    final sanitizedPhone = rawPhone.replaceAll(RegExp(r'[\s\-()]'), '');

    final employee = EmployeeModel(
      id: widget.initialEmployee?.id ?? 'emp_${DateTime.now().millisecondsSinceEpoch}',
      name: _nameController.text.trim(),
      employeeCode: _codeController.text.trim(),
      designation: _designationController.text.trim(),
      department: _departmentController.text.trim(),
      // Keep the stored worker type (e.g. 'Permanent Employee') unless the category changed.
      employmentType: isEdit && _employmentType == _initialEmploymentType
          ? widget.initialEmployee!.employmentType
          : _employmentType,
      reportingStructure: rawReporting,
      reportingManagerName: resolvedMgrName,
      reportingManagerId: resolvedMgrId,
      email: _emailController.text.trim(),
      phone: sanitizedPhone,
      userAccountEmail: _userAccountController.text.trim().isNotEmpty ? _userAccountController.text.trim() : null,
      isBiometricVerified: isEdit ? _isBiometricVerified : false, // First step: added without biometrics
      status: _status,
      avatarUrl: widget.initialEmployee?.avatarUrl,
      plantFacility: _plantController.text.trim().isNotEmpty ? _plantController.text.trim() : null,
    );

    final Map<String, dynamic> result;
    if (isEdit) {
      result = await provider.updateEmployee(widget.initialEmployee!.id, employee, before: widget.initialEmployee);
    } else {
      result = await provider.createEmployee(employee);
    }

    if (!mounted) return;

    if (result['success'] == true) {
      setState(() => _isSubmitting = false);
      final savedEmployee = (result['employee'] is EmployeeModel)
          ? (result['employee'] as EmployeeModel)
          : employee;

      Navigator.of(context).pop();

      if (!isEdit && proceedToBiometrics) {
        // Step 2: Open Face Biometrics Enrollment Sheet
        EmployeeBiometricCaptureSheet.show(context, savedEmployee);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.check_circle_rounded, color: Colors.white, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    isEdit
                        ? 'Employee profile updated successfully'
                        : 'Employee #${employee.employeeCode} registered (${employee.isBiometricVerified ? "Biometrics Enrolled" : "Face Biometrics Pending"})',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            backgroundColor: const Color(0xFF059669),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
      }
    } else {
      setState(() {
        _isSubmitting = false;
        _serverError = result['error']?.toString() ?? 'Failed to save employee profile';
      });
    }
  }

  Future<void> _handleRecalculate() async {
    if (widget.initialEmployee == null) return;
    setState(() => _isRecalculating = true);
    final prov = context.read<EmployeeProvider>();
    final res = await prov.recalculateBiometrics(widget.initialEmployee!.id);
    if (!mounted) return;
    setState(() => _isRecalculating = false);
    final ok = res['success'] != false && res['error'] == null;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(ok ? Icons.check_circle_rounded : Icons.error_outline_rounded, color: Colors.white, size: 16),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                ok
                    ? (res['message']?.toString() ?? 'Biometric vectors refreshed successfully')
                    : (res['error']?.toString() ?? 'Recalculation failed'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        backgroundColor: ok ? const Color(0xFF059669) : const Color(0xFFDC2626),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.initialEmployee != null;
    final empProvider = context.watch<EmployeeProvider>();
    final liveEmployee = widget.initialEmployee != null
        ? empProvider.allEmployees.where((e) => e.id == widget.initialEmployee!.id).firstOrNull ?? widget.initialEmployee
        : null;
    final selectedLead = _selectedManagerId != null
        ? empProvider.employees.where((e) => e.id == _selectedManagerId).firstOrNull
        : null;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: DraggableScrollableSheet(
        initialChildSize: 0.90,
        minChildSize: 0.5,
        maxChildSize: 0.96,
        expand: false,
        builder: (ctx, scrollController) => SingleChildScrollView(
          controller: scrollController,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Top drag pill
                Center(
                  child: Container(
                    width: 44,
                    height: 4.5,
                    decoration: BoxDecoration(
                      color: const Color(0xFFCBD5E1),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // Header
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEEF2FF),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        isEdit ? Icons.edit_note_rounded : Icons.person_add_alt_1_rounded,
                        color: const Color(0xFF4338CA),
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isEdit ? 'Edit Employee Profile' : 'Register New Employee',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF0F172A),
                              letterSpacing: -0.2,
                            ),
                          ),
                          Text(
                            isEdit
                                ? 'Update master records, facility assignments, and lead hierarchy'
                                : 'Step 1 of 2: Create profile, then enroll facial biometrics',
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // Uploaded Employee Face Photo & Biometric Action Banner (When Editing)
                if (isEdit && widget.initialEmployee != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: _isBiometricVerified ? const Color(0xFFBBF7D0) : const Color(0xFFFDE68A),
                      ),
                    ),
                    child: Row(
                      children: [
                        // Uploaded Face Image / Avatar
                        Stack(
                          children: [
                            Container(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: _isBiometricVerified ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
                                  width: 2,
                                ),
                              ),
                              child: AppUi.avatar(
                                liveEmployee?.avatarUrl ?? widget.initialEmployee?.avatarUrl,
                                liveEmployee?.name ?? widget.initialEmployee?.name ?? _nameController.text,
                                radius: 21,
                                color: const Color(0xFF4338CA),
                              ),
                            ),
                            Positioned(
                              bottom: 0,
                              right: 0,
                              child: Container(
                                padding: const EdgeInsets.all(2),
                                decoration: BoxDecoration(
                                  color: _isBiometricVerified ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
                                  shape: BoxShape.circle,
                                  border: Border.all(color: Colors.white, width: 1.5),
                                ),
                                child: Icon(
                                  _isBiometricVerified ? Icons.check : Icons.priority_high,
                                  size: 8,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(width: 10),
                        // Details
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      widget.initialEmployee?.name ?? _nameController.text,
                                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                    decoration: BoxDecoration(
                                      color: _isBiometricVerified ? const Color(0xFFDCFCE7) : const Color(0xFFFEF3C7),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      _isBiometricVerified ? 'Bio Active' : 'Bio Pending',
                                      style: TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w800,
                                        color: _isBiometricVerified ? const Color(0xFF15803D) : const Color(0xFFB45309),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _isBiometricVerified
                                    ? 'Face biometrics verified & active for recognition.'
                                    : 'Face vector not yet registered for gate readers.',
                                style: const TextStyle(fontSize: 10, color: Color(0xFF64748B)),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        // Biometrics Actions: Re-capture & Recalculate
                        if (_isBiometricVerified)
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              // Re-capture Action (Camera enrollment sheet)
                              ElevatedButton.icon(
                                onPressed: () {
                                  Navigator.of(context).pop();
                                  EmployeeBiometricCaptureSheet.show(context, widget.initialEmployee!);
                                },
                                icon: const Icon(Icons.camera_alt_rounded, size: 11),
                                label: const Text('Re-capture', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800)),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF4338CA),
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
                                  minimumSize: Size.zero,
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                ),
                              ),
                              const SizedBox(height: 3),
                              // Recalculate Action (Backend ArcFace recalculation)
                              OutlinedButton.icon(
                                onPressed: _isRecalculating ? null : _handleRecalculate,
                                icon: _isRecalculating
                                    ? const SizedBox(
                                        width: 9,
                                        height: 9,
                                        child: CircularProgressIndicator(strokeWidth: 1.5, color: Color(0xFF4338CA)),
                                      )
                                    : const Icon(Icons.sync_rounded, size: 11),
                                label: const Text('Recalculate', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700)),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFF4338CA),
                                  backgroundColor: const Color(0xFFEEF2FF),
                                  side: const BorderSide(color: Color(0xFFC7D2FE)),
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3.5),
                                  minimumSize: Size.zero,
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                ),
                              ),
                            ],
                          )
                        else
                          ElevatedButton.icon(
                            onPressed: () {
                              Navigator.of(context).pop();
                              EmployeeBiometricCaptureSheet.show(context, widget.initialEmployee!);
                            },
                            icon: const Icon(Icons.camera_alt_rounded, size: 12),
                            label: const Text('Enroll Face', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFD97706),
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
                            ),
                          ),
                      ],
                    ),
                  )
                else if (!isEdit)
                  // Step 1 Stepper Banner (For New Registrations)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF0FDF4),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFBBF7D0)),
                    ),
                    child: const Row(
                      children: [
                        Icon(Icons.looks_one_rounded, color: Color(0xFF166534), size: 20),
                        SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Step 1: Enter Profile & Org Hierarchy',
                                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFF166534)),
                              ),
                              Text(
                                'Added without biometrics first. Step 2 will launch face camera capture.',
                                style: TextStyle(fontSize: 10.5, color: Color(0xFF15803D)),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                // Server Error Alert Banner
                if (_serverError != null) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 14),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.error_outline_rounded, color: Color(0xFFDC2626), size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _serverError!,
                            style: const TextStyle(fontSize: 12.5, color: Color(0xFF991B1B), fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                // Full Name
                _buildFieldLabel('Full Name *'),
                TextFormField(
                  controller: _nameController,
                  textCapitalization: TextCapitalization.words,
                  decoration: _buildInputDecoration('e.g. Aayushi Acharya', Icons.person_outline_rounded),
                  validator: (v) => v == null || v.trim().isEmpty ? 'Full name is required' : null,
                ),
                const SizedBox(height: 9),

                // Badge / Employee Code & Employment Type
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 1,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              _buildFieldLabel('Badge / Code *'),
                              if (!isEdit)
                                GestureDetector(
                                  onTap: _autoGenerateNextCode,
                                  child: const Padding(
                                    padding: EdgeInsets.only(bottom: 5),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.auto_awesome_rounded, size: 11, color: Color(0xFF4338CA)),
                                        SizedBox(width: 2),
                                        Text('Auto', style: TextStyle(fontSize: 11, color: Color(0xFF4338CA), fontWeight: FontWeight.w800)),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          TextFormField(
                            controller: _codeController,
                            style: const TextStyle(fontSize: 13),
                            decoration: InputDecoration(
                              hintText: 'e.g. 00089',
                              hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                              prefixIcon: const Icon(Icons.badge_outlined, size: 16, color: Color(0xFF64748B)),
                              suffixIcon: !isEdit
                                  ? IconButton(
                                      icon: const Icon(Icons.auto_awesome_rounded, size: 15, color: Color(0xFF4338CA)),
                                      tooltip: 'Auto-Assign Next Sequential Code',
                                      onPressed: _autoGenerateNextCode,
                                    )
                                  : null,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8.5),
                              isDense: true,
                              filled: true,
                              fillColor: Colors.white,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: BorderSide(
                                  color: _codeConflictWarning != null ? const Color(0xFFDC2626) : const Color(0xFFE2E8F0),
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: BorderSide(
                                  color: _codeConflictWarning != null ? const Color(0xFFDC2626) : const Color(0xFF4338CA),
                                  width: 1.5,
                                ),
                              ),
                            ),
                            validator: (v) => v == null || v.trim().isEmpty ? 'Code required' : null,
                          ),
                          if (_codeConflictWarning != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 3, left: 2),
                              child: Text(
                                _codeConflictWarning!,
                                style: const TextStyle(fontSize: 10, color: Color(0xFFDC2626), fontWeight: FontWeight.w600),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 1,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildFieldLabel('Employment Type'),
                          DropdownButtonFormField<String>(
                            initialValue: ['Permanent', 'Contract'].contains(_employmentType) ? _employmentType : 'Permanent',
                            decoration: _buildInputDecoration('', Icons.work_outline_rounded),
                            items: const [
                              DropdownMenuItem(value: 'Permanent', child: Text('Permanent', style: TextStyle(fontSize: 12.5))),
                              DropdownMenuItem(value: 'Contract', child: Text('Contract', style: TextStyle(fontSize: 12.5))),
                            ],
                            onChanged: (val) {
                              if (val != null) setState(() => _employmentType = val);
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 9),

                // ── Designation from Master ──
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: _buildFieldLabel('Designation * (From Employee Master)'),
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () => _showDesignationPicker(context),
                      child: const Padding(
                        padding: EdgeInsets.only(bottom: 3),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.tune_rounded, size: 12, color: Color(0xFF4338CA)),
                            SizedBox(width: 3),
                            Text('Browse Master', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF4338CA))),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                InkWell(
                  onTap: () => _showDesignationPicker(context),
                  borderRadius: BorderRadius.circular(8),
                  child: IgnorePointer(
                    child: TextFormField(
                      controller: _designationController,
                      style: const TextStyle(fontSize: 12.5),
                      decoration: InputDecoration(
                        hintText: 'Select designation from master...',
                        hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                        prefixIcon: const Icon(Icons.military_tech_outlined, size: 16, color: Color(0xFF64748B)),
                        suffixIcon: const Icon(Icons.arrow_drop_down_rounded, size: 22, color: Color(0xFF4338CA)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8.5),
                        isDense: true,
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                      ),
                      validator: (v) => v == null || v.trim().isEmpty ? 'Designation is required' : null,
                    ),
                  ),
                ),
                const SizedBox(height: 9),

                // Department
                _buildFieldLabel('Department *'),
                DropdownButtonFormField<String>(
                  initialValue: _departments.contains(_departmentController.text)
                      ? _departmentController.text
                      : (_departments.isNotEmpty ? _departments.first : null),
                  decoration: _buildInputDecoration('', Icons.business_rounded),
                  items: _departments.toSet().map((dept) {
                    return DropdownMenuItem(value: dept, child: Text(dept, style: const TextStyle(fontSize: 12.5)));
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) setState(() => _departmentController.text = val);
                  },
                ),
                const SizedBox(height: 9),

                // ── Work Location / Facility from Organization Master ──
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: _buildFieldLabel('Work Location / Facility (Organization Master) *'),
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () => _showPlantPicker(context),
                      child: const Padding(
                        padding: EdgeInsets.only(bottom: 3),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.business_rounded, size: 12, color: Color(0xFF4338CA)),
                            SizedBox(width: 3),
                            Text('Browse Facilities', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF4338CA))),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                InkWell(
                  onTap: () => _showPlantPicker(context),
                  borderRadius: BorderRadius.circular(8),
                  child: IgnorePointer(
                    child: TextFormField(
                      controller: _plantController,
                      style: const TextStyle(fontSize: 12.5),
                      decoration: InputDecoration(
                        hintText: 'Select facility or location from master...',
                        hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                        prefixIcon: const Icon(Icons.business_rounded, size: 16, color: Color(0xFF64748B)),
                        suffixIcon: const Icon(Icons.arrow_drop_down_rounded, size: 22, color: Color(0xFF4338CA)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8.5),
                        isDense: true,
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                      ),
                      validator: (v) => v == null || v.trim().isEmpty ? 'Work location is required' : null,
                    ),
                  ),
                ),
                const SizedBox(height: 9),

                // ── Reporting Lead Mapped to Employee in Org ──
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: _buildFieldLabel('Reporting Structure / Lead (Mapped to Org Employee) *'),
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () => _showReportingLeadPicker(context),
                      child: const Padding(
                        padding: EdgeInsets.only(bottom: 3),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.search_rounded, size: 12, color: Color(0xFF4338CA)),
                            SizedBox(width: 2),
                            Text(
                              'Select Lead',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF4338CA),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                InkWell(
                  onTap: () => _showReportingLeadPicker(context),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8.5),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Row(
                      children: [
                        if (_selectedManagerName != null)
                          ClipOval(
                            child: AppUi.avatar(
                              selectedLead?.avatarUrl,
                              _selectedManagerName!,
                              radius: 12,
                              color: const Color(0xFF4338CA),
                            ),
                          )
                        else
                          const Icon(
                            Icons.shield_outlined,
                            size: 17,
                            color: Color(0xFF64748B),
                          ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _reportingController.text.isNotEmpty ? _reportingController.text : 'Direct Report to Top',
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                              ),
                              Text(
                                _selectedManagerName != null
                                    ? 'Mapped to employee in enterprise directory'
                                    : 'Executive Board / Organization Head / MD',
                                style: const TextStyle(fontSize: 10, color: Color(0xFF64748B)),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEEF2FF),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: const Text(
                            'Change',
                            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF4338CA)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 9),

                // Email & Phone
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildFieldLabel('Email Address (Optional)'),
                          TextFormField(
                            controller: _emailController,
                            keyboardType: TextInputType.emailAddress,
                            decoration: _buildInputDecoration('user@domain.com', Icons.email_outlined),
                            validator: (v) {
                              if (v != null && v.trim().isNotEmpty) {
                                final emailRegex = RegExp(r'^[^@]+@[^@]+\.[^@]+$');
                                if (!emailRegex.hasMatch(v.trim())) {
                                  return 'Enter a valid email';
                                }
                              }
                              return null;
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildFieldLabel('Phone Number (Optional)'),
                          TextFormField(
                            controller: _phoneController,
                            keyboardType: TextInputType.phone,
                            decoration: _buildInputDecoration('98XXXXXXXX', Icons.phone_outlined),
                            validator: (v) {
                              if (v != null && v.trim().isNotEmpty) {
                                final digitsOnly = v.replaceAll(RegExp(r'[^0-9]'), '');
                                if (digitsOnly.length < 10) {
                                  return 'Enter at least 10 digits';
                                }
                              }
                              return null;
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 9),

                // User Account Link
                _buildFieldLabel('Linked Platform User Account (Optional)'),
                TextFormField(
                  controller: _userAccountController,
                  keyboardType: TextInputType.emailAddress,
                  decoration: _buildInputDecoration('user@company.com', Icons.link_rounded),
                ),
                const SizedBox(height: 9),

                // Active Access Status Toggle
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.verified_user_outlined, size: 18, color: Color(0xFF4338CA)),
                          SizedBox(width: 8),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Active Access Status',
                                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                              ),
                              Text(
                                'Allow clock-in, turnstile & gate passes',
                                style: TextStyle(fontSize: 10, color: Color(0xFF64748B)),
                              ),
                            ],
                          ),
                        ],
                      ),
                      Switch(
                        value: _status == 'active',
                        activeThumbColor: const Color(0xFF4338CA),
                        onChanged: (val) => setState(() => _status = val ? 'active' : 'inactive'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 13),

                // ── Two-Step Action Buttons ──
                if (!isEdit) ...[
                  // Primary Action: Save & Continue to Face Biometrics (Step 2)
                  ElevatedButton.icon(
                    onPressed: _isSubmitting ? null : () => _handleSubmit(proceedToBiometrics: true),
                    icon: _isSubmitting
                        ? const SizedBox(
                            height: 16,
                            width: 16,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                          )
                        : const Icon(Icons.camera_front_rounded, size: 18),
                    label: Text(
                      _isSubmitting ? 'Saving Profile...' : 'Save & Capture Face Biometrics (Step 2) →',
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF4338CA),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xFF818CF8),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      elevation: 1.5,
                    ),
                  ),
                  const SizedBox(height: 6),

                  // Secondary Action: Register Without Biometrics
                  OutlinedButton(
                    onPressed: _isSubmitting ? null : () => _handleSubmit(proceedToBiometrics: false),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF475569),
                      side: const BorderSide(color: Color(0xFFCBD5E1)),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text(
                      'Save Without Biometrics (Enroll Later)',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                ] else ...[
                  ElevatedButton(
                    onPressed: _isSubmitting ? null : () => _handleSubmit(proceedToBiometrics: false),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF4338CA),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xFF818CF8),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      elevation: 1.5,
                    ),
                    child: _isSubmitting
                        ? const SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                          )
                        : const Text(
                            'Update Profile',
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                          ),
                  ),
                ],
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFieldLabel(String label) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2.5),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          color: Color(0xFF334155),
        ),
      ),
    );
  }

  InputDecoration _buildInputDecoration(String hint, IconData prefixIcon) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
      prefixIcon: Icon(prefixIcon, size: 16, color: const Color(0xFF64748B)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8.5),
      isDense: true,
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: Color(0xFF4338CA), width: 1.5),
      ),
    );
  }

  // ─── Designation Master Picker Modal ───
  void _showDesignationPicker(BuildContext context) {
    final provider = context.read<EmployeeProvider>();
    final designations = provider.availableDesignations;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        String filter = '';
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final filtered = filter.trim().isEmpty
                ? designations
                : designations.where((d) => d.toLowerCase().contains(filter.trim().toLowerCase())).toList();

            return SafeArea(
              child: SizedBox(
                height: MediaQuery.of(context).size.height * 0.65,
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.fromLTRB(18, 14, 12, 10),
                      decoration: const BoxDecoration(
                        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.military_tech_outlined, color: Color(0xFF4338CA), size: 20),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Select Designation (Employee Master)',
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close_rounded, size: 20, color: Color(0xFF64748B)),
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                      child: Container(
                        height: 38,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: TextField(
                          onChanged: (val) => setModalState(() => filter = val),
                          style: const TextStyle(fontSize: 13),
                          decoration: const InputDecoration(
                            hintText: 'Search designation in employee master...',
                            hintStyle: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                            prefixIcon: Icon(Icons.search_rounded, size: 16, color: Color(0xFF64748B)),
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.symmetric(vertical: 10),
                            isDense: true,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24.0),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.badge_outlined, size: 36, color: Colors.grey[400]),
                                    const SizedBox(height: 8),
                                    const Text(
                                      'No designations found in Master',
                                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                                    ),
                                    const SizedBox(height: 4),
                                    const Text(
                                      'Tap "Enter Custom Designation" below to add one.',
                                      style: TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8)),
                                      textAlign: TextAlign.center,
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : ListView.separated(
                              physics: const BouncingScrollPhysics(),
                              itemCount: filtered.length,
                              separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                              itemBuilder: (c, idx) {
                                final item = filtered[idx];
                                final isSelected = _designationController.text.trim().toLowerCase() == item.toLowerCase();
                                final masterObj = provider.masterDesignations.cast<MasterDesignation?>().firstWhere(
                                      (m) => m?.title.toLowerCase() == item.toLowerCase(),
                                      orElse: () => null,
                                    );
                                final subtitleParts = [
                                  if (masterObj?.code != null && masterObj!.code!.isNotEmpty) 'Code: ${masterObj.code}',
                                  if (masterObj?.band != null && masterObj!.band!.isNotEmpty) 'Band: ${masterObj.band}',
                                  if (masterObj?.category != null && masterObj!.category!.isNotEmpty) masterObj.category!,
                                ];

                                return ListTile(
                                  dense: true,
                                  leading: Icon(
                                    isSelected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                                    size: 18,
                                    color: isSelected ? const Color(0xFF4338CA) : const Color(0xFF94A3B8),
                                  ),
                                  title: Text(
                                    item,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                                      color: isSelected ? const Color(0xFF4338CA) : const Color(0xFF1E293B),
                                    ),
                                  ),
                                  subtitle: subtitleParts.isNotEmpty
                                      ? Text(
                                          subtitleParts.join(' • '),
                                          style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                        )
                                      : null,
                                  trailing: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFEEF2FF),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Text('Master', style: TextStyle(fontSize: 9.5, color: Color(0xFF4338CA), fontWeight: FontWeight.w700)),
                                  ),
                                  onTap: () {
                                    setState(() => _designationController.text = item);
                                    Navigator.of(ctx).pop();
                                  },
                                );
                              },
                            ),
                    ),
                    // Option to enter a custom designation
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: const BoxDecoration(
                        border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                      ),
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _promptCustomInput(
                            title: 'Add New Custom Designation',
                            hint: 'e.g. Lead Metrology Engineer',
                            onSaved: (val) async {
                              final trimmed = val.trim();
                              if (trimmed.isNotEmpty) {
                                setState(() => _designationController.text = trimmed);
                                await provider.createMasterDesignation(title: trimmed);
                              }
                            },
                          );
                        },
                        icon: const Icon(Icons.add_rounded, size: 16),
                        label: const Text('Enter Custom Designation', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF4338CA),
                          side: const BorderSide(color: Color(0xFFC7D2FE)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  // ─── Work Location / Facility Master Picker Modal ───
  void _showPlantPicker(BuildContext context) {
    final provider = context.read<EmployeeProvider>();
    final plants = provider.availablePlants;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        String filter = '';
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final filtered = filter.trim().isEmpty
                ? plants
                : plants.where((p) => p.toLowerCase().contains(filter.trim().toLowerCase())).toList();

            return SafeArea(
              child: SizedBox(
                height: MediaQuery.of(context).size.height * 0.65,
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.fromLTRB(18, 14, 12, 10),
                      decoration: const BoxDecoration(
                        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.business_rounded, color: Color(0xFF4338CA), size: 20),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Select Work Location / Facility',
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close_rounded, size: 20, color: Color(0xFF64748B)),
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                      child: Container(
                        height: 38,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: TextField(
                          onChanged: (val) => setModalState(() => filter = val),
                          style: const TextStyle(fontSize: 13),
                          decoration: const InputDecoration(
                            hintText: 'Search facility, branch, or work location...',
                            hintStyle: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                            prefixIcon: Icon(Icons.search_rounded, size: 16, color: Color(0xFF64748B)),
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.symmetric(vertical: 10),
                            isDense: true,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24.0),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.business_rounded, size: 36, color: Colors.grey[400]),
                                    const SizedBox(height: 8),
                                    const Text(
                                      'No facilities or locations found in Master',
                                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                                    ),
                                    const SizedBox(height: 4),
                                    const Text(
                                      'Tap "Enter Custom Location" below to specify one.',
                                      style: TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8)),
                                      textAlign: TextAlign.center,
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : ListView.separated(
                              physics: const BouncingScrollPhysics(),
                              itemCount: filtered.length,
                              separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                              itemBuilder: (c, idx) {
                                final item = filtered[idx];
                                final isSelected = _plantController.text.trim().toLowerCase() == item.toLowerCase();
                                return ListTile(
                                  dense: true,
                                  leading: Icon(
                                    isSelected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                                    size: 18,
                                    color: isSelected ? const Color(0xFF4338CA) : const Color(0xFF94A3B8),
                                  ),
                                  title: Text(
                                    item,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                                      color: isSelected ? const Color(0xFF4338CA) : const Color(0xFF1E293B),
                                    ),
                                  ),
                                  trailing: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFEEF2FF),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Text('Facility', style: TextStyle(fontSize: 9.5, color: Color(0xFF4338CA), fontWeight: FontWeight.w700)),
                                  ),
                                  onTap: () {
                                    setState(() => _plantController.text = item);
                                    Navigator.of(ctx).pop();
                                  },
                                );
                              },
                            ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: const BoxDecoration(
                        border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                      ),
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _promptCustomInput(
                            title: 'Add Custom Work Location / Facility',
                            hint: 'e.g. Delhi Office, Press Bay, Corporate HQ',
                            onSaved: (val) {
                              if (val.isNotEmpty) {
                                setState(() => _plantController.text = val);
                              }
                            },
                          );
                        },
                        icon: const Icon(Icons.add_rounded, size: 16),
                        label: const Text('Enter Custom Location', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF4338CA),
                          side: const BorderSide(color: Color(0xFFC7D2FE)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  // ─── Reporting Structure / Lead Mapped to Org Employee Modal ───
  void _showReportingLeadPicker(BuildContext context) {
    final allEmployees = context.read<EmployeeProvider>().allEmployees;
    // Exclude current employee from picking themselves as lead
    final candidates = allEmployees
        .where((e) => widget.initialEmployee == null || e.id != widget.initialEmployee!.id)
        .toList();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        String filter = '';
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final filtered = filter.trim().isEmpty
                ? candidates
                : candidates.where((e) {
                    final q = filter.trim().toLowerCase();
                    return e.name.toLowerCase().contains(q) ||
                        e.employeeCode.toLowerCase().contains(q) ||
                        e.designation.toLowerCase().contains(q);
                  }).toList();

            return SafeArea(
              child: SizedBox(
                height: MediaQuery.of(context).size.height * 0.72,
                child: Column(
                  children: [
                    // Header
                    Container(
                      padding: const EdgeInsets.fromLTRB(18, 14, 12, 10),
                      decoration: const BoxDecoration(
                        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.account_tree_outlined, color: Color(0xFF4338CA), size: 20),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Select Org Lead / Reporting Manager',
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close_rounded, size: 20, color: Color(0xFF64748B)),
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                        ],
                      ),
                    ),

                    // Search input
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                      child: Container(
                        height: 38,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: TextField(
                          onChanged: (val) => setModalState(() => filter = val),
                          style: const TextStyle(fontSize: 13),
                          decoration: const InputDecoration(
                            hintText: 'Search manager name, badge # or designation...',
                            hintStyle: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                            prefixIcon: Icon(Icons.search_rounded, size: 16, color: Color(0xFF64748B)),
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.symmetric(vertical: 10),
                            isDense: true,
                          ),
                        ),
                      ),
                    ),

                    // Option 1: Direct Report to Top (Special option)
                    InkWell(
                      onTap: () {
                        setState(() {
                          _reportingController.text = 'Direct Report to Top';
                          _selectedManagerName = null;
                          _selectedManagerId = null;
                        });
                        Navigator.of(ctx).pop();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        decoration: const BoxDecoration(
                          color: Color(0xFFF8FAFC),
                          border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                        ),
                        child: const Row(
                          children: [
                            CircleAvatar(
                              radius: 16,
                              backgroundColor: Color(0xFFEEF2FF),
                              child: Icon(Icons.star_rounded, size: 18, color: Color(0xFF4338CA)),
                            ),
                            SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Direct Report to Top',
                                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFF4338CA)),
                                  ),
                                  Text(
                                    'Executive Board / Organization Head / Managing Director',
                                    style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                  ),
                                ],
                              ),
                            ),
                            Icon(Icons.chevron_right_rounded, size: 18, color: Color(0xFF94A3B8)),
                          ],
                        ),
                      ),
                    ),

                    // Mapped Employees in Org
                    Expanded(
                      child: filtered.isEmpty
                          ? const Center(
                              child: Text(
                                'No matching employees found in org',
                                style: TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
                              ),
                            )
                          : ListView.separated(
                              physics: const BouncingScrollPhysics(),
                              itemCount: filtered.length,
                              separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                              itemBuilder: (ctx, idx) {
                                final emp = filtered[idx];
                                final isCurrentLead = _selectedManagerId == emp.id || _reportingController.text == 'Lead: ${emp.name}';
                                return ListTile(
                                  dense: true,
                                  leading: AppUi.avatar(
                                    emp.avatarUrl,
                                    emp.name,
                                    radius: 17,
                                    color: isCurrentLead ? const Color(0xFF4338CA) : const Color(0xFF64748B),
                                  ),
                                  title: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          emp.name,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: isCurrentLead ? FontWeight.w900 : FontWeight.w700,
                                            color: isCurrentLead ? const Color(0xFF4338CA) : const Color(0xFF0F172A),
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      Text(
                                        '#${emp.employeeCode}',
                                        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF94A3B8)),
                                      ),
                                    ],
                                  ),
                                  subtitle: Text(
                                    '${emp.designation} · ${emp.department}',
                                    style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: isCurrentLead
                                      ? const Icon(Icons.check_circle_rounded, size: 18, color: Color(0xFF4338CA))
                                      : const Icon(Icons.chevron_right_rounded, size: 18, color: Color(0xFFCBD5E1)),
                                  onTap: () {
                                    setState(() {
                                      _reportingController.text = 'Lead: ${emp.name}';
                                      _selectedManagerName = emp.name;
                                      _selectedManagerId = emp.id;
                                    });
                                    Navigator.of(ctx).pop();
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _promptCustomInput({
    required String title,
    required String hint,
    required ValueChanged<String> onSaved,
  }) {
    final textController = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        content: TextField(
          controller: textController,
          autofocus: true,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
          ),
          ElevatedButton(
            onPressed: () {
              final v = textController.text.trim();
              if (v.isNotEmpty) {
                onSaved(v);
              }
              Navigator.of(ctx).pop();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF4338CA),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: const Text('Set Value', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }
}

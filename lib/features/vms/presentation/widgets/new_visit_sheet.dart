import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_ui.dart';
import '../../../../models/vms_visit_model.dart';
import '../../../../providers/auth_provider.dart';
import '../../../../providers/vms_provider.dart';
import 'digital_pass_sheet.dart';
import 'share_registration_link_sheet.dart';
import 'visitor_face_capture.dart';

/// Guided two-step flow to bring a visitor on-site.
///
/// Step 1 — Visitor: register a profile (or reuse an existing one).
/// Step 2 — Schedule: pick when/why they are coming and issue a pass.
///
/// A top toggle switches between:
///  • "I have their details" — you enter the profile, a pass is issued now.
///  • "Let visitor self-register" — you enter minimal contact + schedule; the
///    visitor gets a secure link to complete their own details.
class NewVisitSheet extends StatefulWidget {
  /// Optional existing visitor to prefill (e.g. from the directory "Invite").
  final Map<String, dynamic>? existingVisitor;

  const NewVisitSheet({super.key, this.existingVisitor});

  static void show(BuildContext context, {Map<String, dynamic>? existingVisitor}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => NewVisitSheet(existingVisitor: existingVisitor),
    );
  }

  @override
  State<NewVisitSheet> createState() => _NewVisitSheetState();
}

enum _VisitMode { haveDetails, selfRegister }

class _NewVisitSheetState extends State<NewVisitSheet> {
  final _step1Key = GlobalKey<FormState>();
  final _step2Key = GlobalKey<FormState>();

  final _nameCtrl = TextEditingController();
  final _mobileCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _orgCtrl = TextEditingController();
  final _purposeCtrl = TextEditingController();
  final _assetsCtrl = TextEditingController();

  _VisitMode _mode = _VisitMode.haveDetails;
  int _step = 0; // 0 = visitor, 1 = schedule
  String _category = 'Client / Business Guest';
  DateTime _date = DateTime.now();
  TimeOfDay _time = TimeOfDay.now();
  double _durationHours = 2.0;

  // When set, we are scheduling for an already-registered visitor.
  String? _existingVisitorId;
  Map<String, dynamic>? _matchedVisitor;
  bool _hasFaceEnrolled = false;
  bool _isCheckingVisitor = false;
  Timer? _lookupDebounce;

  /// Face captured in person for a NEW profile (visitor is with the host).
  Uint8List? _faceBytes;

  Future<void> _captureFace() async {
    final existing = _existingVisitorId != null ? _matchedVisitor : null;
    final c = await captureVisitorFace(context, name: _nameCtrl.text, visitor: existing);
    if (c == null || !mounted) return;
    if (existing != null) {
      setState(() => _hasFaceEnrolled = true);
    } else if (c.existingVisitor != null) {
      // Face already belongs to a registered visitor: schedule on that profile.
      _applyMatchedVisitor(c.existingVisitor!);
      setState(() => _hasFaceEnrolled = true);
    } else {
      setState(() => _faceBytes = c.bytes);
    }
  }

  bool _submitting = false;
  String? _error;

  final List<String> _categories = const [
    'Client / Business Guest',
    'Vendor / Contractor',
    'Interview Candidate',
    'Auditor / Inspector',
    'Maintenance / Engineer',
    'Delivery / Logistics',
    'VIP / Dignitary',
    'Personal Visitor',
  ];

  @override
  void initState() {
    super.initState();
    final v = widget.existingVisitor;
    if (v != null) {
      _nameCtrl.text = (v['visitorName'] ?? v['name'] ?? '').toString();
      _mobileCtrl.text = (v['phone'] ?? v['visitorMobile'] ?? '').toString();
      _emailCtrl.text = (v['email'] ?? v['visitorEmail'] ?? '').toString();
      _orgCtrl.text = (v['organization'] ?? v['companyName'] ?? '').toString();
      final cat = (v['visitorCategory'] ?? '').toString();
      if (_categories.contains(cat)) _category = cat;
      _existingVisitorId = (v['_id'] ?? v['id'])?.toString();
      _matchedVisitor = v;
      _hasFaceEnrolled = VmsProvider.visitorHasFace(v);
      // Known visitor → jump straight to scheduling.
      _step = 1;
    } else {
      _mobileCtrl.addListener(_onContactChanged);
      _emailCtrl.addListener(_onContactChanged);
    }
  }

  @override
  void dispose() {
    _lookupDebounce?.cancel();
    if (widget.existingVisitor == null) {
      _mobileCtrl.removeListener(_onContactChanged);
      _emailCtrl.removeListener(_onContactChanged);
    }
    _nameCtrl.dispose();
    _mobileCtrl.dispose();
    _emailCtrl.dispose();
    _orgCtrl.dispose();
    _purposeCtrl.dispose();
    _assetsCtrl.dispose();
    super.dispose();
  }

  void _onContactChanged() {
    if (widget.existingVisitor != null) return;
    final rawPhone = _mobileCtrl.text.trim();
    final digits = rawPhone.replaceAll(RegExp(r'\D'), '');
    final rawEmail = _emailCtrl.text.trim();

    // If input was cleared or below threshold, clear existing match if matched by user input
    if (digits.length < 10 && (!rawEmail.contains('@') || !rawEmail.contains('.'))) {
      if (_matchedVisitor != null) {
        setState(() {
          _matchedVisitor = null;
          _existingVisitorId = null;
          _hasFaceEnrolled = false;
        });
      }
      return;
    }

    _lookupDebounce?.cancel();
    _lookupDebounce = Timer(const Duration(milliseconds: 300), () {
      _performVisitorLookup(digits, rawEmail);
    });
  }

  Future<void> _performVisitorLookup(String digits, String email) async {
    if (!mounted) return;
    final vms = context.read<VmsProvider>();

    // 1. Instant local memory check if phone has 10+ digits
    if (digits.length >= 10) {
      final local = vms.findRegisteredVisitorByPhone(digits);
      if (local != null && mounted) {
        _applyMatchedVisitor(local);
      }
    }

    setState(() => _isCheckingVisitor = true);

    try {
      final res = await vms.lookupVisitorByContact(
        phone: digits.length >= 10 ? digits : null,
        email: email.contains('@') && email.contains('.') ? email : null,
      );

      if (!mounted) return;

      if (res['exists'] == true && res['visitor'] is Map) {
        _applyMatchedVisitor(Map<String, dynamic>.from(res['visitor'] as Map));
      }
    } catch (e) {
      debugPrint('[NewVisitSheet] lookup error: $e');
    } finally {
      if (mounted) {
        setState(() => _isCheckingVisitor = false);
      }
    }
  }

  void _applyMatchedVisitor(Map<String, dynamic> v) {
    final name = (v['visitorName'] ?? v['name'] ?? '').toString();
    final phone = (v['phone'] ?? v['visitorMobile'] ?? '').toString();
    final email = (v['email'] ?? v['visitorEmail'] ?? '').toString();
    final org = (v['organization'] ?? v['companyName'] ?? '').toString();
    final cat = (v['visitorCategory'] ?? '').toString();
    final hasFace = VmsProvider.visitorHasFace(v);
    final wasSelfRegister = _mode == _VisitMode.selfRegister;

    setState(() {
      _matchedVisitor = v;
      _existingVisitorId = (v['_id'] ?? v['id'])?.toString();
      _hasFaceEnrolled = hasFace;
      // If we were in self-register, move to have-details because profile already exists
      if (wasSelfRegister) {
        _mode = _VisitMode.haveDetails;
      }

      // Auto-populate visitor fields
      if (name.isNotEmpty) {
        _nameCtrl.text = name;
      }
      if (phone.isNotEmpty && _mobileCtrl.text.trim().isEmpty) {
        _mobileCtrl.text = phone;
      }
      if (email.isNotEmpty && _emailCtrl.text.trim().isEmpty) {
        _emailCtrl.text = email;
      }
      if (org.isNotEmpty && (_orgCtrl.text.trim().isEmpty || _orgCtrl.text.trim() == 'Guest')) {
        _orgCtrl.text = org;
      }
      if (_categories.contains(cat)) {
        _category = cat;
      }
    });

    if (wasSelfRegister && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.check_circle_rounded, color: Colors.white, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${name.isNotEmpty ? name : "Visitor"} is already registered. Moved to "I have details".',
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ],
          ),
          backgroundColor: const Color(0xFF6366F1),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  void _onModeSelected(_VisitMode targetMode) {
    if (targetMode == _mode) return;
    if (targetMode == _VisitMode.selfRegister && _matchedVisitor != null) {
      _showExistingVisitorSelfRegisterDialog();
      return;
    }
    setState(() => _mode = targetMode);
  }

  void _showExistingVisitorSelfRegisterDialog() {
    final name = (_matchedVisitor!['visitorName'] ?? _matchedVisitor!['name'] ?? 'This visitor').toString();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.info_outline_rounded, color: Color(0xFF6366F1), size: 22),
            SizedBox(width: 8),
            Text('Profile Already Exists', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          ],
        ),
        content: Text(
          '$name already has a registered profile in the system with verified biometric credentials.\n\nSelf-registration is only meant for un-registered guests to upload their face photo & ID. You can issue their pass directly under "I have details".',
          style: const TextStyle(fontSize: 13, height: 1.45, color: Color(0xFF475569)),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _clearMatchedVisitor();
              setState(() => _mode = _VisitMode.selfRegister);
            },
            child: const Text('Clear & Invite Someone Else', style: TextStyle(color: Color(0xFF64748B), fontSize: 12)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF6366F1),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              elevation: 0,
            ),
            onPressed: () {
              Navigator.pop(ctx);
              setState(() => _mode = _VisitMode.haveDetails);
            },
            child: const Text('Stay in "I Have Details"', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
          ),
        ],
      ),
    );
  }

  void _clearMatchedVisitor() {
    setState(() {
      _matchedVisitor = null;
      _existingVisitorId = null;
      _hasFaceEnrolled = false;
      _nameCtrl.clear();
      _emailCtrl.clear();
      _orgCtrl.clear();
    });
  }

  bool get _isSelfRegister => _mode == _VisitMode.selfRegister;

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 90)),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time);
    if (picked != null) setState(() => _time = picked);
  }

  ({String id, String name}) _host() {
    final auth = context.read<AuthProvider>();
    final name = auth.user?.linkedEmployeeName ??
        (auth.user?.name.isNotEmpty == true ? auth.user!.name : 'Employee Host');
    // The host is the EMPLOYEE record, not the user account. (The server also
    // resolves the caller's employee if this is missing.)
    return (id: auth.user?.linkedEmployeeId ?? auth.user?.id ?? '', name: name);
  }

  void _goToSchedule() {
    setState(() => _error = null);
    // In "have details" mode we validate the profile before advancing.
    if (!_isSelfRegister && _existingVisitorId == null) {
      if (_step1Key.currentState?.validate() != true) return;
    } else {
      // Self-register needs at least a contact channel.
      if (_mobileCtrl.text.trim().isEmpty && _emailCtrl.text.trim().isEmpty) {
        setState(() => _error = 'Enter a mobile number or email so we can send the registration link.');
        return;
      }
    }
    setState(() => _step = 1);
  }

  DateTime get _arrival => DateTime(_date.year, _date.month, _date.day, _time.hour, _time.minute);
  DateTime get _departure => _arrival.add(Duration(minutes: (_durationHours * 60).round()));

  Future<void> _submit() async {
    if (_step2Key.currentState?.validate() != true) return;
    setState(() {
      _submitting = true;
      _error = null;
    });

    final vms = context.read<VmsProvider>();
    final host = _host();

    try {
      String? visitorId = _existingVisitorId;

      // If the phone already belongs to a registered visitor, reuse it rather
      // than creating a duplicate profile.
      if (visitorId == null || visitorId.isEmpty) {
        final existing = vms.findRegisteredVisitorByPhone(_mobileCtrl.text.trim());
        if (existing != null) {
          visitorId = (existing['_id'] ?? existing['id'])?.toString();
        }
      }

      // Authoritative directory check if still not resolved
      if (visitorId == null || visitorId.isEmpty) {
        final lookup = await vms.lookupVisitorByContact(
          phone: _mobileCtrl.text.trim(),
          email: _emailCtrl.text.trim().isNotEmpty ? _emailCtrl.text.trim() : null,
        );
        if (lookup['exists'] == true && lookup['visitor'] is Map) {
          final mv = Map<String, dynamic>.from(lookup['visitor'] as Map);
          visitorId = (mv['_id'] ?? mv['id'])?.toString();
        }
      }

      // Ensure we have a visitor profile to schedule against.
      if (visitorId == null || visitorId.isEmpty) {
        final reg = await vms.registerVisitorProfile(
          visitorName: _nameCtrl.text.trim().isNotEmpty ? _nameCtrl.text.trim() : 'Invited Guest',
          visitorMobile: _mobileCtrl.text.trim(),
          visitorEmail: _emailCtrl.text.trim().isNotEmpty ? _emailCtrl.text.trim() : null,
          organization: _orgCtrl.text.trim().isNotEmpty ? _orgCtrl.text.trim() : null,
          visitorCategory: _category,
          purpose: _purposeCtrl.text.trim(),
          hostEmployeeId: host.id,
          hostEmployeeName: host.name,
          photoBase64: _faceBytes != null ? base64Encode(_faceBytes!) : null,
        );

        if (reg['success'] != true) {
          // Reuse the existing profile only when the server matched the same
          // CONTACT. A name or face match is a different record; show the reason.
          if (VmsProvider.isReusableDuplicate(reg) && reg['existingVisitor'] is Map) {
            final ev = Map<String, dynamic>.from(reg['existingVisitor'] as Map);
            visitorId = (ev['_id'] ?? ev['id'])?.toString();
          }
          if (visitorId == null || visitorId.isEmpty) {
            setState(() {
              _error = reg['error']?.toString() ?? 'Could not register visitor.';
              _submitting = false;
            });
            return;
          }
        } else {
          visitorId = reg['visitorId']?.toString();
        }
      }

      if (visitorId == null || visitorId.isEmpty) {
        setState(() {
          _error = 'Could not resolve the visitor to schedule.';
          _submitting = false;
        });
        return;
      }

      final sched = await vms.scheduleForVisitor(
        visitorId,
        purpose: _purposeCtrl.text.trim().isNotEmpty ? _purposeCtrl.text.trim() : 'Business Meeting',
        expectedArrival: _arrival,
        expectedDeparture: _departure,
        durationHours: _durationHours,
        hostEmployeeId: host.id,
        hostEmployeeName: host.name,
        declaredAssets: _assetsCtrl.text.trim().isNotEmpty ? _assetsCtrl.text.trim() : null,
      );

      if (!mounted) return;

      if (sched['success'] == true) {
        Navigator.pop(context);
        _showResult(sched);
      } else {
        if (sched['requiresBiometricRegistration'] == true ||
            sched['code'] == 'BIOMETRIC_REGISTRATION_REQUIRED' ||
            (sched['error']?.toString().contains('Biometric Face Registration Required') == true)) {
          Navigator.pop(context);
          final pCode = sched['passCode']?.toString();
          final regLink = sched['preregisterLink']?.toString();
          ShareRegistrationLinkSheet.show(
            context,
            visitorName: _nameCtrl.text.trim(),
            visitorMobile: _mobileCtrl.text.trim(),
            passCode: pCode,
            link: regLink,
            isNewlyRegistered: false,
          );
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Facility turnstiles operate on Face Readers. Registration link prepared.'),
              backgroundColor: Color(0xFFD97706),
            ),
          );
          return;
        }

        setState(() {
          _error = sched['error']?.toString() ?? 'Could not schedule the visit.';
          _submitting = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Error: $e';
        _submitting = false;
      });
    }
  }

  void _showResult(Map<String, dynamic> sched) {
    final visit = sched['visit'] as VmsVisitModel?;
    final link = sched['passLink']?.toString();
    final companyName = context.read<AuthProvider>().user?.companyName;
    final host = _host();

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(_isSelfRegister
            ? 'Visit created — send the registration link to the visitor.'
            : 'Visit scheduled and pass issued.'),
        backgroundColor: const Color(0xFF10B981),
        behavior: SnackBarBehavior.floating,
      ),
    );

    if (_isSelfRegister && link != null) {
      ShareRegistrationLinkSheet.show(
        context,
        visitorName: _nameCtrl.text.trim(),
        visitorMobile: _mobileCtrl.text.trim(),
        link: link,
        companyName: companyName,
        hostName: host.name,
        isNewlyRegistered: false,
      );
    } else if (visit != null) {
      // Full pass issued — show the digital pass so the host can share it.
      DigitalPassSheet.show(context, visit);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final bottomPadding = MediaQuery.of(context).padding.bottom;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        top: 10,
        left: 20,
        right: 20,
        bottom: bottomInset > 0 ? bottomInset + 12 : (bottomPadding > 0 ? bottomPadding + 8 : 16),
      ),
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.90),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Center(
            child: Container(
              width: 44,
              height: 4.5,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : Colors.black12,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _header(theme, isDark),
          const SizedBox(height: 14),
          _stepper(isDark),
          const SizedBox(height: 12),
          Divider(height: 1, thickness: 1, color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
          const SizedBox(height: 14),
          if (_error != null) _errorBanner(),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 6),
              child: _step == 0 ? _visitorStep(isDark) : _scheduleStep(isDark),
            ),
          ),
          const SizedBox(height: 14),
          _footer(),
        ],
      ),
    );
  }

  Widget _header(ThemeData theme, bool isDark) {
    String subtitle;
    if (_step == 0) {
      if (_matchedVisitor != null) {
        subtitle = 'Verified profile detected · Fast pass booking';
      } else {
        subtitle = _isSelfRegister
            ? 'Send link for visitor to fill profile & photo'
            : 'Enter profile details and issue pass';
      }
    } else {
      subtitle = 'Set visit schedule & access window';
    }

    return Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: const Color(0xFF6366F1).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Icon(Icons.person_add_alt_1_rounded, color: Color(0xFF6366F1), size: 20),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'New Visit',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  fontSize: 16.5,
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 11.5,
                  color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        IconButton(
          icon: const Icon(Icons.close_rounded, size: 20),
          onPressed: () => Navigator.pop(context),
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
        ),
      ],
    );
  }

  Widget _stepper(bool isDark) {
    Widget stepBadge(int index, String label, IconData icon) {
      final active = _step == index;
      final done = _step > index;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: done
                  ? const Color(0xFF10B981)
                  : (active ? const Color(0xFF6366F1) : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9))),
              border: Border.all(
                color: (active || done) ? Colors.transparent : (isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
                width: 1,
              ),
            ),
            child: Icon(
              done ? Icons.check_rounded : icon,
              size: 13,
              color: (active || done) ? Colors.white : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: active ? FontWeight.w800 : FontWeight.w600,
              color: active
                  ? (isDark ? Colors.white : const Color(0xFF0F172A))
                  : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
            ),
          ),
        ],
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          stepBadge(0, 'Visitor Profile', Icons.person_rounded),
          Expanded(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 12),
              height: 1.5,
              color: _step > 0 ? const Color(0xFF10B981) : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
            ),
          ),
          stepBadge(1, 'Schedule & Pass', Icons.event_rounded),
        ],
      ),
    );
  }

  Widget _errorBanner() {
    return Container(
      padding: const EdgeInsets.all(12),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFEF4444).withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFEF4444).withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline, color: Color(0xFFEF4444), size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(_error!,
                style: const TextStyle(color: Color(0xFFEF4444), fontSize: 13, fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
  }

  // ── Step 1: Visitor ─────────────────────────────────────────────────────────
  Widget _visitorStep(bool isDark) {
    final locked = _existingVisitorId != null && widget.existingVisitor != null;
    return Form(
      key: _step1Key,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!locked) _modeToggle(isDark),
          if (!locked) const SizedBox(height: 16),
          _sectionLabel('VISITOR PROFILE', isDark),
          const SizedBox(height: 10),
          if (_matchedVisitor != null) _matchedVisitorCard(isDark),
          _field(
            controller: _nameCtrl,
            label: _isSelfRegister ? 'Visitor Name (Optional)' : 'Visitor Full Name *',
            icon: Icons.badge_outlined,
            isDark: isDark,
            enabled: !locked,
            validator: _isSelfRegister
                ? null
                : (v) => (v == null || v.trim().isEmpty) ? 'Full name is required' : null,
          ),
          const SizedBox(height: 12),
          _field(
            controller: _mobileCtrl,
            label: _isSelfRegister ? 'Mobile Number *' : 'Mobile Number *',
            icon: Icons.phone_outlined,
            isDark: isDark,
            enabled: !locked,
            keyboardType: TextInputType.phone,
            suffixIcon: _buildPhoneSuffixIcon(isDark),
            validator: (v) {
              if (v == null || v.trim().isEmpty) {
                return _isSelfRegister ? 'Mobile is needed to send the link' : 'Mobile number is required';
              }
              if (v.replaceAll(RegExp(r'\D'), '').length < 7) return 'Enter a valid mobile number';
              return null;
            },
          ),
          const SizedBox(height: 12),
          _field(
            controller: _emailCtrl,
            label: 'Email (Optional)',
            icon: Icons.mail_outline,
            isDark: isDark,
            enabled: !locked,
            keyboardType: TextInputType.emailAddress,
          ),
          if (!_isSelfRegister) ...[
            const SizedBox(height: 12),
            _field(
              controller: _orgCtrl,
              label: 'Company / Organization',
              icon: Icons.business_outlined,
              isDark: isDark,
              enabled: !locked,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _category,
              decoration: _decoration('Visitor Category', Icons.category_outlined, isDark),
              items: _categories
                  .map((c) => DropdownMenuItem(value: c, child: Text(c, style: const TextStyle(fontSize: 14))))
                  .toList(),
              onChanged: locked ? null : (v) => setState(() => _category = v ?? _category),
            ),
            // Visitor with you: capture now. Otherwise they self-register via the pass link.
            if (_existingVisitorId == null) ...[
              const SizedBox(height: 12),
              VisitorFaceTile(bytes: _faceBytes, onCapture: _submitting ? null : _captureFace),
            ],
          ],
          if (_isSelfRegister) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF0EA5E9).withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Row(
                children: [
                  Icon(Icons.info_outline, size: 16, color: Color(0xFF0EA5E9)),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'The visitor will receive a secure link to fill in their own profile, photo and ID.',
                      style: TextStyle(fontSize: 11.5, color: Color(0xFF0EA5E9)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _modeToggle(bool isDark) {
    Widget option(_VisitMode mode, String title, String subtitle, IconData icon) {
      final selected = _mode == mode;
      return Expanded(
        child: InkWell(
          onTap: () => _onModeSelected(mode),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            decoration: BoxDecoration(
              color: selected
                  ? const Color(0xFF6366F1).withValues(alpha: 0.10)
                  : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC)),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected
                    ? const Color(0xFF6366F1)
                    : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                width: selected ? 1.5 : 1.0,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 17, color: selected ? const Color(0xFF6366F1) : const Color(0xFF64748B)),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: selected ? const Color(0xFF6366F1) : (isDark ? Colors.white : const Color(0xFF0F172A)),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        option(_VisitMode.haveDetails, 'I have details', 'Enter profile, issue pass now', Icons.edit_note_rounded),
        const SizedBox(width: 10),
        option(_VisitMode.selfRegister, 'Self-register', 'Send visitor a link to fill', Icons.link_rounded),
      ],
    );
  }

  // ── Step 2: Schedule ─────────────────────────────────────────────────────────
  Widget _scheduleStep(bool isDark) {
    final dateFormat = DateFormat('EEE, d MMM');
    final timeFormat = DateFormat('hh:mm a');
    final timePreview = timeFormat.format(DateTime(2026, 1, 1, _time.hour, _time.minute));

    return Form(
      key: _step2Key,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_existingVisitorId != null && !_hasFaceEnrolled)
            Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF3C7),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, size: 20, color: Color(0xFFD97706)),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Turnstiles operate on automated Face Readers only. Visitor must complete biometric photo registration for gate clearance.',
                      style: TextStyle(fontSize: 11, color: Color(0xFF92400E), fontWeight: FontWeight.w600, height: 1.3),
                    ),
                  ),
                  TextButton(
                    onPressed: _submitting ? null : _captureFace,
                    child: const Text('Capture now', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
            ),
          _sectionLabel('VISIT PURPOSE', isDark),
          const SizedBox(height: 10),
          _field(
            controller: _purposeCtrl,
            label: 'Purpose of Visit *',
            icon: Icons.notes_outlined,
            isDark: isDark,
            validator: (v) => (v == null || v.trim().isEmpty) ? 'Purpose is required' : null,
          ),
          const SizedBox(height: 18),
          _sectionLabel('SCHEDULE & DURATION', isDark),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _pickerTile('Date', dateFormat.format(_date), Icons.calendar_today, _pickDate, isDark)),
              const SizedBox(width: 12),
              Expanded(child: _pickerTile('Arrival Time', timePreview, Icons.access_time, _pickTime, isDark)),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              const Text('Duration: ', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
              const SizedBox(width: 6),
              ...[1.0, 2.0, 4.0, 8.0].map((h) {
                final selected = _durationHours == h;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(h == 8.0 ? 'Full Day' : '${h.toInt()}h', style: const TextStyle(fontSize: 11)),
                    selected: selected,
                    onSelected: (v) {
                      if (v) setState(() => _durationHours = h);
                    },
                    selectedColor: const Color(0xFF6366F1).withValues(alpha: 0.25),
                    visualDensity: VisualDensity.compact,
                  ),
                );
              }),
            ],
          ),
          if (!_isSelfRegister) ...[
            const SizedBox(height: 16),
            _field(
              controller: _assetsCtrl,
              label: 'Declared Belongings (Optional)',
              icon: Icons.inventory_2_outlined,
              isDark: isDark,
            ),
          ],
        ],
      ),
    );
  }

  Widget _pickerTile(String label, String value, IconData icon, VoidCallback onTap, bool isDark) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
        ),
        child: Row(
          children: [
            Icon(icon, size: 16, color: const Color(0xFF6366F1)),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: const TextStyle(fontSize: 10, color: Colors.grey)),
                  Text(value, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _footer() {
    final isLast = _step == 1;
    return Row(
      children: [
        if (_step == 1 && _existingVisitorId == null)
          Expanded(
            child: OutlinedButton(
              onPressed: _submitting ? null : () => setState(() => _step = 0),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('Back'),
            ),
          ),
        if (_step == 1 && _existingVisitorId == null) const SizedBox(width: 12),
        Expanded(
          flex: 2,
          child: ElevatedButton.icon(
            onPressed: _submitting
                ? null
                : isLast
                    ? _submit
                    : _goToSchedule,
            icon: _submitting
                ? const SizedBox(
                    width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : Icon(isLast
                    ? (_isSelfRegister ? Icons.send : Icons.check_circle_outline)
                    : Icons.arrow_forward),
            label: Text(
              _submitting
                  ? 'Working…'
                  : isLast
                      ? (_isSelfRegister ? 'Create & Send Link' : 'Schedule & Issue Pass')
                      : 'Next: Schedule',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF6366F1),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              elevation: 0,
            ),
          ),
        ),
      ],
    );
  }

  // ── Small shared field helpers ──────────────────────────────────────────────
  Widget? _buildPhoneSuffixIcon(bool isDark) {
    if (_isCheckingVisitor) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF6366F1)),
        ),
      );
    }
    if (_matchedVisitor != null) {
      return const Tooltip(
        message: 'Existing profile verified',
        child: Icon(Icons.check_circle, color: Color(0xFF10B981), size: 20),
      );
    }
    return null;
  }

  Widget _matchedVisitorCard(bool isDark) {
    if (_matchedVisitor == null) return const SizedBox.shrink();
    final name = (_matchedVisitor!['visitorName'] ?? _matchedVisitor!['name'] ?? 'Registered Visitor').toString();
    final org = (_matchedVisitor!['organization'] ?? _matchedVisitor!['companyName'] ?? '').toString();
    final photo = _matchedVisitor!['photoUrl'] ?? _matchedVisitor!['photo'] ?? _matchedVisitor!['avatar'];

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFEEF2FF),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: const Color(0xFF6366F1).withValues(alpha: 0.35),
          width: 1.2,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          AppUi.avatar(photo, name, radius: 21, color: const Color(0xFF6366F1)),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'EXISTING PROFILE FOUND',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF059669),
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  name,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (org.isNotEmpty) ...[
                  const SizedBox(height: 1),
                  Text(
                    org,
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                const SizedBox(height: 3),
                Row(
                  children: [
                    Icon(
                      _hasFaceEnrolled ? Icons.check_circle_rounded : Icons.warning_amber_rounded,
                      size: 13,
                      color: _hasFaceEnrolled ? const Color(0xFF10B981) : const Color(0xFFD97706),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        _hasFaceEnrolled
                            ? 'Biometric Face Ready for Turnstiles'
                            : 'Face Registration Pending (Selfie required)',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: _hasFaceEnrolled ? const Color(0xFF10B981) : const Color(0xFFD97706),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (widget.existingVisitor == null) ...[
            const SizedBox(width: 6),
            InkWell(
              onTap: _clearMatchedVisitor,
              borderRadius: BorderRadius.circular(16),
              child: Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: isDark ? Colors.white12 : Colors.black.withValues(alpha: 0.06),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.close_rounded,
                  size: 15,
                  color: isDark ? Colors.white70 : const Color(0xFF64748B),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _sectionLabel(String text, bool isDark) => Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.8,
          color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
        ),
      );

  InputDecoration _decoration(String label, IconData icon, bool isDark, {Widget? suffixIcon}) => InputDecoration(
        labelText: label,
        prefixIcon: Padding(
          padding: const EdgeInsets.only(left: 12, right: 10),
          child: Icon(icon, size: 19, color: const Color(0xFF6366F1)),
        ),
        prefixIconConstraints: const BoxConstraints(minWidth: 42, minHeight: 42),
        suffixIcon: suffixIcon,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFF6366F1), width: 1.5),
        ),
        filled: true,
        fillColor: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
      );

  Widget _field({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    required bool isDark,
    bool enabled = true,
    TextInputType? keyboardType,
    Widget? suffixIcon,
    String? Function(String?)? validator,
  }) {
    return TextFormField(
      controller: controller,
      enabled: enabled,
      keyboardType: keyboardType,
      textCapitalization:
          keyboardType == TextInputType.phone || keyboardType == TextInputType.emailAddress
              ? TextCapitalization.none
              : TextCapitalization.words,
      decoration: _decoration(label, icon, isDark, suffixIcon: suffixIcon),
      validator: validator,
    );
  }
}

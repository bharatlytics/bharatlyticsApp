import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../../providers/vms_provider.dart';
import 'share_registration_link_sheet.dart';
import 'visitor_face_capture.dart';

class VisitorFormSheet extends StatefulWidget {
  final Map<String, dynamic>? visitor;
  final void Function(Map<String, dynamic> visitor)? onSaved;

  const VisitorFormSheet({super.key, this.visitor, this.onSaved});

  static void show(
    BuildContext context, {
    Map<String, dynamic>? visitor,
    void Function(Map<String, dynamic> visitor)? onSaved,
  }) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => VisitorFormSheet(visitor: visitor, onSaved: onSaved),
    );
  }

  @override
  State<VisitorFormSheet> createState() => _VisitorFormSheetState();
}

class _VisitorFormSheetState extends State<VisitorFormSheet> {
  final _formKey = GlobalKey<FormState>();

  late TextEditingController _nameCtrl;
  late TextEditingController _phoneCtrl;
  late TextEditingController _emailCtrl;
  late TextEditingController _orgCtrl;
  late TextEditingController _notesCtrl;

  String _category = 'Client / Business Guest';
  bool _submitting = false;
  String? _errorMessage;

  Map<String, dynamic>? _matchedExistingVisitor;
  bool _isCheckingPhone = false;
  Timer? _phoneDebounce;

  /// New profile: photo to submit. Edit: photo already enrolled this session.
  Uint8List? _faceBytes;

  Future<void> _captureFace() async {
    final c = await captureVisitorFace(
      context,
      name: _nameCtrl.text,
      visitor: isEditing ? widget.visitor : null,
    );
    if (c == null || !mounted) return;
    final match = c.existingVisitor;
    setState(() {
      if (match != null) {
        _errorMessage = 'This face is already registered as ${match['visitorName']}. '
            'Edit that profile instead of creating a duplicate.';
        _faceBytes = null;
      } else {
        _faceBytes = c.bytes;
        _errorMessage = null;
      }
    });
    if (isEditing && match == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Face enrolled for gate access'), backgroundColor: Color(0xFF10B981)),
      );
    }
  }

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

  bool get isEditing => widget.visitor != null;

  @override
  void initState() {
    super.initState();
    final v = widget.visitor;
    _nameCtrl = TextEditingController(text: (v?['visitorName'] ?? v?['name'] ?? '').toString());
    _phoneCtrl = TextEditingController(text: (v?['phone'] ?? v?['visitorMobile'] ?? '').toString());
    _emailCtrl = TextEditingController(text: (v?['email'] ?? v?['visitorEmail'] ?? '').toString());
    _orgCtrl = TextEditingController(text: (v?['organization'] ?? v?['companyName'] ?? '').toString());
    _notesCtrl = TextEditingController(text: (v?['notes'] ?? v?['purpose'] ?? '').toString());

    final cat = (v?['visitorCategory'] ?? '').toString();
    if (_categories.contains(cat)) {
      _category = cat;
    }

    if (!isEditing) {
      _phoneCtrl.addListener(_onPhoneChanged);
    }
  }

  @override
  void dispose() {
    _phoneDebounce?.cancel();
    if (!isEditing) {
      _phoneCtrl.removeListener(_onPhoneChanged);
    }
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _orgCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  void _onPhoneChanged() {
    if (isEditing) return;
    final digits = _phoneCtrl.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 10) {
      if (_matchedExistingVisitor != null) {
        setState(() => _matchedExistingVisitor = null);
      }
      return;
    }

    _phoneDebounce?.cancel();
    _phoneDebounce = Timer(const Duration(milliseconds: 300), () async {
      if (!mounted) return;
      final vmsProv = context.read<VmsProvider>();
      final local = vmsProv.findRegisteredVisitorByPhone(digits);
      if (local != null && mounted) {
        setState(() => _matchedExistingVisitor = local);
        return;
      }
      setState(() => _isCheckingPhone = true);
      try {
        final res = await vmsProv.lookupVisitorByContact(phone: digits);
        if (mounted && res['exists'] == true && res['visitor'] is Map) {
          setState(() {
            _matchedExistingVisitor = Map<String, dynamic>.from(res['visitor'] as Map);
          });
        }
      } finally {
        if (mounted) setState(() => _isCheckingPhone = false);
      }
    });
  }

  Future<void> _handleSubmit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    final vmsProv = context.read<VmsProvider>();

    try {
      if (isEditing) {
        final visitorId = (widget.visitor!['_id'] ?? widget.visitor!['id']).toString();
        // PUT replaces the profile; start from the server copy so fields this
        // form doesn't edit (ID proof, type, belongings) are kept.
        final full = await vmsProv.fetchVisitorProfile(visitorId);
        if (full == null) {
          if (mounted) {
            setState(() {
              _errorMessage = 'Could not load the latest profile. Check the connection and try again.';
              _submitting = false;
            });
          }
          return;
        }
        final payload = {
          ...VmsProvider.visitorProfilePayload(full),
          'purpose': _notesCtrl.text.trim(),
          'name': _nameCtrl.text.trim(),
          'visitorName': _nameCtrl.text.trim(),
          'phone': _phoneCtrl.text.trim(),
          'visitorMobile': _phoneCtrl.text.trim(),
          'email': _emailCtrl.text.trim(),
          'organization': _orgCtrl.text.trim(),
          'visitorCategory': _category,
          'notes': _notesCtrl.text.trim(),
        };

        final res = await vmsProv.updateVisitor(visitorId, payload);
        if (mounted) {
          if (res['success'] == true) {
            Navigator.pop(context);
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Visitor profile updated successfully'),
                backgroundColor: Color(0xFF10B981),
              ),
            );
            widget.onSaved?.call({'_id': visitorId, ...payload});
          } else {
            setState(() {
              _errorMessage = res['error']?.toString() ?? 'Failed to update visitor';
              _submitting = false;
            });
          }
        }
      } else {
        // Authoritative server check as well
        final lookup = await vmsProv.lookupVisitorByContact(
          phone: _phoneCtrl.text.trim(),
          email: _emailCtrl.text.trim().isNotEmpty ? _emailCtrl.text.trim() : null,
        );
        if (lookup['exists'] == true && lookup['visitor'] is Map) {
          final matched = Map<String, dynamic>.from(lookup['visitor'] as Map);
          final matchedName = matched['visitorName'] ?? matched['name'] ?? 'existing visitor';
          if (mounted) {
            setState(() {
              _errorMessage =
                  'A visitor with this contact already exists ($matchedName). Edit that profile instead of creating a duplicate.';
              _submitting = false;
            });
          }
          return;
        }

        final res = await vmsProv.createVisitor(
          name: _nameCtrl.text.trim(),
          phone: _phoneCtrl.text.trim(),
          email: _emailCtrl.text.trim(),
          organization: _orgCtrl.text.trim(),
          category: _category,
          notes: _notesCtrl.text.trim(),
          photoBase64: _faceBytes != null ? base64Encode(_faceBytes!) : null,
        );

        if (mounted) {
          if (res['success'] == true) {
            final visitorMap = res['visitor'] is Map ? Map<String, dynamic>.from(res['visitor'] as Map) : null;
            final passCode = res['passCode']?.toString() ?? visitorMap?['passCode']?.toString();
            final name = _nameCtrl.text.trim();
            final phone = _phoneCtrl.text.trim();

            Navigator.pop(context);
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Visitor profile created successfully'),
                backgroundColor: Color(0xFF10B981),
              ),
            );
            if (widget.onSaved != null && visitorMap != null) {
              widget.onSaved!(visitorMap);
            }

            // No face captured here: offer the self-registration link via WhatsApp / SMS.
            if (_faceBytes == null) {
              ShareRegistrationLinkSheet.show(
                context,
                visitorName: name,
                visitorMobile: phone,
                passCode: passCode,
                link: res['selfRegistrationLink']?.toString(),
                isNewlyRegistered: true,
              );
            }
          } else if (res['isDuplicate'] == true) {
            // Nothing was saved; the server's message names the existing record.
            setState(() {
              _errorMessage = res['error']?.toString() ??
                  'A visitor with these details already exists. Edit that profile instead.';
              _submitting = false;
            });
          } else {
            setState(() {
              _errorMessage = res['error']?.toString() ?? 'Failed to create visitor';
              _submitting = false;
            });
          }
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
          _submitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        top: 12,
        left: 20,
        right: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Drag Indicator
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Title Row
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEEF2FF),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      isEditing ? Icons.edit_note_rounded : Icons.person_add_alt_1_rounded,
                      color: const Color(0xFF4338CA),
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isEditing ? 'Edit Visitor Profile' : 'Register New Visitor',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          isEditing ? 'Update contact & organization details' : 'Save profile for fast pass issuance',
                          style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Color(0xFF94A3B8)),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              if (_errorMessage != null) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF1F2),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFDA4AF)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline_rounded, color: Color(0xFFE11D48), size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: const TextStyle(color: Color(0xFFBE123C), fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],

              // Full Name
              TextFormField(
                controller: _nameCtrl,
                textCapitalization: TextCapitalization.words,
                decoration: _inputDecoration(
                  label: 'Full Name *',
                  hint: 'e.g. Anand Mahindra',
                  icon: Icons.person_outline_rounded,
                ),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) return 'Visitor name is required';
                  if (val.trim().length < 2) return 'Enter a valid name';
                  return null;
                },
              ),
              const SizedBox(height: 12),

              // Phone Number
              TextFormField(
                controller: _phoneCtrl,
                keyboardType: TextInputType.phone,
                decoration: _inputDecoration(
                  label: 'Mobile Number *',
                  hint: '10-digit mobile number',
                  icon: Icons.phone_outlined,
                  prefixText: '+91 ',
                  suffixIcon: _isCheckingPhone
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF6366F1)),
                          ),
                        )
                      : _matchedExistingVisitor != null
                          ? const Icon(Icons.info_outline, color: Color(0xFFD97706), size: 20)
                          : null,
                ),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) return 'Mobile number is required';
                  final digits = val.replaceAll(RegExp(r'[^0-9]'), '');
                  if (digits.length < 10) return 'Enter a valid 10-digit mobile number';
                  return null;
                },
              ),
              if (_matchedExistingVisitor != null) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline, size: 16, color: Color(0xFFD97706)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Profile exists: ${_matchedExistingVisitor!['visitorName'] ?? _matchedExistingVisitor!['name'] ?? 'Visitor'} (${_matchedExistingVisitor!['organization'] ?? _matchedExistingVisitor!['companyName'] ?? 'Guest'}).',
                          style: const TextStyle(fontSize: 11, color: Color(0xFF92400E), fontWeight: FontWeight.w600),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            final v = _matchedExistingVisitor!;
                            _nameCtrl.text = (v['visitorName'] ?? v['name'] ?? '').toString();
                            _emailCtrl.text = (v['email'] ?? v['visitorEmail'] ?? '').toString();
                            _orgCtrl.text = (v['organization'] ?? v['companyName'] ?? '').toString();
                            final cat = (v['visitorCategory'] ?? '').toString();
                            if (_categories.contains(cat)) _category = cat;
                          });
                        },
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text('Auto-fill', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFFB45309))),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),

              // Email Address
              TextFormField(
                controller: _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: _inputDecoration(
                  label: 'Email Address (Optional)',
                  hint: 'visitor@company.com',
                  icon: Icons.mail_outline_rounded,
                ),
                validator: (val) {
                  if (val != null && val.trim().isNotEmpty && !val.contains('@')) {
                    return 'Enter a valid email address';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),

              // Organization / Company
              TextFormField(
                controller: _orgCtrl,
                textCapitalization: TextCapitalization.words,
                decoration: _inputDecoration(
                  label: 'Organization / Company',
                  hint: 'e.g. Tata Consultancy Services',
                  icon: Icons.business_outlined,
                ),
              ),
              const SizedBox(height: 12),

              // Visitor Category Dropdown
              DropdownButtonFormField<String>(
                initialValue: _category,
                decoration: _inputDecoration(
                  label: 'Visitor Category',
                  hint: 'Select category',
                  icon: Icons.category_outlined,
                ),
                items: _categories
                    .map((cat) => DropdownMenuItem(
                          value: cat,
                          child: Text(cat, style: const TextStyle(fontSize: 13)),
                        ))
                    .toList(),
                onChanged: (val) {
                  if (val != null) setState(() => _category = val);
                },
              ),
              const SizedBox(height: 12),

              // Notes / Purpose
              TextFormField(
                controller: _notesCtrl,
                maxLines: 2,
                decoration: _inputDecoration(
                  label: 'Notes / Context (Optional)',
                  hint: 'e.g. VIP client meeting, NDA on file',
                  icon: Icons.note_outlined,
                ),
              ),
              const SizedBox(height: 12),

              // Face: optional when creating (else the visitor self-registers),
              // enrolled immediately when editing.
              VisitorFaceTile(
                bytes: _faceBytes,
                enrolled: isEditing && VmsProvider.visitorHasFace(widget.visitor),
                onCapture: _submitting ? null : _captureFace,
              ),
              const SizedBox(height: 22),

              // Submit Button
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF4338CA),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  elevation: 0,
                ),
                onPressed: _submitting ? null : _handleSubmit,
                child: _submitting
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : Text(
                        isEditing ? 'Save Changes' : 'Register Visitor',
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  InputDecoration _inputDecoration({
    required String label,
    required String hint,
    required IconData icon,
    String? prefixText,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixText: prefixText,
      prefixStyle: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF1E293B)),
      prefixIcon: Icon(icon, size: 20, color: const Color(0xFF64748B)),
      suffixIcon: suffixIcon,
      labelStyle: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
      hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
      filled: true,
      fillColor: const Color(0xFFF8FAFC),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFF6366F1), width: 1.5),
      ),
    );
  }
}

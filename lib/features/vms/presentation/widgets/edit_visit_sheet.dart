import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../../../models/vms_visit_model.dart';
import '../../../../providers/vms_provider.dart';

class EditVisitSheet extends StatefulWidget {
  final VmsVisitModel visit;

  const EditVisitSheet({super.key, required this.visit});

  static void show(BuildContext context, VmsVisitModel visit) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => EditVisitSheet(visit: visit),
    );
  }

  @override
  State<EditVisitSheet> createState() => _EditVisitSheetState();
}

class _EditVisitSheetState extends State<EditVisitSheet> {
  final _formKey = GlobalKey<FormState>();

  late TextEditingController _purposeCtrl;
  late TextEditingController _assetsCtrl;
  late TextEditingController _vehicleCtrl;

  late DateTime _arrivalDate;
  late TimeOfDay _arrivalTime;
  double _durationHours = 2.0;
  String _lunchPreference = 'none';

  bool _submitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final v = widget.visit;
    _purposeCtrl = TextEditingController(text: v.purpose);
    _assetsCtrl = TextEditingController(text: v.belongings ?? '');
    _vehicleCtrl = TextEditingController(text: v.vehicleNumber ?? '');

    _arrivalDate = v.expectedArrival ?? DateTime.now();
    _arrivalTime = v.expectedArrival != null
        ? TimeOfDay.fromDateTime(v.expectedArrival!)
        : TimeOfDay.now();

    if (v.expectedArrival != null && v.expectedDeparture != null) {
      final diff = v.expectedDeparture!.difference(v.expectedArrival!).inMinutes / 60.0;
      if (diff > 0.5 && diff < 12) {
        _durationHours = diff;
      }
    }

    _lunchPreference = v.lunchPreference ?? 'none';
  }

  @override
  void dispose() {
    _purposeCtrl.dispose();
    _assetsCtrl.dispose();
    _vehicleCtrl.dispose();
    super.dispose();
  }

  DateTime get _combinedArrival => DateTime(
        _arrivalDate.year,
        _arrivalDate.month,
        _arrivalDate.day,
        _arrivalTime.hour,
        _arrivalTime.minute,
      );

  DateTime get _combinedDeparture => _combinedArrival.add(
        Duration(minutes: (_durationHours * 60).round()),
      );

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _arrivalDate,
      firstDate: DateTime.now().subtract(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 90)),
    );
    if (picked != null) {
      setState(() => _arrivalDate = picked);
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _arrivalTime,
    );
    if (picked != null) {
      setState(() => _arrivalTime = picked);
    }
  }

  Future<void> _handleSubmit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    final payload = <String, dynamic>{
      'purpose': _purposeCtrl.text.trim(),
      'expectedArrival': _combinedArrival.toIso8601String(),
      'expectedDeparture': _combinedDeparture.toIso8601String(),
      'durationHours': _durationHours,
      'lunchPreference': _lunchPreference,
      if (_assetsCtrl.text.trim().isNotEmpty) 'declaredAssets': _assetsCtrl.text.trim(),
      if (_assetsCtrl.text.trim().isNotEmpty) 'belongings': _assetsCtrl.text.trim(),
      if (_vehicleCtrl.text.trim().isNotEmpty) 'vehicleNumber': _vehicleCtrl.text.trim(),
    };

    try {
      final res = await context.read<VmsProvider>().updateVisit(widget.visit.id, payload);
      if (mounted) {
        if (res['success'] == true) {
          Navigator.pop(context);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Visit updated successfully'),
              backgroundColor: Color(0xFF10B981),
            ),
          );
        } else {
          setState(() {
            _errorMessage = res['error']?.toString() ?? 'Failed to update visit';
            _submitting = false;
          });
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

              // Header
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEEF2FF),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.edit_calendar_rounded, color: Color(0xFF4338CA), size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Edit Scheduled Visit',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          'Visitor: ${widget.visit.visitorName}',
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

              // Purpose
              TextFormField(
                controller: _purposeCtrl,
                textCapitalization: TextCapitalization.sentences,
                decoration: _inputDecoration(
                  label: 'Meeting Purpose *',
                  hint: 'e.g. Annual Audit & System Review',
                  icon: Icons.flag_outlined,
                ),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) return 'Purpose is required';
                  return null;
                },
              ),
              const SizedBox(height: 12),

              // Date & Time Row
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: _pickDate,
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.calendar_today_rounded, size: 16, color: Color(0xFF64748B)),
                            const SizedBox(width: 8),
                            Text(
                              DateFormat('d MMM yyyy').format(_arrivalDate),
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: InkWell(
                      onTap: _pickTime,
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.access_time_rounded, size: 16, color: Color(0xFF64748B)),
                            const SizedBox(width: 8),
                            Text(
                              _arrivalTime.format(context),
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Duration Slider
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Expected Window Duration',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF475569)),
                        ),
                        Text(
                          '${_durationHours.toStringAsFixed(1)} hours',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Color(0xFF4338CA)),
                        ),
                      ],
                    ),
                    Slider(
                      value: _durationHours,
                      min: 0.5,
                      max: 8.0,
                      divisions: 15,
                      activeColor: const Color(0xFF4338CA),
                      onChanged: (v) => setState(() => _durationHours = v),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Assets / Belongings
              TextFormField(
                controller: _assetsCtrl,
                decoration: _inputDecoration(
                  label: 'Declared Assets (Optional)',
                  hint: 'e.g. Laptop Lenovo, Toolkit',
                  icon: Icons.inventory_2_outlined,
                ),
              ),
              const SizedBox(height: 12),

              // Vehicle Number
              TextFormField(
                controller: _vehicleCtrl,
                textCapitalization: TextCapitalization.characters,
                decoration: _inputDecoration(
                  label: 'Vehicle Number (Optional)',
                  hint: 'e.g. DL 01 AB 1234',
                  icon: Icons.directions_car_outlined,
                ),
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
                    : const Text(
                        'Update Visit',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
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
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: Icon(icon, size: 20, color: const Color(0xFF64748B)),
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

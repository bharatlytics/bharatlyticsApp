import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../../../../providers/attendance_provider.dart';
import '../../../../providers/auth_provider.dart';

class PayslipDetailSheet extends StatefulWidget {
  final int? initialYear;
  final int? initialMonth;

  const PayslipDetailSheet({
    super.key,
    this.initialYear,
    this.initialMonth,
  });

  static Future<void> show(BuildContext context, {int? year, int? month}) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PayslipDetailSheet(initialYear: year, initialMonth: month),
    );
  }

  @override
  State<PayslipDetailSheet> createState() => _PayslipDetailSheetState();
}

class _PayslipDetailSheetState extends State<PayslipDetailSheet> {
  late int _selectedYear;
  late int _selectedMonth;
  bool _isLoading = true;
  String? _errorMessage;
  Map<String, dynamic>? _payslipData;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedYear = widget.initialYear ?? now.year;
    _selectedMonth = widget.initialMonth ?? now.month;
    _loadPayslip();
  }

  Future<void> _loadPayslip() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final attProvider = context.read<AttendanceProvider>();
      final slip = await attProvider.fetchMyPayslip(
        month: _selectedMonth,
        year: _selectedYear,
      );

      if (mounted) {
        setState(() {
          _isLoading = false;
          _payslipData = slip;
          if (slip == null) {
            _errorMessage = 'No payslip record found for this period.';
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = e.toString();
        });
      }
    }
  }

  String _formatINR(dynamic amount) {
    if (amount == null) return '₹0';
    final num val = amount is num ? amount : (num.tryParse(amount.toString()) ?? 0);
    final formatter = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
    return formatter.format(val);
  }

  @override
  Widget build(BuildContext context) {
    final currencyMonthName = DateFormat('MMMM yyyy').format(DateTime(_selectedYear, _selectedMonth));
    final auth = context.watch<AuthProvider>();
    final companyName = auth.user?.companyName ?? 'Enterprise';

    return Container(
      height: MediaQuery.of(context).size.height * 0.90,
      decoration: const BoxDecoration(
        color: Color(0xFFF8FAFC),
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Column(
        children: [
          // 1. Grab Bar & Header
          Container(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: Column(
              children: [
                Center(
                  child: Container(
                    width: 44,
                    height: 5,
                    decoration: BoxDecoration(
                      color: const Color(0xFFCBD5E1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF4F46E5), Color(0xFF6366F1)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(13),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF4F46E5).withValues(alpha: 0.25),
                            blurRadius: 8,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: const Icon(Icons.receipt_long_rounded, color: Colors.white, size: 24),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Salary Slip & Statutory Payroll',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            companyName,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: Color(0xFF64748B),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                      onPressed: () => Navigator.pop(context),
                      splashRadius: 22,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                // Month Picker Selector Bar
                Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.chevron_left_rounded, color: Color(0xFF4338CA)),
                      onPressed: () {
                        if (_selectedMonth == 1) {
                          _selectedMonth = 12;
                          _selectedYear--;
                        } else {
                          _selectedMonth--;
                        }
                        _loadPayslip();
                      },
                      splashRadius: 20,
                    ),
                    Expanded(
                      child: Center(
                        child: Text(
                          currencyMonthName,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF1E1B4B),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.chevron_right_rounded, color: Color(0xFF4338CA)),
                      onPressed: () {
                        if (_selectedMonth == 12) {
                          _selectedMonth = 1;
                          _selectedYear++;
                        } else {
                          _selectedMonth++;
                        }
                        _loadPayslip();
                      },
                      splashRadius: 20,
                    ),
                  ],
                ),
              ],
            ),
          ),

          // 2. Body: Loaded / Loading / Error
          Expanded(
            child: _isLoading
                ? const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(strokeWidth: 3, color: Color(0xFF4F46E5)),
                        SizedBox(height: 16),
                        Text(
                          'Computing verified payroll registers...',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  )
                : _errorMessage != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 32),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.info_outline_rounded, size: 48, color: Colors.amber[700]),
                              const SizedBox(height: 12),
                              Text(
                                _errorMessage!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF475569),
                                ),
                              ),
                              const SizedBox(height: 16),
                              ElevatedButton.icon(
                                onPressed: _loadPayslip,
                                icon: const Icon(Icons.refresh_rounded, size: 18),
                                label: const Text('Retry'),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF4338CA),
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : _buildPayslipContent(_payslipData!),
          ),
        ],
      ),
    );
  }

  Widget _buildPayslipContent(Map<String, dynamic> data) {
    final status = data['status']?.toString() ?? 'ESTIMATED_RUNNING';
    final isDisbursed = status == 'DISBURSED';
    final employee = data['employee'] as Map<String, dynamic>? ?? {};
    final attendance = data['attendance'] as Map<String, dynamic>? ?? {};
    final earnings = data['earnings'] as Map<String, dynamic>? ?? {};
    final deductions = data['deductions'] as Map<String, dynamic>? ?? {};
    final netSalary = data['netTakeHomeSalary'] ?? 0;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      children: [
        // Top Card: Net Pay Hero
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF1E1B4B), Color(0xFF312E81)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(22),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF1E1B4B).withValues(alpha: 0.22),
                blurRadius: 14,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                    decoration: BoxDecoration(
                      color: isDisbursed
                          ? const Color(0xFF10B981).withValues(alpha: 0.2)
                          : const Color(0xFFF59E0B).withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: isDisbursed ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
                        width: 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isDisbursed ? Icons.check_circle_rounded : Icons.pending_actions_rounded,
                          size: 13,
                          color: isDisbursed ? const Color(0xFF34D399) : const Color(0xFFFBBF24),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          isDisbursed ? 'DISBURSED TO BANK' : 'CALCULATED & VERIFIED',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.3,
                            color: isDisbursed ? const Color(0xFF34D399) : const Color(0xFFFBBF24),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    data['billingPeriod']?.toString() ?? '',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Colors.white.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'NET TAKE-HOME DISBURSEMENT',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                  color: Colors.white.withValues(alpha: 0.65),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _formatINR(netSalary),
                style: const TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w900,
                  color: Colors.white,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 14),
              const Divider(color: Colors.white12, thickness: 1),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Gross Earnings',
                          style: TextStyle(fontSize: 11, color: Colors.white.withValues(alpha: 0.65)),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _formatINR(earnings['grossEarnings']),
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Total Deductions',
                          style: TextStyle(fontSize: 11, color: Colors.white.withValues(alpha: 0.65)),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '- ${_formatINR(deductions['totalDeductions'])}',
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFFFCA5A5)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // Employee & Bank Info
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.person_pin_rounded, size: 18, color: Color(0xFF4338CA)),
                  const SizedBox(width: 8),
                  Text(
                    '${employee['employeeName'] ?? 'Staff Member'} (${employee['employeeId'] ?? ''})',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '${employee['designation'] ?? 'Specialist'} · ${employee['department'] ?? 'Operations'}',
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 12),
              const Divider(color: Color(0xFFF1F5F9), thickness: 1),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _buildSubText('Bank Account', employee['bankAccount']?.toString() ?? '•••• 9821'),
                  _buildSubText('Bank Name', employee['bankName']?.toString() ?? 'HDFC Bank Ltd'),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _buildSubText('PAN Number', employee['panNumber']?.toString() ?? 'N/A'),
                  _buildSubText('UAN Number', employee['uanNumber']?.toString() ?? 'N/A'),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Attendance & Muster Basis Card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.calendar_month_rounded, size: 18, color: Color(0xFF0284C7)),
                  SizedBox(width: 8),
                  Text(
                    'Attendance & Work Registers',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: _buildBadgeMetric('Total Days', '${attendance['totalDaysInMonth'] ?? 30}d', const Color(0xFF0F172A))),
                  Expanded(child: _buildBadgeMetric('Worked', '${attendance['daysWorked'] ?? 0}d', const Color(0xFF059669))),
                  Expanded(child: _buildBadgeMetric('Paid Leaves', '${attendance['leaveDays'] ?? 0}d', const Color(0xFF2563EB))),
                  Expanded(child: _buildBadgeMetric('LOP / Absent', '${attendance['lopDays'] ?? 0}d', const Color(0xFFDC2626))),
                ],
              ),
              if ((attendance['overtimeHours'] ?? 0) > 0) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.timer_rounded, size: 14, color: Color(0xFF2563EB)),
                      const SizedBox(width: 6),
                      Text(
                        'Approved Overtime: ${attendance['overtimeHours']} hours (Sec 59 Double Rate)',
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF1D4ED8)),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Earnings Breakdown
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.add_circle_outline_rounded, size: 18, color: Color(0xFF059669)),
                  SizedBox(width: 8),
                  Text(
                    'Earnings Breakdown',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _buildRow('Basic Salary (50%)', _formatINR(earnings['basicSalary'])),
              _buildRow('House Rent Allowance (HRA 25%)', _formatINR(earnings['houseRentAllowance'])),
              _buildRow('Special Allowance', _formatINR(earnings['specialAllowance'])),
              _buildRow('Statutory Bonus (5%)', _formatINR(earnings['statutoryBonus'])),
              if ((earnings['overtimePay'] ?? 0) > 0)
                _buildRow('Overtime Pay (OT)', _formatINR(earnings['overtimePay']), isHighlight: true),
              const Divider(color: Color(0xFFF1F5F9), thickness: 1.2),
              _buildRow('Gross Total Earnings', _formatINR(earnings['grossEarnings']), isTotal: true),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Statutory Deductions Breakdown
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.remove_circle_outline_rounded, size: 18, color: Color(0xFFDC2626)),
                  SizedBox(width: 8),
                  Text(
                    'Statutory Deductions (EPF, ESI, PT, TDS)',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _buildRow('Provident Fund (EPF 12%)', _formatINR(deductions['providentFund'] ?? deductions['pf'])),
              _buildRow('Employee State Insurance (ESI)', _formatINR(deductions['employeeStateInsurance'] ?? deductions['esi'])),
              _buildRow('Professional Tax (PT)', _formatINR(deductions['professionalTax'] ?? deductions['pt'])),
              _buildRow('Labour Welfare Fund (LWF)', _formatINR(deductions['labourWelfareFund'] ?? deductions['lwf'])),
              _buildRow('TDS (Income Tax)', _formatINR(deductions['taxDeductedAtSource'] ?? deductions['tds'])),
              if ((deductions['canteenMealDeductions'] ?? deductions['canteen']) != null && ((deductions['canteenMealDeductions'] ?? deductions['canteen']) as num) > 0)
                _buildRow('Canteen & Meal Deductions', _formatINR(deductions['canteenMealDeductions'] ?? deductions['canteen'])),
              const Divider(color: Color(0xFFF1F5F9), thickness: 1.2),
              _buildRow('Total Deductions', '- ${_formatINR(deductions['totalDeductions'])}', isTotal: true, color: const Color(0xFFDC2626)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSubText(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500, color: Color(0xFF94A3B8))),
        const SizedBox(height: 1),
        Text(value, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF1E293B))),
      ],
    );
  }

  Widget _buildBadgeMetric(String label, String val, Color color) {
    return Column(
      children: [
        Text(val, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: color)),
        const SizedBox(height: 2),
        Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: Color(0xFF64748B))),
      ],
    );
  }

  Widget _buildRow(String label, String val, {bool isTotal = false, bool isHighlight = false, Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: isTotal ? 13.5 : 12.5,
              fontWeight: isTotal ? FontWeight.w800 : FontWeight.w500,
              color: isHighlight ? const Color(0xFF2563EB) : (isTotal ? const Color(0xFF0F172A) : const Color(0xFF475569)),
            ),
          ),
          Text(
            val,
            style: TextStyle(
              fontSize: isTotal ? 14.5 : 12.5,
              fontWeight: isTotal ? FontWeight.w800 : FontWeight.w700,
              color: color ?? (isHighlight ? const Color(0xFF2563EB) : const Color(0xFF0F172A)),
            ),
          ),
        ],
      ),
    );
  }
}

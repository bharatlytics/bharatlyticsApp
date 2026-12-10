import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../models/vms_visit_model.dart';
import '../../../../providers/auth_provider.dart';
import '../../../../providers/vms_provider.dart';
import 'digital_pass_sheet.dart';
import 'guard_override_dialog.dart';
import 'edit_visit_sheet.dart';

class VisitCard extends StatelessWidget {
  final VmsVisitModel visit;

  const VisitCard({super.key, required this.visit});

  Future<void> _makeCall(BuildContext context, String rawPhone) async {
    final cleanPhone = rawPhone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (cleanPhone.isEmpty) return;
    final uri = Uri.parse('tel:$cleanPhone');
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
      } else {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open dialer: $e')),
        );
      }
    }
  }

  Future<void> _shareOnWhatsApp(BuildContext context) async {
    final passCode = visit.passCode ?? visit.id;
    final passUrl = visit.passLink ?? 'https://app.bharatlytics.com/blgroup/vms/pass/$passCode';
    final arrivalStr = visit.expectedArrival != null
        ? DateFormat('EEE, d MMM yyyy - hh:mm a').format(visit.expectedArrival!)
        : 'Today';

    final message = '🏛️ *Bharatlytics VMS - Digital Visitor Pass*\n\n'
        '👤 *Visitor:* ${visit.visitorName}\n'
        '🏢 *Organization:* ${visit.organization.isNotEmpty ? visit.organization : "Guest"}\n'
        '👨‍💼 *Host:* ${visit.hostEmployeeName}\n'
        '🕒 *Scheduled Arrival:* $arrivalStr\n'
        '🎫 *Pass Code:* `$passCode`\n'
        '🔗 *Digital Pass Link:* $passUrl\n\n'
        'Show this pass code or QR at the gate kiosk for entry.';

    final cleanDigits = visit.visitorMobile.replaceAll(RegExp(r'[^0-9]'), '');
    final phone = cleanDigits.length == 10 ? '91$cleanDigits' : cleanDigits;

    final whatsappNative = Uri.parse(
      phone.isNotEmpty
          ? 'whatsapp://send?phone=$phone&text=${Uri.encodeComponent(message)}'
          : 'whatsapp://send?text=${Uri.encodeComponent(message)}',
    );
    final whatsappWeb = Uri.parse(
      phone.isNotEmpty
          ? 'https://api.whatsapp.com/send?phone=$phone&text=${Uri.encodeComponent(message)}'
          : 'https://api.whatsapp.com/send?text=${Uri.encodeComponent(message)}',
    );

    try {
      if (await canLaunchUrl(whatsappNative)) {
        await launchUrl(whatsappNative, mode: LaunchMode.externalApplication);
      } else if (await canLaunchUrl(whatsappWeb)) {
        await launchUrl(whatsappWeb, mode: LaunchMode.externalApplication);
      } else {
        await Share.share(message, subject: 'Visitor Pass - ${visit.visitorName}');
      }
    } catch (_) {
      await Share.share(message, subject: 'Visitor Pass - ${visit.visitorName}');
    }
  }

  void _showExtendDialog(BuildContext context) {
    final formKey = GlobalKey<FormState>();
    double hours = 1.0;
    final reasonController = TextEditingController(text: 'Meeting extended by host');

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          return AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.more_time, color: Color(0xFF6366F1)),
                SizedBox(width: 8),
                Text('Extend Visit Window', style: TextStyle(fontSize: 18)),
              ],
            ),
            content: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Extending stay for ${visit.visitorName} (${visit.organization})',
                    style: const TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                  const SizedBox(height: 16),
                  const Text('Additional Duration', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [0.5, 1.0, 2.0, 4.0].map((h) {
                      final selected = hours == h;
                      return ChoiceChip(
                        label: Text(h == 0.5 ? '30m' : '${h.toInt()}h'),
                        selected: selected,
                        onSelected: (val) {
                          if (val) setState(() => hours = h);
                        },
                        selectedColor: const Color(0xFF6366F1).withValues(alpha: 0.2),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: reasonController,
                    decoration: InputDecoration(
                      labelText: 'Reason for extension',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      isDense: true,
                    ),
                    validator: (val) => val == null || val.trim().isEmpty ? 'Required' : null,
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () async {
                  if (formKey.currentState?.validate() != true) return;
                  Navigator.pop(ctx);
                  final prov = Provider.of<VmsProvider>(context, listen: false);
                  final res = await prov.extendVisit(
                    visit.id,
                    additionalHours: hours,
                    reason: reasonController.text,
                  );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(res['message'] ?? res['error'] ?? 'Updated'),
                        backgroundColor: res['success'] == true
                            ? const Color(0xFF10B981)
                            : const Color(0xFFEF4444),
                      ),
                    );
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF6366F1),
                  foregroundColor: Colors.white,
                ),
                child: const Text('Extend'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _handleApproveExit(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.meeting_room_rounded, color: Color(0xFF10B981), size: 22),
            SizedBox(width: 8),
            Text('Authorize Visitor Exit', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ],
        ),
        content: Text(
          'Grant exit clearance for ${visit.visitorName}? Security and reception will be authorized to complete checkout.',
          style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF10B981),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Authorize Exit'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final prov = Provider.of<VmsProvider>(context, listen: false);
    final res = await prov.approveExit(visit.id);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message'] ?? res['error'] ?? 'Exit authorized'),
          backgroundColor: res['success'] == true ? const Color(0xFF10B981) : const Color(0xFFEF4444),
        ),
      );
    }
  }

  Future<void> _handleCheckIn(BuildContext context, {bool guardOverride = false}) async {
    final prov = Provider.of<VmsProvider>(context, listen: false);
    final res = await prov.checkInVisit(visit.id, guardOverride: guardOverride);
    if (!context.mounted) return;

    if (res['success'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message'] ?? 'Visitor checked in'),
          backgroundColor: const Color(0xFF10B981),
        ),
      );
      return;
    }

    // Offer a guard override when the gate blocks entry on pending NDA/SOP compliance.
    if (res['code'] == 'COMPLIANCE_PENDING' && !guardOverride) {
      final missing = (res['missingRequirements'] is List)
          ? (res['missingRequirements'] as List).join(', ')
          : 'NDA / SOP';
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Compliance Pending', style: TextStyle(fontSize: 17)),
          content: Text(
            'Gate clearance is blocked because $missing is not yet completed. '
            'Do you want to override and check the visitor in as a security guard?',
            style: const TextStyle(fontSize: 13),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(ctx);
                _handleCheckIn(context, guardOverride: true);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFF59E0B),
                foregroundColor: Colors.white,
              ),
              child: const Text('Guard Override'),
            ),
          ],
        ),
      );
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res['error']?.toString() ?? 'Check-in failed'),
        backgroundColor: const Color(0xFFEF4444),
      ),
    );
  }

  Future<void> _handleCheckOut(BuildContext context) async {
    final prov = Provider.of<VmsProvider>(context, listen: false);
    final res = await checkOutWithGuardOverride(
      context,
      visitorName: visit.visitorName,
      checkOut: (reason) => prov.checkOutVisit(
        visit.id,
        guardOverride: reason != null,
        guardOverrideReason: reason,
      ),
    );
    if (!context.mounted) return;

    if (res['success'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message'] ?? 'Visitor checked out'),
          backgroundColor: const Color(0xFF10B981),
        ),
      );
      return;
    }
    if (res['overrideCancelled'] == true) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res['error']?.toString() ?? 'Check-out failed'),
        backgroundColor: const Color(0xFFEF4444),
      ),
    );
  }

  void _confirmCancelVisit(BuildContext context) {
    final reasonController = TextEditingController(text: 'Cancelled by host');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.cancel_outlined, color: Color(0xFFE11D48), size: 22),
            SizedBox(width: 8),
            Text('Cancel Scheduled Visit', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Are you sure you want to cancel the scheduled visit for ${visit.visitorName}?',
              style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonController,
              decoration: InputDecoration(
                labelText: 'Reason for cancellation',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Keep Visit', style: TextStyle(color: Color(0xFF64748B))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFE11D48),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              final prov = context.read<VmsProvider>();
              final res = await prov.cancelVisit(visit.id, reason: reasonController.text);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(res['message'] ?? res['error'] ?? 'Visit cancelled'),
                    backgroundColor: res['success'] == true ? const Color(0xFF10B981) : const Color(0xFFE11D48),
                  ),
                );
              }
            },
            child: const Text('Cancel Visit', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final rbac = context.read<AuthProvider>().rbac;

    final timeFormatter = DateFormat('hh:mm a');
    final dateFormatter = DateFormat('d MMM');

    String timingText = 'Scheduled';
    if (visit.isCheckedIn && visit.actualArrival != null) {
      timingText = 'In ${timeFormatter.format(visit.actualArrival!)}';
    } else if (visit.isCheckedOut && visit.actualDeparture != null) {
      timingText = 'Out ${timeFormatter.format(visit.actualDeparture!)}';
    } else if (visit.expectedArrival != null) {
      timingText = '${dateFormatter.format(visit.expectedArrival!)}, ${timeFormatter.format(visit.expectedArrival!)}';
    }

    final rawPass = visit.passCode ?? (visit.id.length > 8 ? visit.id.substring(0, 8).toUpperCase() : visit.id);

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: visit.isOverstayed
              ? const Color(0xFFEF4444).withValues(alpha: 0.5)
              : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
          width: visit.isOverstayed ? 1.2 : 0.8,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.15 : 0.02),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: InkWell(
        onTap: () => DigitalPassSheet.show(context, visit),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Overstay banner if applicable (compact)
              if (visit.isOverstayed) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  margin: const EdgeInsets.only(bottom: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEF4444).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xFFEF4444).withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.warning_amber_rounded, size: 12, color: Color(0xFFEF4444)),
                      const SizedBox(width: 4),
                      Text(
                        'Overstay Alert (+${visit.overstayMinutes}m past departure)',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFFEF4444),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              // Row 1: Avatar + Name + Status + Actions (Call & WhatsApp)
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // Compact Avatar (resolves relative image URLs, initials fallback)
                  AppUi.avatar(visit.photoUrl ?? visit.gatePhotoUrl, visit.visitorName, radius: 17),
                  const SizedBox(width: 8),

                  // Name & Status
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                visit.visitorName,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 6),
                            // Compact Status Pill
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: visit.statusColor.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: visit.statusColor.withValues(alpha: 0.35),
                                  width: 0.7,
                                ),
                              ),
                              child: Text(
                                visit.displayStatus,
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.bold,
                                  color: visit.statusColor,
                                ),
                              ),
                            ),
                            if (visit.isCheckedIn && visit.hostExitApproved) ...[
                              const SizedBox(width: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF10B981).withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: const Text(
                                  'Exit Cleared',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF059669),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        // Organization & Purpose in one compact line
                        Text(
                          '${visit.organization.isNotEmpty ? visit.organization : "Guest"} • ${visit.purpose}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 11,
                            color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),

                  // Single overflow menu — the ONE place for all actions.
                  // (No duplicate inline call/WhatsApp icons.)
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.more_vert, size: 18),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onSelected: (value) {
                      if (value == 'pass') {
                        DigitalPassSheet.show(context, visit);
                      } else if (value == 'whatsapp') {
                        _shareOnWhatsApp(context);
                      } else if (value == 'edit') {
                        EditVisitSheet.show(context, visit);
                      } else if (value == 'cancel') {
                        _confirmCancelVisit(context);
                      } else if (value == 'extend') {
                        _showExtendDialog(context);
                      } else if (value == 'approve_exit') {
                        _handleApproveExit(context);
                      } else if (value == 'checkin') {
                        _handleCheckIn(context);
                      } else if (value == 'checkout') {
                        _handleCheckOut(context);
                      } else if (value == 'call' && visit.visitorMobile.isNotEmpty) {
                        _makeCall(context, visit.visitorMobile);
                      }
                    },
                    itemBuilder: (ctx) => [
                      const PopupMenuItem(
                        value: 'pass',
                        height: 40,
                        child: Row(
                          children: [
                            Icon(Icons.qr_code, size: 16, color: Color(0xFF6366F1)),
                            SizedBox(width: 10),
                            Text('View Digital Pass', style: TextStyle(fontSize: 12.5)),
                          ],
                        ),
                      ),
                      if (visit.isScheduled || visit.isPendingApproval) ...[
                        const PopupMenuItem(
                          value: 'edit',
                          height: 40,
                          child: Row(
                            children: [
                              Icon(Icons.edit_outlined, size: 16, color: Color(0xFF4338CA)),
                              SizedBox(width: 10),
                              Text('Edit Visit Details', style: TextStyle(fontSize: 12.5)),
                            ],
                          ),
                        ),
                      ],
                      if (visit.visitorMobile.isNotEmpty)
                        const PopupMenuItem(
                          value: 'call',
                          height: 40,
                          child: Row(
                            children: [
                              Icon(Icons.call, size: 16, color: Color(0xFF10B981)),
                              SizedBox(width: 10),
                              Text('Call Visitor', style: TextStyle(fontSize: 12.5)),
                            ],
                          ),
                        ),
                      const PopupMenuItem(
                        value: 'whatsapp',
                        height: 40,
                        child: Row(
                          children: [
                            Icon(Icons.chat, size: 16, color: Color(0xFF25D366)),
                            SizedBox(width: 10),
                            Text('Share via WhatsApp', style: TextStyle(fontSize: 12.5)),
                          ],
                        ),
                      ),
                      if (visit.isScheduled || visit.isPendingApproval) ...[
                        const PopupMenuItem(
                          value: 'cancel',
                          height: 40,
                          child: Row(
                            children: [
                              Icon(Icons.cancel_outlined, size: 16, color: Color(0xFFE11D48)),
                              SizedBox(width: 10),
                              Text('Cancel Visit', style: TextStyle(fontSize: 12.5, color: Color(0xFFE11D48))),
                            ],
                          ),
                        ),
                      ],
                          if ((visit.isCheckedIn || visit.isScheduled) && rbac.canExtend(visit)) ...[
                            const PopupMenuItem(
                              value: 'extend',
                              height: 36,
                              child: Row(
                                children: [
                                  Icon(Icons.more_time, size: 15, color: Color(0xFFF59E0B)),
                                  SizedBox(width: 8),
                                  Text('Extend Window', style: TextStyle(fontSize: 12)),
                                ],
                              ),
                            ),
                          ],
                          if (visit.isCheckedIn && !visit.hostExitApproved && rbac.canApproveExit(visit)) ...[
                            const PopupMenuItem(
                              value: 'approve_exit',
                              height: 36,
                              child: Row(
                                children: [
                                  Icon(Icons.meeting_room_outlined, size: 15, color: Color(0xFF10B981)),
                                  SizedBox(width: 8),
                                  Text('Authorize Exit', style: TextStyle(fontSize: 12)),
                                ],
                              ),
                            ),
                          ],
                          // Gate check-in for approved/scheduled visitors not yet on-site.
                          if ((visit.isScheduled ||
                                  visit.status == 'approved' ||
                                  visit.status == 'pending_approval') &&
                              rbac.canCheckIn(visit)) ...[
                            const PopupMenuItem(
                              value: 'checkin',
                              height: 36,
                              child: Row(
                                children: [
                                  Icon(Icons.login, size: 15, color: Color(0xFF10B981)),
                                  SizedBox(width: 8),
                                  Text('Check In', style: TextStyle(fontSize: 12)),
                                ],
                              ),
                            ),
                          ],
                          // Gate check-out for visitors currently on-site.
                          if (visit.isCheckedIn && rbac.canCheckOut(visit)) ...[
                            const PopupMenuItem(
                              value: 'checkout',
                              height: 40,
                              child: Row(
                                children: [
                                  Icon(Icons.logout, size: 16, color: Color(0xFF64748B)),
                                  SizedBox(width: 10),
                                  Text('Check Out', style: TextStyle(fontSize: 12.5)),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                ],
              ),

              const SizedBox(height: 6),

              // Row 2: Pass Code Pill + Timing Text (Strictly bounded so NO overflow)
              Row(
                children: [
                  // Pass Code Pill (Flexible with ellipsis)
                  Flexible(
                    flex: 1,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: isDark ? Colors.black.withValues(alpha: 0.3) : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.qr_code, size: 11, color: Color(0xFF6366F1)),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(
                              rawPass,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF6366F1),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(width: 8),

                  // Timing (Flexible with ellipsis)
                  Flexible(
                    flex: 1,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.access_time,
                          size: 11,
                          color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                        ),
                        const SizedBox(width: 3),
                        Flexible(
                          child: Text(
                            timingText,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

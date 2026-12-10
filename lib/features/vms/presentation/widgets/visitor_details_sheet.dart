import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../providers/vms_provider.dart';
import 'new_visit_sheet.dart';
import 'share_registration_link_sheet.dart';
import 'visit_share.dart';
import 'visitor_face_capture.dart';
import 'visitor_form_sheet.dart';

class VisitorDetailsSheet extends StatelessWidget {
  final Map<String, dynamic> visitor;

  const VisitorDetailsSheet({super.key, required this.visitor});

  static void show(BuildContext context, Map<String, dynamic> visitor) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => VisitorDetailsSheet(visitor: visitor),
    );
  }

  Future<void> _makeCall(BuildContext context, String phone) async {
    final cleanPhone = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (cleanPhone.isEmpty) return;
    final uri = Uri.parse('tel:$cleanPhone');
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
      }
    } catch (_) {}
  }

  Future<void> _sendWhatsApp(BuildContext context, String phone, String name) async {
    final clean = phone.replaceAll(RegExp(r'[^0-9]'), '');
    if (clean.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No valid phone number for WhatsApp')),
      );
      return;
    }
    final msg = 'Hello $name, this is regarding your visit.';
    final success = await VisitShare.openWhatsApp(phone: phone, message: msg);
    if (!success && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not open WhatsApp. Please ensure WhatsApp is installed.'),
          backgroundColor: Color(0xFFE11D48),
        ),
      );
    }
  }

  void _confirmDelete(BuildContext context, String visitorId, String name) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.delete_outline_rounded, color: Color(0xFFE11D48), size: 22),
            SizedBox(width: 8),
            Text('Remove Visitor', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          ],
        ),
        content: Text(
          'Are you sure you want to remove "$name" from the directory? Their past completed visit records will still be preserved for audit compliance.',
          style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel', style: TextStyle(color: Color(0xFF64748B))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFE11D48),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () async {
              Navigator.pop(ctx); // pop alert dialog
              final messenger = ScaffoldMessenger.of(context);
              final navigator = Navigator.of(context);
              final res = await context.read<VmsProvider>().deleteVisitor(visitorId);
              final ok = res['success'] == true;
              // Keep the profile open when the server refused (watchlisted, open visits).
              if (ok) navigator.pop();
              messenger.showSnackBar(
                SnackBar(
                  content: Text(ok
                      ? (res['message']?.toString() ?? 'Visitor removed')
                      : (res['error']?.toString() ?? 'Failed to delete visitor')),
                  backgroundColor: ok ? const Color(0xFF10B981) : const Color(0xFFE11D48),
                ),
              );
            },
            child: const Text('Remove', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vmsProv = context.watch<VmsProvider>();
    final visitorId = (visitor['_id'] ?? visitor['id'])?.toString() ?? '';
    final name = (visitor['visitorName'] ?? visitor['name'] ?? 'Visitor').toString();
    final phone = (visitor['phone'] ?? visitor['visitorMobile'] ?? '').toString();
    final email = (visitor['email'] ?? visitor['visitorEmail'] ?? '').toString();
    final org = (visitor['organization'] ?? visitor['companyName'] ?? '').toString();
    final category = (visitor['visitorCategory'] ?? 'Client / Business Guest').toString();
    final passCode = visitor['passCode']?.toString();
    // Live copy so a face enrolled from this sheet shows immediately.
    final live = vmsProv.allRegisteredVisitors
            .where((v) => (v['_id'] ?? v['id'])?.toString() == visitorId)
            .firstOrNull ??
        visitor;
    final hasFace = VmsProvider.visitorHasFace(live);

    // Past visits associated with this visitor
    final relatedVisits = vmsProv.rawVisits.where((v) {
      if (phone.isNotEmpty && v.visitorMobile == phone) return true;
      if (name.isNotEmpty && v.visitorName.toLowerCase() == name.toLowerCase()) return true;
      return false;
    }).toList();

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        top: 12,
        left: 20,
        right: 20,
        bottom: MediaQuery.of(context).padding.bottom + 20,
      ),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Drag indicator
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
          const SizedBox(height: 14),

          // Top Header & Actions
          Row(
            children: [
              AppUi.avatar(
                (visitor['photoUrl'] ?? visitor['photo'] ?? visitor['avatar'] ?? visitor['visitorPhoto'] ?? visitor['faceImage'] ?? visitor['imageUrl'])?.toString(),
                name,
                radius: 26,
                color: const Color(0xFF4338CA),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    if (org.isNotEmpty)
                      Text(
                        org,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64748B),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    const SizedBox(height: 3),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        category,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF475569),
                        ),
                      ),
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
          const SizedBox(height: 16),

          // Quick Action Bar: Call, WhatsApp, Edit, Delete
          Row(
            children: [
              if (phone.isNotEmpty) ...[
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      side: const BorderSide(color: Color(0xFFE2E8F0)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: const Icon(Icons.phone_rounded, size: 16, color: Color(0xFF10B981)),
                    label: const Text('Call', style: TextStyle(fontSize: 12, color: Color(0xFF0F172A), fontWeight: FontWeight.w700)),
                    onPressed: () => _makeCall(context, phone),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      side: const BorderSide(color: Color(0xFFE2E8F0)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16, color: Color(0xFF25D366)),
                    label: const Text('WhatsApp', style: TextStyle(fontSize: 12, color: Color(0xFF0F172A), fontWeight: FontWeight.w700)),
                    onPressed: () => _sendWhatsApp(context, phone, name),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  side: const BorderSide(color: Color(0xFFE2E8F0)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(Icons.edit_outlined, size: 16, color: Color(0xFF6366F1)),
                label: const Text('Edit', style: TextStyle(fontSize: 12, color: Color(0xFF0F172A), fontWeight: FontWeight.w700)),
                onPressed: () {
                  Navigator.pop(context);
                  VisitorFormSheet.show(context, visitor: visitor);
                },
              ),
              const SizedBox(width: 8),
              IconButton(
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFFFFF1F2),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Color(0xFFE11D48)),
                tooltip: 'Delete Profile',
                onPressed: () => _confirmDelete(context, visitorId, name),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Biometric Face Registration Status Banner
          if (!hasFace)
            Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF3C7),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, color: Color(0xFFD97706), size: 22),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Face Biometric Enrollment Pending',
                          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: Color(0xFF92400E)),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Turnstiles operate on Face Readers only. Capture their face here, or send a self-registration link.',
                          style: TextStyle(fontSize: 10.5, color: Color(0xFFB45309)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF4338CA),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      elevation: 0,
                    ),
                    onPressed: () async {
                      final c = await captureVisitorFace(context, name: name, visitor: visitor);
                      if (c != null && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Face enrolled for $name'), backgroundColor: const Color(0xFF10B981)),
                        );
                      }
                    },
                    child: const Text('Capture Face', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(height: 6),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF25D366),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      elevation: 0,
                    ),
                    onPressed: () {
                      ShareRegistrationLinkSheet.show(
                        context,
                        visitorName: name,
                        visitorMobile: phone,
                        passCode: passCode,
                        isNewlyRegistered: false,
                      );
                    },
                    child: const Text('Send Link', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                  ),
                    ],
                  ),
                ],
              ),
            )
          else
            Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFECFDF5),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFA7F3D0)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.verified_rounded, color: Color(0xFF059669), size: 18),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Biometric Enrolled: Face Reader Turnstile Ready',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF065F46)),
                    ),
                  ),
                ],
              ),
            ),

          // Contact Details Card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              children: [
                _buildInfoRow(Icons.phone_outlined, 'Mobile Number', phone.isNotEmpty ? '+91 $phone' : 'Not provided'),
                if (email.isNotEmpty) ...[
                  const Divider(height: 16, color: Color(0xFFE2E8F0)),
                  _buildInfoRow(Icons.mail_outline_rounded, 'Email Address', email),
                ],
                if (passCode != null && passCode.isNotEmpty) ...[
                  const Divider(height: 16, color: Color(0xFFE2E8F0)),
                  _buildInfoRow(Icons.qr_code_2_rounded, 'Assigned Pass Code', passCode),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Visit History Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'VISIT HISTORY',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF1E293B),
                  letterSpacing: 0.6,
                ),
              ),
              Text(
                '${relatedVisits.length} Records',
                style: const TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Visits List
          Expanded(
            child: relatedVisits.isEmpty
                ? Container(
                    padding: const EdgeInsets.all(24),
                    alignment: Alignment.center,
                    child: const Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.history_toggle_off_rounded, size: 36, color: Color(0xFFCBD5E1)),
                        SizedBox(height: 8),
                        Text(
                          'No scheduled visits yet for this visitor',
                          style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    itemCount: relatedVisits.length,
                    itemBuilder: (ctx, i) {
                      final v = relatedVisits[i];
                      final dateStr = v.expectedArrival != null
                          ? DateFormat('d MMM yyyy · hh:mm a').format(v.expectedArrival!)
                          : 'Scheduled';

                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: v.statusColor.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(Icons.event_available_rounded, size: 18, color: v.statusColor),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    v.purpose,
                                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                                  ),
                                  Text(
                                    'Host: ${v.hostEmployeeName} · $dateStr',
                                    style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                              decoration: BoxDecoration(
                                color: v.statusColor.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                v.displayStatus,
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w900,
                                  color: v.statusColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 12),

          // Primary Schedule Button
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF4338CA),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              elevation: 0,
            ),
            icon: const Icon(Icons.calendar_month_rounded, size: 18),
            label: const Text('Schedule New Visit', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
            onPressed: () {
              if (!hasFace) {
                showDialog(
                  context: context,
                  builder: (dlgCtx) => AlertDialog(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    title: const Row(
                      children: [
                        Icon(Icons.shield_outlined, color: Color(0xFFD97706), size: 22),
                        SizedBox(width: 8),
                        Text('Biometric Required', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                      ],
                    ),
                    content: Text(
                      'Turnstiles operate on automated Face Recognition Readers. "$name" has not registered their face photo yet.\n\nSend their self-registration link via WhatsApp or SMS so they can upload their face before arrival.',
                      style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569), height: 1.4),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () {
                          Navigator.pop(dlgCtx);
                          Navigator.pop(context);
                          NewVisitSheet.show(context, existingVisitor: visitor);
                        },
                        child: const Text('Host Override (Skip)', style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                      ),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF25D366),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        icon: const Icon(Icons.chat_bubble_rounded, size: 15),
                        label: const Text('Send WhatsApp Link', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                        onPressed: () {
                          Navigator.pop(dlgCtx);
                          ShareRegistrationLinkSheet.show(
                            context,
                            visitorName: name,
                            visitorMobile: phone,
                            passCode: passCode,
                            isNewlyRegistered: false,
                          );
                        },
                      ),
                    ],
                  ),
                );
                return;
              }
              Navigator.pop(context);
              NewVisitSheet.show(context, existingVisitor: visitor);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildInfoRow(IconData icon, String label, String value) {
    return Row(
      children: [
        Icon(icon, size: 16, color: const Color(0xFF64748B)),
        const SizedBox(width: 10),
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
        ),
        const Spacer(),
        Text(
          value,
          style: const TextStyle(fontSize: 12.5, color: Color(0xFF0F172A), fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}

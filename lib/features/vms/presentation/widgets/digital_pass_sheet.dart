import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:provider/provider.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../models/vms_visit_model.dart';
import '../../../../providers/auth_provider.dart';
import '../../../../providers/vms_provider.dart';
import 'edit_visit_sheet.dart';
import 'share_registration_link_sheet.dart';
import 'visit_share.dart';

class DigitalPassSheet extends StatelessWidget {
  final VmsVisitModel visit;

  const DigitalPassSheet({super.key, required this.visit});

  static void show(BuildContext context, VmsVisitModel visit) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => DigitalPassSheet(visit: visit),
    );
  }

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

  void _copyToClipboard(BuildContext context, String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$label copied to clipboard'),
        duration: const Duration(seconds: 2),
        backgroundColor: const Color(0xFF10B981),
      ),
    );
  }

  String _getShareMessage(BuildContext context) {
    final passCode = visit.passCode ?? visit.id;
    final passUrl = visit.passLink ?? 'https://app.bharatlytics.com/blgroup/vms/pass/$passCode';
    final arrivalStr = visit.expectedArrival != null
        ? DateFormat('EEE, d MMM yyyy - hh:mm a').format(visit.expectedArrival!)
        : 'Today';

    final compName = context.read<AuthProvider>().user?.companyName ?? 'Enterprise';
    return '🏛️ *${compName.toUpperCase()} — Biometric Digital Visitor Pass*\n\n'
        '👤 *Visitor:* ${visit.visitorName}\n'
        '🏢 *Organization:* ${visit.organization.isNotEmpty ? visit.organization : "Guest"}\n'
        '👨‍💼 *Host:* ${visit.hostEmployeeName}\n'
        '🕒 *Scheduled Arrival:* $arrivalStr\n'
        '🎫 *Access Clearance ID:* `$passCode`\n'
        '🔗 *Digital Biometric Pass:* $passUrl\n\n'
        '⚡ *Turnstile Access:* Facility gates operate on automated Face Recognition Readers. Look at the camera reader for instant touchless clearance.';
  }

  Future<void> _shareOnWhatsApp(BuildContext context) async {
    final message = _getShareMessage(context);
    final ok = await VisitShare.openWhatsApp(
      phone: visit.visitorMobile,
      message: message,
    );
    if (!ok && context.mounted) {
      Share.share(message, subject: 'Visitor Pass - ${visit.visitorName}');
    }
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
              Navigator.pop(context); // Close the digital pass sheet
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

  void _sharePassGeneric(BuildContext context) {
    final text = _getShareMessage(context);
    Share.share(text, subject: 'Visitor Pass - ${visit.visitorName}');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final passCode = visit.passCode ?? (visit.id.length > 8 ? visit.id.substring(0, 8).toUpperCase() : visit.id);
    final hasPhoto = (visit.photoUrl != null && visit.photoUrl!.isNotEmpty) ||
        (visit.gatePhotoUrl != null && visit.gatePhotoUrl!.isNotEmpty);

    final dateFormat = DateFormat('EEE, d MMM yyyy');
    final timeFormat = DateFormat('hh:mm a');

    final arrivalDate = visit.expectedArrival != null
        ? dateFormat.format(visit.expectedArrival!)
        : 'Today';
    final arrivalTime = visit.expectedArrival != null
        ? timeFormat.format(visit.expectedArrival!)
        : 'Immediate';
    final departureTime = visit.expectedDeparture != null
        ? timeFormat.format(visit.expectedDeparture!)
        : 'Open Window';

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: EdgeInsets.only(
        top: 10,
        left: 16,
        right: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Drag handle
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.black12,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 10),

            // Sheet title & close button (compact)
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF6366F1).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.badge_outlined, color: Color(0xFF6366F1), size: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Digital Visitor Pass',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.2,
                        ),
                      ),
                      Text(
                        'Verified Entry Credential',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 11,
                          color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                if (visit.isScheduled || visit.isPendingApproval) ...[
                  IconButton(
                    tooltip: 'Edit Visit',
                    icon: const Icon(Icons.edit_outlined, size: 18, color: Color(0xFF6366F1)),
                    onPressed: () {
                      Navigator.pop(context);
                      EditVisitSheet.show(context, visit);
                    },
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                  const SizedBox(width: 6),
                  PopupMenuButton<String>(
                    tooltip: 'More actions',
                    icon: const Icon(Icons.more_vert, size: 20),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onSelected: (val) {
                      if (val == 'cancel') {
                        _confirmCancelVisit(context);
                      }
                    },
                    itemBuilder: (ctx) => [
                      const PopupMenuItem(
                        value: 'cancel',
                        height: 38,
                        child: Row(
                          children: [
                            Icon(Icons.cancel_outlined, size: 16, color: Color(0xFFE11D48)),
                            SizedBox(width: 8),
                            Text('Cancel Visit', style: TextStyle(fontSize: 12.5, color: Color(0xFFE11D48))),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 6),
                ],
                IconButton(
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: () => Navigator.pop(context),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Card Container (Pass Design - Compact)
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: isDark
                      ? [const Color(0xFF1E293B), const Color(0xFF0F172A)]
                      : [const Color(0xFFF8FAFC), const Color(0xFFEEF2F6)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
                  width: 1.0,
                ),
              ),
              child: Column(
                children: [
                  // Pass Header (Compact)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.business, size: 14, color: Color(0xFF6366F1)),
                            const SizedBox(width: 6),
                            Text(
                              visit.organization.isNotEmpty ? visit.organization : 'Corporate Guest',
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: const Color(0xFF6366F1),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: visit.statusColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: visit.statusColor.withValues(alpha: 0.4),
                              width: 0.8,
                            ),
                          ),
                          child: Text(
                            visit.displayStatus,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: visit.statusColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const Divider(height: 1, thickness: 1),

                  // Visitor Profile Block (Compact)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        AppUi.avatar(visit.photoUrl ?? visit.gatePhotoUrl, visit.visitorName,
                            radius: 20, color: const Color(0xFF6366F1)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                visit.visitorName,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${visit.visitorCategory} • Host: ${visit.hostEmployeeName}',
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
                      ],
                    ),
                  ),

                  // Schedule info grid (Compact)
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 14),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: isDark ? Colors.black.withValues(alpha: 0.25) : Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'DATE',
                                style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                  color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                arrivalDate,
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          width: 1,
                          height: 22,
                          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'WINDOW',
                                style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                  color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                '$arrivalTime - $departureTime',
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 12),

                  // Biometric Face Credential Card (Turnstile Face Reader Ready)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                    margin: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: hasPhoto ? const Color(0xFF10B981).withValues(alpha: 0.3) : const Color(0xFFF59E0B).withValues(alpha: 0.4),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: (hasPhoto ? const Color(0xFF10B981) : const Color(0xFFF59E0B)).withValues(alpha: 0.08),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Column(
                      children: [
                        // Biometric Portrait Frame with Scanner Reticle
                        Stack(
                          alignment: Alignment.center,
                          children: [
                            Container(
                              width: 104,
                              height: 104,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: hasPhoto ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
                                  width: 2.5,
                                ),
                              ),
                              padding: const EdgeInsets.all(3),
                              child: ClipOval(
                                child: hasPhoto
                                    ? AppUi.avatar(
                                        visit.photoUrl ?? visit.gatePhotoUrl,
                                        visit.visitorName,
                                        radius: 48,
                                        color: const Color(0xFF6366F1),
                                      )
                                    : Container(
                                        color: const Color(0xFFFEF3C7),
                                        child: const Icon(
                                          Icons.face_retouching_natural_rounded,
                                          size: 48,
                                          color: Color(0xFFD97706),
                                        ),
                                      ),
                              ),
                            ),
                            // Verified / Pending Biometric Badge at bottom right of portrait
                            Positioned(
                              bottom: 0,
                              right: 2,
                              child: Container(
                                padding: const EdgeInsets.all(4),
                                decoration: BoxDecoration(
                                  color: hasPhoto ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
                                  shape: BoxShape.circle,
                                  border: Border.all(color: Colors.white, width: 2),
                                ),
                                child: Icon(
                                  hasPhoto ? Icons.check_rounded : Icons.priority_high_rounded,
                                  size: 14,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),

                        // Biometric Status Tag
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: (hasPhoto ? const Color(0xFF10B981) : const Color(0xFFF59E0B)).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                hasPhoto ? Icons.sensor_occupied_rounded : Icons.warning_amber_rounded,
                                size: 13,
                                color: hasPhoto ? const Color(0xFF059669) : const Color(0xFFD97706),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                hasPhoto ? 'FACE READER TURNSTILE READY' : 'BIOMETRIC REGISTRATION PENDING',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.4,
                                  color: hasPhoto ? const Color(0xFF059669) : const Color(0xFFD97706),
                                ),
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 8),

                        // Clearance ID / Pass Code
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              passCode,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.5,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                            const SizedBox(width: 6),
                            InkWell(
                              onTap: () => _copyToClipboard(context, passCode, 'Pass Code'),
                              borderRadius: BorderRadius.circular(4),
                              child: const Padding(
                                padding: EdgeInsets.all(3.0),
                                child: Icon(Icons.copy, size: 15, color: Color(0xFF6366F1)),
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 3),
                        Text(
                          hasPhoto
                              ? 'Touchless Entry: Approach the face reader at turnstiles'
                              : 'Face selfie required before turnstile barrier clearance',
                          style: const TextStyle(fontSize: 10, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                          textAlign: TextAlign.center,
                        ),

                        if (!hasPhoto) ...[
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF25D366),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                elevation: 0,
                              ),
                              icon: const Icon(Icons.chat_bubble_outline_rounded, size: 14),
                              label: const Text('Send Face Registration Link', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                              onPressed: () {
                                ShareRegistrationLinkSheet.show(
                                  context,
                                  visitorName: visit.visitorName,
                                  visitorMobile: visit.visitorMobile,
                                  passCode: visit.passCode,
                                  isNewlyRegistered: false,
                                );
                              },
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),

                  // Purpose Details (Compact)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        const Icon(Icons.info_outline, size: 13, color: Color(0xFF6366F1)),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Purpose: ${visit.purpose}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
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
            ),
            const SizedBox(height: 14),

            // Action Buttons Row (WhatsApp as prominent primary button)
            Row(
              children: [
                // WhatsApp Primary Share Button
                Expanded(
                  flex: 3,
                  child: ElevatedButton.icon(
                    onPressed: () => _shareOnWhatsApp(context),
                    icon: const Icon(Icons.chat, size: 17, color: Colors.white),
                    label: const Text(
                      'WhatsApp',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF25D366), // Official WhatsApp Green
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      elevation: 0,
                    ),
                  ),
                ),
                const SizedBox(width: 8),

                // General Share icon button
                IconButton.filledTonal(
                  onPressed: () => _sharePassGeneric(context),
                  icon: const Icon(Icons.share, size: 18),
                  tooltip: 'Share Pass',
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xFF6366F1).withValues(alpha: 0.12),
                    foregroundColor: const Color(0xFF6366F1),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.all(11),
                  ),
                ),
                const SizedBox(width: 8),

                // Call button if phone exists
                if (visit.visitorMobile.isNotEmpty) ...[
                  IconButton.filledTonal(
                    onPressed: () => _makeCall(context, visit.visitorMobile),
                    icon: const Icon(Icons.phone, size: 18),
                    tooltip: 'Call Visitor',
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xFF10B981).withValues(alpha: 0.12),
                      foregroundColor: const Color(0xFF10B981),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.all(11),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],

                // Copy Link button
                IconButton.outlined(
                  onPressed: () => _copyToClipboard(
                    context,
                    visit.passLink ?? 'https://app.bharatlytics.com/blgroup/vms/pass/$passCode',
                    'Pass link',
                  ),
                  icon: const Icon(Icons.link, size: 18),
                  tooltip: 'Copy Link',
                  style: IconButton.styleFrom(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.all(11),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

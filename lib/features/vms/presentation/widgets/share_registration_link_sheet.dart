import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../../../core/config/app_config.dart';
import '../../../../providers/auth_provider.dart';
import 'visit_share.dart';

class ShareRegistrationLinkSheet extends StatelessWidget {
  final String visitorName;
  final String visitorMobile;
  final String? passCode;
  final String? link;
  final String? companyName;
  final String? hostName;
  final bool isNewlyRegistered;

  const ShareRegistrationLinkSheet({
    super.key,
    required this.visitorName,
    required this.visitorMobile,
    this.passCode,
    this.link,
    this.companyName,
    this.hostName,
    this.isNewlyRegistered = true,
  });

  static void show(
    BuildContext context, {
    required String visitorName,
    required String visitorMobile,
    String? passCode,
    String? link,
    String? companyName,
    String? hostName,
    bool isNewlyRegistered = true,
  }) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ShareRegistrationLinkSheet(
        visitorName: visitorName,
        visitorMobile: visitorMobile,
        passCode: passCode,
        link: link,
        companyName: companyName,
        hostName: hostName,
        isNewlyRegistered: isNewlyRegistered,
      ),
    );
  }

  String _resolveLink() {
    if (link != null && link!.isNotEmpty) return link!;
    final code = (passCode != null && passCode!.isNotEmpty) ? passCode! : 'REG-${visitorMobile.replaceAll(RegExp(r'[^0-9]'), '')}';
    return '${AppConfig.baseUrl}/vms/preregister/$code';
  }

  String _formatMessage(BuildContext context) {
    final auth = context.read<AuthProvider>();
    final resolvedCompany = companyName ?? auth.user?.companyName ?? 'Enterprise';
    final resolvedHost = hostName ?? auth.user?.linkedEmployeeName ?? auth.user?.name ?? 'Host Desk';
    final registrationLink = _resolveLink();

    return '🏛️ *${resolvedCompany.toUpperCase()} — Biometric Face Self-Registration*\n\n'
        'Hello ${visitorName.isNotEmpty ? visitorName : "Guest"},\n\n'
        'You have been invited for on-site access by *$resolvedHost*.\n'
        'Facility turnstiles operate exclusively on automated *Face Recognition Readers* (no physical passes or QR scanners).\n\n'
        'Please complete your one-time face photo registration & biometric visitor pass before arrival:\n'
        '📸 *Self-Registration Link:* $registrationLink\n\n'
        'Once uploaded, your biometric face credential will be instantly active for touchless turnstile gate clearance.';
  }

  void _copyLink(BuildContext context) {
    final regLink = _resolveLink();
    Clipboard.setData(ClipboardData(text: regLink));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Self-registration link copied to clipboard'),
        backgroundColor: Color(0xFF10B981),
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final registrationLink = _resolveLink();
    final message = _formatMessage(context);

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        top: 12,
        left: 20,
        right: 20,
        bottom: MediaQuery.of(context).padding.bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Drag indicator
          Center(
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : const Color(0xFFCBD5E1),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Header with biometric face badge
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: const Color(0xFF10B981).withValues(alpha: 0.3),
                  ),
                ),
                child: const Icon(
                  Icons.face_retouching_natural_rounded,
                  color: Color(0xFF10B981),
                  size: 26,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isNewlyRegistered ? 'Visitor Added Successfully' : 'Face Biometric Enrollment',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w900,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Send photo self-registration link to ${visitorName.isNotEmpty ? visitorName : "visitor"}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                        fontSize: 12,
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

          // Security Protocol / Face Reader Policy Banner
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF6366F1).withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: const Color(0xFF6366F1).withValues(alpha: 0.2),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.verified_user_rounded,
                  color: Color(0xFF6366F1),
                  size: 18,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Turnstiles operate on Biometric Face Readers only. Visits can only clear gate entry once the visitor completes their biometric photo enrollment.',
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.35,
                      color: isDark ? const Color(0xFFE2E8F0) : const Color(0xFF334155),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          // Link Preview & Copy
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
              ),
            ),
            child: Row(
              children: [
                const Icon(Icons.link_rounded, size: 18, color: Color(0xFF6366F1)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    registrationLink,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF4338CA),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                InkWell(
                  onTap: () => _copyLink(context),
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF6366F1).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.copy_rounded, size: 13, color: Color(0xFF6366F1)),
                        SizedBox(width: 4),
                        Text(
                          'Copy',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF6366F1),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),

          // Primary Action: Share on WhatsApp
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF25D366),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              elevation: 0,
            ),
            icon: const Icon(Icons.chat_bubble_rounded, size: 18),
            label: Text(
              'Send via WhatsApp to ${visitorMobile.isNotEmpty ? "+91 $visitorMobile" : "Visitor"}',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
            ),
            onPressed: () {
              VisitShare.sendWhatsApp(message, phone: visitorMobile);
            },
          ),

          const SizedBox(height: 8),

          // Secondary Actions Row: SMS and Share sheet
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    side: BorderSide(
                      color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
                    ),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: const Icon(Icons.sms_rounded, size: 16, color: Color(0xFF0284C7)),
                  label: const Text(
                    'Send SMS',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                  ),
                  onPressed: () {
                    VisitShare.sendSms(message, phone: visitorMobile);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    side: BorderSide(
                      color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
                    ),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: const Icon(Icons.share_rounded, size: 16, color: Color(0xFF6366F1)),
                  label: const Text(
                    'More Apps...',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                  ),
                  onPressed: () {
                    VisitShare.shareGeneric(message);
                  },
                ),
              ),
            ],
          ),

          const SizedBox(height: 8),

          // Done button
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              'Done',
              style: TextStyle(
                color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/widgets/secure_image.dart';
import '../../../../models/vms_visit_model.dart';
import '../../../../providers/auth_provider.dart';
import '../../../../providers/vms_provider.dart';

class ApprovalCard extends StatelessWidget {
  final VmsVisitModel visit;

  const ApprovalCard({super.key, required this.visit});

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

  void _showRejectDialog(BuildContext context) {
    final controller = TextEditingController(text: 'Not available for meeting');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.cancel_outlined, color: Color(0xFFEF4444)),
            SizedBox(width: 8),
            Text('Decline Visit Request', style: TextStyle(fontSize: 18)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Decline request from ${visit.visitorName} (${visit.organization})?',
              style: const TextStyle(fontSize: 13, color: Colors.grey),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: controller,
              decoration: InputDecoration(
                labelText: 'Reason for declining',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                isDense: true,
              ),
              maxLines: 2,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              final prov = Provider.of<VmsProvider>(context, listen: false);
              final res = await prov.rejectVisit(visit.id, controller.text);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(res['message'] ?? res['error'] ?? 'Visit declined'),
                    backgroundColor: res['success'] == true
                        ? const Color(0xFFEF4444)
                        : const Color(0xFF64748B),
                  ),
                );
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              foregroundColor: Colors.white,
            ),
            child: const Text('Decline'),
          ),
        ],
      ),
    );
  }

  void _handleApprove(BuildContext context) async {
    final prov = Provider.of<VmsProvider>(context, listen: false);
    final res = await prov.approveVisit(visit.id);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message'] ?? res['error'] ?? 'Visit approved!'),
          backgroundColor: res['success'] == true
              ? const Color(0xFF10B981)
              : const Color(0xFFEF4444),
        ),
      );
    }
  }

  String _getWaitDuration() {
    final time = visit.waitingSince ?? visit.createdAt ?? visit.expectedArrival;
    if (time == null) return '';
    final diff = DateTime.now().difference(time);
    if (diff.isNegative || diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ${diff.inMinutes % 60}m ago';
    return '${diff.inDays}d ago';
  }

  void _showPhotoPreview(BuildContext context, String? photoUrl, String name) {
    if (photoUrl == null || photoUrl.isEmpty) return;
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.5),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                alignment: Alignment.topRight,
                children: [
                  SecureImage(
                    url: photoUrl,
                    fit: BoxFit.contain,
                    fallback: Container(
                      padding: const EdgeInsets.all(40),
                      color: Colors.white,
                      child: const Icon(Icons.broken_image_rounded, size: 48, color: Colors.grey),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                    style: IconButton.styleFrom(backgroundColor: Colors.black45),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              name,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMetaChip(IconData icon, String text, bool isDark) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 10.5, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
        const SizedBox(width: 3),
        Text(
          text,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final rbac = context.read<AuthProvider>().rbac;
    final canDecide = rbac.canApprove(visit);
    final timeFormatter = DateFormat('hh:mm a');
    final dateFormatter = DateFormat('d MMM');

    final arrivalText = visit.expectedArrival != null
        ? '${dateFormatter.format(visit.expectedArrival!)}, ${timeFormatter.format(visit.expectedArrival!)}'
        : 'Immediate Gate Arrival';
    final waitDuration = _getWaitDuration();
    final effectivePhoto = visit.gatePhotoUrl ?? visit.photoUrl;

    final hasExtraLogistics = (visit.vehicleNumber != null && visit.vehicleNumber!.trim().isNotEmpty) ||
        (visit.passCode != null && visit.passCode!.trim().isNotEmpty) ||
        (visit.buildingZone != null && visit.buildingZone!.trim().isNotEmpty) ||
        (visit.belongings != null && visit.belongings!.trim().isNotEmpty);

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4.5),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: const Color(0xFFF59E0B).withValues(alpha: 0.35),
          width: 1.1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.035),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(11, 9, 11, 9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── 1. Compact Header Bar: Status Badge, Wait Time, Arrival Time ──
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.hourglass_top_rounded, size: 10, color: Color(0xFFD97706)),
                      SizedBox(width: 3),
                      Text(
                        'GATE APPROVAL REQUIRED',
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.3,
                          color: Color(0xFFB45309),
                        ),
                      ),
                    ],
                  ),
                ),
                if (visit.isWalkin) ...[
                  const SizedBox(width: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'Walk-in',
                      style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
                    ),
                  ),
                ],
                if (waitDuration.isNotEmpty) ...[
                  const SizedBox(width: 5),
                  Text(
                    '• $waitDuration',
                    style: const TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFD97706),
                    ),
                  ),
                ],
                const Spacer(),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.schedule_rounded, size: 10.5, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                    const SizedBox(width: 3),
                    Text(
                      arrivalText,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 7),

            // ── 2. Visitor Identity Row (Avatar + Details + Call Action) ──
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                GestureDetector(
                  onTap: () => _showPhotoPreview(context, effectivePhoto, visit.visitorName),
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: const Color(0xFFFDE68A), width: 1.2),
                    ),
                    child: AppUi.avatar(
                      effectivePhoto,
                      visit.visitorName,
                      radius: 19,
                      color: const Color(0xFF4338CA),
                    ),
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              visit.visitorName,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                                color: isDark ? Colors.white : const Color(0xFF0F172A),
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              visit.visitorCategory.isNotEmpty ? visit.visitorCategory : 'Visitor',
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w600,
                                color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              visit.organization.isNotEmpty ? visit.organization : "Guest",
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155),
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (visit.visitorMobile.isNotEmpty) ...[
                            Text(
                              ' • ',
                              style: TextStyle(
                                fontSize: 10,
                                color: isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8),
                              ),
                            ),
                            Flexible(
                              child: Text(
                                visit.visitorMobile,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w500,
                                  color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                if (visit.visitorMobile.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  InkWell(
                    onTap: () => _makeCall(context, visit.visitorMobile),
                    borderRadius: BorderRadius.circular(16),
                    child: Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: const Color(0xFFDCFCE7),
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0xFFBBF7D0)),
                      ),
                      child: const Icon(Icons.phone_in_talk_rounded, size: 14, color: Color(0xFF16A34A)),
                    ),
                  ),
                ],
              ],
            ),

            // ── 3. Compact Integrated Meta Panel (Host, Purpose & Logistics) ──
            Container(
              margin: const EdgeInsets.only(top: 7),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Row 1: Host Employee Info
                  Row(
                    children: [
                      const Icon(Icons.person_pin_rounded, size: 12, color: Color(0xFF4338CA)),
                      const SizedBox(width: 4),
                      Text(
                        'Host: ',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w500,
                          color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                        ),
                      ),
                      Flexible(
                        child: Text(
                          visit.hostEmployeeName.trim().isNotEmpty
                              ? visit.hostEmployeeName
                              : 'Direct Facility Visitor',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (visit.hostDepartment != null && visit.hostDepartment!.trim().isNotEmpty) ...[
                        const SizedBox(width: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEEF2FF),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(
                            visit.hostDepartment!,
                            style: const TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF4338CA),
                            ),
                          ),
                        ),
                      ],
                      if (visit.hostEmail != null && visit.hostEmail!.isNotEmpty) ...[
                        const SizedBox(width: 4),
                        Tooltip(
                          message: visit.hostEmail!,
                          child: const Icon(Icons.mail_outline_rounded, size: 11, color: Color(0xFF94A3B8)),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  // Row 2: Purpose & Inline Logistics (Vehicle, Pass Code)
                  Row(
                    children: [
                      Icon(Icons.assignment_outlined, size: 11, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          'Purpose: ${visit.purpose.trim().isNotEmpty ? visit.purpose : "General Visit"}',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (visit.vehicleNumber != null && visit.vehicleNumber!.trim().isNotEmpty) ...[
                        const SizedBox(width: 6),
                        _buildMetaChip(Icons.directions_car_filled_rounded, visit.vehicleNumber!, isDark),
                      ],
                      if (visit.passCode != null && visit.passCode!.trim().isNotEmpty) ...[
                        const SizedBox(width: 6),
                        _buildMetaChip(Icons.confirmation_number_outlined, '#${visit.passCode}', isDark),
                      ],
                    ],
                  ),
                  // Row 3: Building Zone / Belongings (if present)
                  if (hasExtraLogistics &&
                      ((visit.buildingZone != null && visit.buildingZone!.trim().isNotEmpty) ||
                          (visit.belongings != null && visit.belongings!.trim().isNotEmpty))) ...[
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        if (visit.buildingZone != null && visit.buildingZone!.trim().isNotEmpty)
                          _buildMetaChip(Icons.apartment_rounded, 'Zone: ${visit.buildingZone}', isDark),
                        if ((visit.buildingZone != null && visit.buildingZone!.trim().isNotEmpty) &&
                            (visit.belongings != null && visit.belongings!.trim().isNotEmpty))
                          const SizedBox(width: 8),
                        if (visit.belongings != null && visit.belongings!.trim().isNotEmpty)
                          Flexible(
                            child: _buildMetaChip(Icons.work_outline_rounded, 'Items: ${visit.belongings}', isDark),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),

            // ── 4. Compact Action Buttons (Decline / Approve Entry) ──
            const SizedBox(height: 7),
            if (canDecide)
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 33,
                      child: OutlinedButton.icon(
                        onPressed: () => _showRejectDialog(context),
                        icon: const Icon(Icons.close_rounded, size: 14),
                        label: const Text('Decline', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFDC2626),
                          backgroundColor: const Color(0xFFFEF2F2),
                          side: const BorderSide(color: Color(0xFFFECACA), width: 1.1),
                          padding: EdgeInsets.zero,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 33,
                      child: ElevatedButton.icon(
                        onPressed: () => _handleApprove(context),
                        icon: const Icon(Icons.check_circle_rounded, size: 14),
                        label: const Text('Approve Entry', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF059669),
                          foregroundColor: Colors.white,
                          elevation: 0.5,
                          padding: EdgeInsets.zero,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                  ),
                ],
              )
            else
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 8),
                decoration: BoxDecoration(
                  color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.03),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.lock_outline, size: 11, color: Color(0xFF94A3B8)),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        'Awaiting host decision — view only',
                        style: TextStyle(
                          fontSize: 10,
                          color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

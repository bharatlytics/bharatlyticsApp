import 'package:flutter/material.dart';

class StatusPill extends StatelessWidget {
  final String label;
  final String status; // 'online', 'offline', 'warning', 'critical', 'active', 'pending', 'present'
  final IconData? icon;

  const StatusPill({
    super.key,
    required this.label,
    required this.status,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    Color bg;
    Color fg;
    Color dot;

    switch (status.toLowerCase()) {
      case 'online':
      case 'active':
      case 'checked_in':
      case 'present':
      case 'operational':
        bg = const Color(0xFFECFDF5);
        fg = const Color(0xFF047857);
        dot = const Color(0xFF10B981);
        break;
      case 'warning':
      case 'degraded':
      case 'pre_registered':
      case 'pending':
      case 'late':
        bg = const Color(0xFFFFFBEB);
        fg = const Color(0xFFB45309);
        dot = const Color(0xFFF59E0B);
        break;
      case 'critical':
      case 'offline':
      case 'overstay':
      case 'rejected':
      case 'outage':
        bg = const Color(0xFFFEF2F2);
        fg = const Color(0xFFB91C1C);
        dot = const Color(0xFFEF4444);
        break;
      default:
        bg = const Color(0xFFF1F5F9);
        fg = const Color(0xFF475569);
        dot = const Color(0xFF94A3B8);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: dot.withOpacity(0.25), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 4),
          ] else ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: dot,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

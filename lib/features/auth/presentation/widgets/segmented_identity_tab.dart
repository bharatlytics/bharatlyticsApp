import 'package:flutter/material.dart';

class SegmentedIdentityTab extends StatelessWidget {
  final String activeMode;
  final ValueChanged<String> onModeChanged;

  const SegmentedIdentityTab({
    super.key,
    required this.activeMode,
    required this.onModeChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 1.0),
      ),
      padding: const EdgeInsets.all(3.0),
      child: Row(
        children: [
          _buildTabItem('login', 'Employee', Icons.badge_outlined),
          _buildTabItem('device', 'Kiosk', Icons.memory_outlined),
          _buildTabItem('reset', 'Reset Access', Icons.lock_reset_outlined),
        ],
      ),
    );
  }

  Widget _buildTabItem(String modeKey, String label, IconData icon) {
    final isActive = activeMode == modeKey;

    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onModeChanged(modeKey),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeInOut,
          padding: const EdgeInsets.symmetric(vertical: 6.5, horizontal: 3),
          decoration: BoxDecoration(
            color: isActive ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
            border: isActive
                ? Border.all(color: const Color(0xFFC7D2FE), width: 1.0)
                : Border.all(color: Colors.transparent, width: 1.0),
            boxShadow: isActive
                ? [
                    BoxShadow(
                      color: const Color(0xFF4F46E5).withValues(alpha: 0.08),
                      blurRadius: 6,
                      offset: const Offset(0, 1.5),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 13,
                color: isActive ? const Color(0xFF4338CA) : const Color(0xFF64748B),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                    letterSpacing: 0.1,
                    color: isActive ? const Color(0xFF4338CA) : const Color(0xFF64748B),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

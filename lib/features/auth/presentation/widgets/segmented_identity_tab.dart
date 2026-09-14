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
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      padding: const EdgeInsets.all(3),
      child: Row(
        children: [
          _buildTabItem('login', 'User Access', Icons.shield_outlined),
          _buildTabItem('device', 'Hardware Kiosk', Icons.memory_outlined),
          _buildTabItem('reset', 'Reset Access', Icons.key_outlined),
        ],
      ),
    );
  }

  Widget _buildTabItem(String modeKey, String label, IconData icon) {
    final isActive = activeMode == modeKey;

    return Expanded(
      child: GestureDetector(
        onTap: () => onModeChanged(modeKey),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeInOut,
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isActive ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            boxShadow: isActive
                ? [
                    BoxShadow(
                      color: const Color(0xFF0F172A).withOpacity(0.08),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 13,
                color: isActive ? const Color(0xFF0F172A) : const Color(0xFF64748B),
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: isActive ? const Color(0xFF0F172A) : const Color(0xFF64748B),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

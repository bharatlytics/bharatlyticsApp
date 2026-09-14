import 'dart:math';
import 'package:flutter/material.dart';

class AuthStageItem {
  final String key;
  final String label;
  final String hint;
  final IconData icon;

  const AuthStageItem({
    required this.key,
    required this.label,
    required this.hint,
    required this.icon,
  });
}

const List<AuthStageItem> kEnterpriseAuthStages = [
  AuthStageItem(
    key: 'telemetry',
    label: 'Profiling device & session',
    hint: 'Fingerprinting hardware, network & environment',
    icon: Icons.fingerprint,
  ),
  AuthStageItem(
    key: 'geo',
    label: 'Acquiring precise geolocation',
    hint: 'Locking onto satellite / Wi-Fi position',
    icon: Icons.satellite_alt_outlined,
  ),
  AuthStageItem(
    key: 'verify',
    label: 'Verifying credentials',
    hint: 'Zero-trust identity & password validation',
    icon: Icons.qr_code_scanner,
  ),
  AuthStageItem(
    key: 'token',
    label: 'Establishing secure session',
    hint: 'Issuing encrypted access & refresh tokens',
    icon: Icons.key_outlined,
  ),
  AuthStageItem(
    key: 'launch',
    label: 'Preparing your workspace',
    hint: 'Resolving roles, modules & entitlements',
    icon: Icons.shield_outlined,
  ),
];

class StagedAuthenticationLoader extends StatelessWidget {
  final int stageIndex;

  const StagedAuthenticationLoader({
    super.key,
    required this.stageIndex,
  });

  @override
  Widget build(BuildContext context) {
    final cur = kEnterpriseAuthStages[min(max(0, stageIndex), kEnterpriseAuthStages.length - 1)];
    final progressFactor = (min(stageIndex + 1, kEnterpriseAuthStages.length)) / kEnterpriseAuthStages.length;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          // Circular shield spinner with pulsing border
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: const Color(0xFFEEF2FF),
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFF4338CA).withOpacity(0.3), width: 2),
            ),
            child: const Center(
              child: Icon(Icons.shield_outlined, size: 24, color: Color(0xFF4338CA)),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Securing your session',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
          ),
          const SizedBox(height: 4),
          Text(
            cur.hint,
            style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 16),

          // Linear Gradient Progress Bar
          Container(
            height: 4,
            decoration: BoxDecoration(
              color: const Color(0xFFEEF2F7),
              borderRadius: BorderRadius.circular(4),
            ),
            alignment: Alignment.centerLeft,
            child: AnimatedFractionallySizedBox(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeInOut,
              widthFactor: progressFactor,
              child: Container(
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: [Color(0xFF4338CA), Color(0xFF38BDF8)]),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Stage Checklist Items
          Column(
            children: List.generate(kEnterpriseAuthStages.length, (idx) {
              final stage = kEnterpriseAuthStages[idx];
              final isDone = idx < stageIndex;
              final isActive = idx == stageIndex;

              return AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: isActive ? const Color(0xFF4338CA).withOpacity(0.05) : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isActive ? const Color(0xFF4338CA).withOpacity(0.2) : Colors.transparent,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: isDone
                            ? const Color(0xFFDCFCE7)
                            : (isActive ? const Color(0xFFEEF2FF) : const Color(0xFFF1F5F9)),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Icon(
                        isDone ? Icons.check : stage.icon,
                        size: 13,
                        color: isDone
                            ? const Color(0xFF16A34A)
                            : (isActive ? const Color(0xFF4338CA) : const Color(0xFF94A3B8)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        stage.label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: isActive || isDone ? FontWeight.w800 : FontWeight.w600,
                          color: isDone
                              ? const Color(0xFF15803D)
                              : (isActive ? const Color(0xFF0F172A) : const Color(0xFF94A3B8)),
                        ),
                      ),
                    ),
                    if (isActive)
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF4338CA)),
                      ),
                    if (isDone)
                      const Text(
                        'DONE',
                        style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Color(0xFF16A34A)),
                      ),
                  ],
                ),
              );
            }),
          ),
          const SizedBox(height: 12),
          const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.lock_outline, size: 11, color: Color(0xFF94A3B8)),
              SizedBox(width: 4),
              Text(
                'Zero-Trust · AES-256-GCM encrypted channel',
                style: TextStyle(fontSize: 10, color: Color(0xFF94A3B8), fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

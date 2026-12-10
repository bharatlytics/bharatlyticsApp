import 'package:flutter/material.dart';

import '../../../../providers/vms_provider.dart';
import 'gate_nda_sheet.dart';

/// Standard reasons a guard can pick when overriding the departure cooldown.
/// The chosen reason is sent as `guardOverrideReason` and stored by the server
/// under `exitFormalities.guardOverrideReason` on the visit (audit trail).
const List<String> kCheckoutOverrideReasons = [
  'Meeting ended early',
  'Host approved early exit',
  'Visitor emergency',
  'Wrong check-in / data correction',
];

/// Shows the Guard Override dialog for an early check-out blocked by the
/// departure cooldown.
///
/// Returns the override reason the guard confirmed, or `null` if they cancelled.
/// A reason is mandatory: the Override button stays disabled until one is
/// selected (or typed, when "Other" is chosen).
Future<String?> showCheckoutOverrideDialog(
  BuildContext context, {
  Object? remainingMinutes,
  String? visitorName,
}) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _CheckoutOverrideDialog(
      remainingMinutes: remainingMinutes?.toString(),
      visitorName: visitorName,
    ),
  );
}

/// Reasons for admitting a visitor whose NDA/SOP is not signed digitally.
const List<String> kComplianceOverrideReasons = [
  'Paper NDA/SOP signed at the gate',
  'Host accompanying visitor, will sign inside',
  'Statutory / government inspector',
];

/// Reasons for admitting a watchlisted visitor (security decision).
const List<String> kSecurityOverrideReasons = [
  'Cleared by security supervisor',
  'Escorted visit approved by management',
  'Watchlist entry is outdated / false match',
];

/// Runs a check-in and, when the server blocks it on missing NDA/SOP
/// (COMPLIANCE_PENDING) or a watchlist hit (SECURITY_WATCHLIST_RESTRICTION),
/// resolves the block and retries.
///
/// For a missing NDA, when [vms] and [visitId] are given the visitor first gets
/// the NDA to read and sign on this device; the signature is recorded on the
/// visit (and the visitor's profile) and check-in is retried normally. The guard
/// can instead choose "Signed on paper / override", which leads to the reasoned
/// override below.
///
/// [checkIn] receives `(compliance, security, reason)`. A watchlist override is
/// offered only when [allowSecurityOverride] is true; otherwise the block is
/// shown as final. Returns the final result (`overrideCancelled` if the guard
/// backs out).
Future<Map<String, dynamic>> checkInWithGuardOverride(
  BuildContext context, {
  required Future<Map<String, dynamic>> Function(bool compliance, bool security, String? reason) checkIn,
  required bool allowSecurityOverride,
  String? visitorName,
  VmsProvider? vms,
  String? visitId,
}) async {
  var compliance = false;
  var security = false;
  var ndaOffered = false;
  String? reason;
  // At most one retry per step (NDA signature, compliance override, security override).
  for (var attempt = 0; attempt < 4; attempt++) {
    final res = await checkIn(compliance, security, reason);
    if (res['success'] == true || !context.mounted) return res;
    final code = res['code'];

    if (code == 'COMPLIANCE_PENDING' && !compliance && !ndaOffered && vms != null && visitId != null && visitId.isNotEmpty) {
      ndaOffered = true;
      final nda = await vms.fetchNdaConfig();
      final rawSettings = vms.settingsData?['settings'];
      final sop = rawSettings is Map && rawSettings['sop'] is Map ? Map<String, dynamic>.from(rawSettings['sop'] as Map) : null;
      if (!context.mounted) return res;
      final signed = await showGateNdaSheet(context, visitorName: visitorName, nda: nda, sop: sop);
      if (signed == null) return {...res, 'overrideCancelled': true};
      if (signed != kGateNdaUseOverride) {
        final saved = await vms.signVisitNda(visitId, signatureData: signed, sopAccepted: true);
        if (saved['success'] != true) return saved;
        continue; // retry; the NDA is now on the visit
      }
      // Guard chose the paper / override route: fall through to the reason dialog.
    }
    if (!context.mounted) return res;

    if (code == 'COMPLIANCE_PENDING' && !compliance) {
      final missing = (res['missingRequirements'] is List)
          ? (res['missingRequirements'] as List).join(' and ')
          : 'NDA / safety SOP';
      final r = await showOverrideReasonDialog(
        context,
        title: 'Compliance pending',
        message: '${visitorName ?? 'The visitor'} has not completed: $missing. '
            'Override only if it was completed another way. The reason is recorded on the visit.',
        reasons: kComplianceOverrideReasons,
        confirmLabel: 'Override & check in',
        accent: const Color(0xFFD97706),
      );
      if (r == null) return {...res, 'overrideCancelled': true};
      compliance = true;
      reason = r;
      continue;
    }

    if (code == 'SECURITY_WATCHLIST_RESTRICTION' && !security) {
      if (!allowSecurityOverride) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Entry blocked', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF991B1B))),
            content: Text(
              '${res['error'] ?? 'This visitor is on the security watchlist.'}\n\nCall the security supervisor. '
              'This terminal cannot override a watchlist block.',
              style: const TextStyle(fontSize: 13),
            ),
            actions: [ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
          ),
        );
        return {...res, 'overrideCancelled': true};
      }
      final r = await showOverrideReasonDialog(
        context,
        title: 'Watchlist alert',
        message: '${res['error'] ?? 'This visitor is on the security watchlist.'}\n\n'
            'Admit only with supervisor clearance. Security has been alerted and this override is audited.',
        reasons: kSecurityOverrideReasons,
        confirmLabel: 'Admit with override',
        accent: const Color(0xFFB91C1C),
      );
      if (r == null) return {...res, 'overrideCancelled': true};
      security = true;
      reason = [if (reason != null) reason, r].join(' · ');
      continue;
    }
    return res;
  }
  return {'success': false, 'error': 'Check-in could not be completed.'};
}

/// Generic "pick a reason" override dialog. Returns the reason or null.
Future<String?> showOverrideReasonDialog(
  BuildContext context, {
  required String title,
  required String message,
  required List<String> reasons,
  required String confirmLabel,
  Color accent = const Color(0xFFD97706),
}) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ReasonDialog(title: title, message: message, reasons: reasons, confirmLabel: confirmLabel, accent: accent),
  );
}

class _ReasonDialog extends StatefulWidget {
  final String title;
  final String message;
  final List<String> reasons;
  final String confirmLabel;
  final Color accent;
  const _ReasonDialog({required this.title, required this.message, required this.reasons, required this.confirmLabel, required this.accent});

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  String? _selected;
  final _other = TextEditingController();
  static const _kOther = 'Other';

  @override
  void dispose() {
    _other.dispose();
    super.dispose();
  }

  String? get _reason => _selected == null
      ? null
      : (_selected == _kOther ? (_other.text.trim().isEmpty ? null : _other.text.trim()) : _selected);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: widget.accent)),
      title: Row(
        children: [
          Icon(Icons.shield_outlined, color: widget.accent, size: 22),
          const SizedBox(width: 8),
          Expanded(child: Text(widget.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.message, style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569), height: 1.4)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final r in [...widget.reasons, _kOther])
                  ChoiceChip(
                    label: Text(r, style: const TextStyle(fontSize: 12)),
                    selected: _selected == r,
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    onSelected: (_) => setState(() => _selected = r),
                  ),
              ],
            ),
            if (_selected == _kOther) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _other,
                autofocus: true,
                maxLength: 120,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Override reason', isDense: true, border: OutlineInputBorder()),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: widget.accent, foregroundColor: Colors.white),
          onPressed: _reason == null ? null : () => Navigator.of(context).pop(_reason),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

/// Runs a check-out and, if the server rejects it because the departure
/// cooldown is still active, offers the Guard Override and retries with the
/// confirmed reason.
///
/// [checkOut] performs the request; it receives `null` for the normal attempt
/// and the override reason for the retry. Returns the final result map (the
/// original cooldown result if the guard cancels).
Future<Map<String, dynamic>> checkOutWithGuardOverride(
  BuildContext context, {
  required Future<Map<String, dynamic>> Function(String? overrideReason) checkOut,
  String? visitorName,
}) async {
  final first = await checkOut(null);
  if (first['success'] == true || first['cooldownActive'] != true) return first;
  if (!context.mounted) return first;

  final reason = await showCheckoutOverrideDialog(
    context,
    remainingMinutes: first['remainingMinutes'],
    visitorName: visitorName,
  );
  if (reason == null) return {...first, 'overrideCancelled': true};
  return checkOut(reason);
}

class _CheckoutOverrideDialog extends StatefulWidget {
  final String? remainingMinutes;
  final String? visitorName;

  const _CheckoutOverrideDialog({this.remainingMinutes, this.visitorName});

  @override
  State<_CheckoutOverrideDialog> createState() => _CheckoutOverrideDialogState();
}

class _CheckoutOverrideDialogState extends State<_CheckoutOverrideDialog> {
  static const String _other = 'Other';
  String? _selected;
  final TextEditingController _otherCtrl = TextEditingController();

  @override
  void dispose() {
    _otherCtrl.dispose();
    super.dispose();
  }

  String? get _reason {
    if (_selected == null) return null;
    if (_selected == _other) {
      final t = _otherCtrl.text.trim();
      return t.isEmpty ? null : t;
    }
    return _selected;
  }

  @override
  Widget build(BuildContext context) {
    final remaining = widget.remainingMinutes ?? 'a few';
    final who = (widget.visitorName ?? '').trim();

    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFF59E0B)),
      ),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
      contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      title: const Row(
        children: [
          Icon(Icons.shield_outlined, color: Color(0xFFD97706), size: 22),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Guard Override',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${who.isNotEmpty ? '$who checked in recently. ' : ''}'
              'Early check-out is blocked for another $remaining minute(s). '
              'Select a reason to override. It is recorded on the visit.',
              style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569), height: 1.4),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final r in [...kCheckoutOverrideReasons, _other])
                  ChoiceChip(
                    label: Text(r, style: const TextStyle(fontSize: 12)),
                    selected: _selected == r,
                    selectedColor: const Color(0xFFFEF3C7),
                    side: BorderSide(
                      color: _selected == r ? const Color(0xFFD97706) : const Color(0xFFE2E8F0),
                    ),
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    onSelected: (_) => setState(() => _selected = r),
                  ),
              ],
            ),
            if (_selected == _other) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _otherCtrl,
                autofocus: true,
                maxLength: 120,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Override reason',
                  hintText: 'Describe why the visitor is leaving early',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFFD97706),
            foregroundColor: Colors.white,
            disabledBackgroundColor: const Color(0xFFFDE68A),
          ),
          onPressed: _reason == null ? null : () => Navigator.of(context).pop(_reason),
          icon: const Icon(Icons.logout_rounded, size: 18),
          label: const Text('Override & Check Out'),
        ),
      ],
    );
  }
}

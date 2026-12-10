import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../providers/vms_provider.dart';
import '../../../employees/presentation/widgets/employee_biometric_capture_sheet.dart';

/// A verified visitor face photo from [captureVisitorFace].
class VisitorFaceCapture {
  final Uint8List bytes;

  /// Set when the face matched an already-registered visitor and the operator
  /// chose to use that profile instead of creating a new one.
  final Map<String, dynamic>? existingVisitor;

  const VisitorFaceCapture(this.bytes, {this.existingVisitor});

  String get base64 => base64Encode(bytes);
}

/// Opens the guided face capture (same ML Kit + server quality gate as
/// employee enrollment) for a visitor, then screens the face against the
/// tenant's enrolled faces:
/// * employee match → blocked (employees don't register as visitors)
/// * watchlisted visitor match → blocked (security must clear entry)
/// * other visitor match → offer to use that profile (new registrations only)
///
/// With [visitor] set, the face is enrolled to that existing profile before the
/// sheet closes. Without it, the photo is returned for the caller to submit.
/// Returns null if the operator closes the sheet.
Future<VisitorFaceCapture?> captureVisitorFace(
  BuildContext context, {
  required String name,
  Map<String, dynamic>? visitor,
}) async {
  final vms = context.read<VmsProvider>();
  final selfId = (visitor?['_id'] ?? visitor?['id'])?.toString();
  VisitorFaceCapture? out;

  final ok = await FaceEnrollmentCaptureSheet.show(
    context,
    title: name.trim().isEmpty ? 'Visitor' : name.trim(),
    subtitle: visitor != null ? 'Visitor face enrollment' : 'Visitor face photo',
    selfPersonId: selfId,
    // Visitor routes enroll a single frontal photo; side shots would be discarded.
    captureSides: false,
    confirmForeignDuplicate: false,
    submitLabel: visitor != null ? 'Enroll face' : 'Use this photo',
    onSubmit: (sheetContext, r) async {
      Map<String, dynamic>? reuse;
      final dup = r.duplicate;
      if (dup != null && dup['exists'] == true) {
        final pid = dup['person_id']?.toString();
        final who = dup['person_name']?.toString() ?? 'someone else';
        final details = dup['details'] is Map ? Map<String, dynamic>.from(dup['details'] as Map) : <String, dynamic>{};
        if (dup['match_type'] == 'employee') {
          return 'This face belongs to employee $who. Employees can\'t be registered as visitors.';
        }
        final isSelf = pid != null && pid == selfId;
        if (!isSelf && (details['blacklisted'] == true || details['isWatchlisted'] == true)) {
          return 'This face matches watchlisted visitor $who. Entry must be cleared by security.';
        }
        if (!isSelf && pid != null && pid.isNotEmpty) {
          if (visitor != null) return 'This face is already enrolled for another visitor ($who).';
          final useExisting = await _askUseExisting(sheetContext, who, dup['confidence']);
          if (useExisting) reuse = {...details, '_id': pid, 'visitorName': details['visitorName'] ?? who};
        }
      }

      if (visitor != null) {
        final res = await vms.enrollVisitorFace(visitor, r.center);
        if (res['success'] != true) {
          return res['error']?.toString() ?? 'Could not save the face. Please try again.';
        }
      }
      out = VisitorFaceCapture(r.center, existingVisitor: reuse);
      return null;
    },
  );
  return ok == true ? out : null;
}

Future<bool> _askUseExisting(BuildContext context, String who, Object? confidence) async {
  final pct = confidence is num ? ' (${(confidence * 100).round()}% match)' : '';
  final res = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.how_to_reg_rounded, color: Color(0xFF4338CA), size: 32),
      title: const Text('Already registered'),
      content: Text('This face matches the visitor profile of $who$pct.\n\n'
          'Use that profile so their visit history stays in one place.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Different person')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text('Use $who')),
      ],
    ),
  );
  return res == true;
}

/// Compact face status row with a capture / retake action.
class VisitorFaceTile extends StatelessWidget {
  final Uint8List? bytes;

  /// Face already enrolled on the server (shown when [bytes] is null).
  final bool enrolled;
  final bool required;
  final bool busy;
  final VoidCallback? onCapture;

  const VisitorFaceTile({
    super.key,
    this.bytes,
    this.enrolled = false,
    this.required = false,
    this.busy = false,
    this.onCapture,
  });

  @override
  Widget build(BuildContext context) {
    final ok = bytes != null || enrolled;
    final color = ok ? const Color(0xFF059669) : (required ? const Color(0xFFDC2626) : const Color(0xFFD97706));
    final title = bytes != null
        ? 'Face photo verified'
        : enrolled
            ? 'Face enrolled for gate access'
            : required
                ? 'Face photo required'
                : 'Face not enrolled';
    final subtitle = bytes != null
        ? 'Quality-checked · used for gate recognition'
        : enrolled
            ? 'Recapture if recognition is unreliable'
            : 'Guided capture takes about 5 seconds';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 44,
              height: 44,
              child: bytes != null
                  ? Image.memory(bytes!, fit: BoxFit.cover, cacheWidth: 132, semanticLabel: 'Captured face photo')
                  : ColoredBox(
                      color: color.withValues(alpha: 0.12),
                      child: Icon(ok ? Icons.face_rounded : Icons.face_retouching_off_rounded, color: color),
                    ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: color)),
                Text(subtitle, style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
              ],
            ),
          ),
          if (onCapture != null)
            busy
                ? const Padding(
                    padding: EdgeInsets.all(10),
                    child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : TextButton.icon(
                    onPressed: onCapture,
                    icon: Icon(ok ? Icons.refresh_rounded : Icons.camera_alt_rounded, size: 16),
                    label: Text(ok ? 'Recapture' : 'Capture'),
                  ),
        ],
      ),
    );
  }
}

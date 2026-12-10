import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Returned by [showGateNdaSheet] when the guard chooses to override instead of
/// collecting a digital signature (e.g. the visitor signed a paper NDA).
const String kGateNdaUseOverride = '__use_override__';

/// NDA step at the gate for a visit whose NDA is not signed yet (typically a
/// pre-invited visitor who never opened their invite link).
///
/// Shows the company's NDA (and safety rules when enabled), an "I agree" tick and
/// a signature box. Returns:
/// * a `data:image/png;base64,...` signature when the visitor signed,
/// * [kGateNdaUseOverride] when the guard picks "Signed on paper / override",
/// * `null` when cancelled.
Future<String?> showGateNdaSheet(
  BuildContext context, {
  String? visitorName,
  Map<String, dynamic>? nda,
  Map<String, dynamic>? sop,
}) {
  final sopOn = sop != null && sop['enabled'] != false;
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    isDismissible: false,
    enableDrag: false, // dragging on the signature box must not close the sheet
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (_) => _GateNdaSheet(
      visitorName: (visitorName ?? '').trim().isEmpty ? 'the visitor' : visitorName!.trim(),
      ndaTitle: (nda?['title'] ?? 'Visitor Non-Disclosure Agreement').toString(),
      ndaText: (nda?['content'] ?? nda?['body'] ?? '').toString(),
      sopTitle: sopOn ? (sop['title'] ?? 'Visitor Safety Rules').toString() : null,
      sopText: sopOn ? (sop['content'] ?? '').toString() : '',
    ),
  );
}

class _GateNdaSheet extends StatefulWidget {
  final String visitorName;
  final String ndaTitle;
  final String ndaText;
  final String? sopTitle;
  final String sopText;

  const _GateNdaSheet({
    required this.visitorName,
    required this.ndaTitle,
    required this.ndaText,
    required this.sopTitle,
    required this.sopText,
  });

  @override
  State<_GateNdaSheet> createState() => _GateNdaSheetState();
}

class _GateNdaSheetState extends State<_GateNdaSheet> {
  static const _ink = Color(0xFF0F172A);
  static const _muted = Color(0xFF64748B);

  final GlobalKey _padKey = GlobalKey();
  final List<List<Offset>> _strokes = [];
  bool _agreed = false;
  bool _saving = false;

  bool get _hasSignature => _strokes.any((s) => s.isNotEmpty);

  Offset? _toLocal(Offset global) {
    final box = _padKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final p = box.globalToLocal(global);
    if (p.dx < 0 || p.dy < 0 || p.dx > box.size.width || p.dy > box.size.height) return null;
    return p;
  }

  Future<String?> _capture() async {
    final boundary = _padKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return null;
    final image = await boundary.toImage(pixelRatio: 2.0);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) return null;
    return 'data:image/png;base64,${base64Encode(bytes.buffer.asUint8List())}';
  }

  Future<void> _submit() async {
    setState(() => _saving = true);
    String? sig;
    try {
      sig = await _capture();
    } catch (_) {
      sig = null;
    }
    if (!mounted) return;
    setState(() => _saving = false);
    if (sig == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not read the signature. Clear it and sign again.')),
      );
      return;
    }
    Navigator.of(context).pop(sig);
  }

  @override
  Widget build(BuildContext context) {
    final bothDocs = widget.sopTitle != null;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.9,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('NDA not signed yet', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _ink)),
                const SizedBox(height: 4),
                Text(
                  'This visit was booked in advance and ${widget.visitorName} has not signed the NDA. '
                  'Hand the phone to the visitor to read and sign.',
                  style: const TextStyle(fontSize: 12.5, color: _muted, height: 1.35),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(widget.ndaTitle, style: const TextStyle(fontWeight: FontWeight.w700, color: _ink)),
                          const SizedBox(height: 6),
                          Text(
                            widget.ndaText.isEmpty ? 'The agreement text could not be loaded. Read the printed NDA at the gate.' : widget.ndaText,
                            style: const TextStyle(fontSize: 12.5, height: 1.45, color: _ink),
                          ),
                          if (bothDocs) ...[
                            const SizedBox(height: 14),
                            Text(widget.sopTitle!, style: const TextStyle(fontWeight: FontWeight.w700, color: _ink)),
                            const SizedBox(height: 6),
                            Text(widget.sopText, style: const TextStyle(fontSize: 12.5, height: 1.45, color: _ink)),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  activeColor: const Color(0xFF16A34A),
                  value: _agreed,
                  onChanged: (v) => setState(() => _agreed = v ?? false),
                  title: Text(
                    bothDocs ? 'I have read and agree to the NDA and the safety rules.' : 'I have read and agree to the NDA.',
                    style: const TextStyle(fontSize: 13, color: _ink, fontWeight: FontWeight.w600),
                  ),
                ),
                Row(
                  children: [
                    const Text('Visitor signature', style: TextStyle(fontSize: 12, color: _muted)),
                    const Spacer(),
                    if (_hasSignature)
                      TextButton(
                        style: TextButton.styleFrom(minimumSize: const Size(0, 30), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                        onPressed: () => setState(_strokes.clear),
                        child: const Text('Clear'),
                      ),
                  ],
                ),
                RepaintBoundary(
                  key: _padKey,
                  child: Container(
                    height: 150,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFCBD5E1)),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      // Raw pointer events, so no surrounding gesture can steal the stroke.
                      child: Listener(
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: (e) {
                          final p = _toLocal(e.position);
                          if (p != null) setState(() => _strokes.add([p]));
                        },
                        onPointerMove: (e) {
                          final p = _toLocal(e.position);
                          if (p == null) return;
                          setState(() {
                            if (_strokes.isEmpty) _strokes.add(<Offset>[]);
                            _strokes.last.add(p);
                          });
                        },
                        child: CustomPaint(
                          painter: _NdaSignaturePainter(_strokes),
                          child: _hasSignature
                              ? const SizedBox.expand()
                              : const Center(
                                  child: Text('Sign here with your finger', style: TextStyle(fontSize: 12.5, color: Color(0xFFCBD5E1))),
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 46,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF16A34A),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: (_agreed && _hasSignature && !_saving) ? _submit : null,
                    child: Text(_saving ? 'Saving…' : 'SIGN AND CHECK IN', style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
                Row(
                  children: [
                    TextButton(
                      onPressed: _saving ? null : () => Navigator.of(context).pop(),
                      child: const Text('Cancel', style: TextStyle(color: _muted)),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: _saving ? null : () => Navigator.of(context).pop(kGateNdaUseOverride),
                      child: const Text('Signed on paper / override', style: TextStyle(color: Color(0xFFD97706))),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NdaSignaturePainter extends CustomPainter {
  final List<List<Offset>> strokes;
  _NdaSignaturePainter(this.strokes);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF0F172A)
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    for (final s in strokes) {
      if (s.length == 1) {
        canvas.drawPoints(ui.PointMode.points, s, paint);
        continue;
      }
      if (s.isEmpty) continue;
      final path = Path()..moveTo(s.first.dx, s.first.dy);
      for (final p in s.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _NdaSignaturePainter oldDelegate) => true;
}

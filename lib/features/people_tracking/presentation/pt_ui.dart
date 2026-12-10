import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_ui.dart';
import '../../../core/widgets/secure_image.dart';
import '../../../models/people_tracking_models.dart';

/// Module accent (matches the portal tile for People Tracking & CCTV).
const Color kPtAccent = Color(0xFF0284C7);
const Color kPtAccentLight = Color(0xFFF0F9FF);

/// IST (Asia/Kolkata) formatting for the People Tracking module.
class PtFmt {
  PtFmt._();

  static const Duration _ist = Duration(hours: 5, minutes: 30);

  /// Wall-clock IST representation of an instant (for formatting only).
  static DateTime ist(DateTime t) {
    final u = t.toUtc().add(_ist);
    return DateTime(u.year, u.month, u.day, u.hour, u.minute, u.second);
  }

  static String time(DateTime? t) => t == null ? '—' : DateFormat('hh:mm a').format(ist(t));
  static String timeSec(DateTime? t) => t == null ? '—' : DateFormat('hh:mm:ss a').format(ist(t));
  static String dateTime(DateTime? t) => t == null ? '—' : DateFormat('d MMM, hh:mm a').format(ist(t));

  /// Label for a date-only IST day value.
  static String dayLabel(DateTime day, DateTime todayIst) {
    final diff = DateTime(day.year, day.month, day.day)
        .difference(DateTime(todayIst.year, todayIst.month, todayIst.day))
        .inDays;
    if (diff == 0) return 'Today';
    if (diff == -1) return 'Yesterday';
    return DateFormat('EEE, d MMM yyyy').format(day);
  }

  static String duration(Duration d) {
    if (d <= Duration.zero) return '0m';
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    if (h == 0) return '${m}m';
    return '${h}h ${m.toString().padLeft(2, '0')}m';
  }

  static String seconds(int sec) {
    if (sec <= 0) return '0s';
    if (sec < 60) return '${sec}s';
    if (sec < 3600) return '${sec ~/ 60}m';
    return duration(Duration(seconds: sec));
  }

  static String ago(DateTime? t) {
    if (t == null) return 'never';
    final d = DateTime.now().difference(t);
    if (d.inSeconds < 60) return '${d.inSeconds.clamp(0, 59)}s ago';
    if (d.inMinutes < 60) return '${d.inMinutes}m ago';
    if (d.inHours < 24) return '${d.inHours}h ago';
    return '${d.inDays}d ago';
  }
}

/// Tabular numerals so counters / clocks don't jitter.
const TextStyle kPtMono = TextStyle(
  fontFeatures: [FontFeature.tabularFigures()],
  fontFamily: 'monospace',
);

class PtHealthStyle {
  final String label;
  final Color color;
  final IconData icon;
  const PtHealthStyle(this.label, this.color, this.icon);

  static PtHealthStyle of(PtCameraHealth h) {
    switch (h) {
      case PtCameraHealth.live:
        return const PtHealthStyle('LIVE', AppTheme.success, Icons.circle);
      case PtCameraHealth.frameLoss:
        return const PtHealthStyle('FRAME LOSS', AppTheme.warning, Icons.warning_amber_rounded);
      case PtCameraHealth.authFailure:
        return const PtHealthStyle('AUTH FAILURE', AppTheme.error, Icons.lock_rounded);
      case PtCameraHealth.offline:
        return const PtHealthStyle('OFFLINE', AppTheme.error, Icons.videocam_off_rounded);
    }
  }
}

/// Renders a camera / detection frame. Accepts raw base64, `data:` URIs,
/// absolute URLs and platform-relative `/api/...` paths.
///
/// Base64 frames are decoded directly (not via SecureImage's cache) because
/// live feeds replace the frame every poll; `gaplessPlayback` keeps the old
/// frame on screen until the new one is painted, so the feed never flickers.
class PtFrameImage extends StatelessWidget {
  final String? frame;
  final BoxFit fit;
  final Widget placeholder;

  const PtFrameImage({super.key, required this.frame, required this.placeholder, this.fit = BoxFit.cover});

  static Uint8List? decode(String raw) {
    try {
      var v = raw.trim();
      if (v.startsWith('data:')) {
        final comma = v.indexOf(',');
        if (comma < 0) return null;
        v = v.substring(comma + 1);
      }
      return base64Decode(v.replaceAll(RegExp(r'\s'), ''));
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = frame?.trim();
    if (f == null || f.isEmpty) return placeholder;
    final isUrl = f.startsWith('http://') || f.startsWith('https://') || (f.startsWith('/') && !f.startsWith('/9j/'));
    if (isUrl) {
      return SecureImage(url: AppUi.absoluteUrl(f), fit: fit, fallback: placeholder);
    }
    final bytes = decode(f);
    if (bytes == null) return placeholder;
    return Image.memory(
      bytes,
      fit: fit,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => placeholder,
    );
  }
}

/// Compact KPI tile used across the module.
class PtKpiTile extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final String? caption;
  final VoidCallback? onTap;

  const PtKpiTile({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
    this.caption,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppUi.rLg),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: AppUi.md, vertical: AppUi.sm),
          decoration: AppUi.card(context),
          // Column is sized to its children and vertically centered, so the
          // tile never overflows its grid cell regardless of aspect ratio.
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(AppUi.rSm),
                    ),
                    child: Icon(icon, size: 14, color: color),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppUi.tCaption,
                        fontWeight: FontWeight.w700,
                        color: AppUi.textSecondary(context),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              // FittedBox shrinks the value if it would ever be too wide/tall.
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  maxLines: 1,
                  style: kPtMono.copyWith(fontSize: 21, fontWeight: FontWeight.w800, color: AppUi.textPrimary(context)),
                ),
              ),
              if (caption != null) ...[
                const SizedBox(height: 1),
                Text(
                  caption!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10, color: AppUi.textMuted(context), fontWeight: FontWeight.w600),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Inline error banner with retry.
class PtErrorBanner extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const PtErrorBanner({super.key, required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppUi.md),
      padding: const EdgeInsets.symmetric(horizontal: AppUi.md, vertical: AppUi.sm),
      decoration: BoxDecoration(
        color: AppTheme.errorLight,
        borderRadius: BorderRadius.circular(AppUi.rMd),
        border: Border.all(color: AppTheme.error.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded, size: 18, color: AppTheme.error),
          const SizedBox(width: AppUi.sm),
          Expanded(
            child: Text(message, style: const TextStyle(fontSize: AppUi.tBody, color: Color(0xFF991B1B))),
          ),
          TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}

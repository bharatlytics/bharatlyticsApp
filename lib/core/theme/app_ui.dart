import 'package:flutter/material.dart';
import '../widgets/secure_image.dart';
import 'app_theme.dart';

/// Central design standard for the Bharatlytics mobile app.
///
/// Enterprise-grade, compact UI. Every screen should build from these tokens
/// and helpers instead of hardcoding paddings, radii, colors, and one-off
/// widgets, so the app looks consistent end to end.
class AppUi {
  AppUi._();

  // ── Spacing scale (compact) ────────────────────────────────────────────────
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;

  // Standard screen / sheet padding.
  static const EdgeInsets screenPad = EdgeInsets.symmetric(horizontal: md, vertical: sm);
  static const EdgeInsets sheetPad = EdgeInsets.fromLTRB(lg, md, lg, lg);
  static const EdgeInsets cardPad = EdgeInsets.all(md);

  // ── Radii ───────────────────────────────────────────────────────────────────
  static const double rSm = 8;
  static const double rMd = 10;
  static const double rLg = 12;
  static const double rXl = 16;
  static const double rPill = 999;

  // ── Typography (compact enterprise sizes) ───────────────────────────────────
  static const double tSection = 11; // uppercase section label
  static const double tCaption = 11;
  static const double tBody = 12.5;
  static const double tTitle = 14;
  static const double tHeading = 16;

  // ── Themed color helpers ────────────────────────────────────────────────────
  static bool isDark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;

  static Color surface(BuildContext c) => isDark(c) ? AppTheme.slateCard : AppTheme.cardLight;
  static Color canvas(BuildContext c) => isDark(c) ? AppTheme.slateDark : AppTheme.bgLight;
  static Color border(BuildContext c) => isDark(c) ? AppTheme.slateBorder : AppTheme.borderLight;
  static Color textPrimary(BuildContext c) => isDark(c) ? Colors.white : AppTheme.textPrimaryLight;
  static Color textSecondary(BuildContext c) => isDark(c) ? const Color(0xFF94A3B8) : AppTheme.textSecondaryLight;
  static Color textMuted(BuildContext c) => AppTheme.textMutedLight;

  // ── Reusable building blocks ────────────────────────────────────────────────

  /// Uppercase section label used above grouped content.
  static Widget sectionLabel(BuildContext c, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: sm),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: tSection,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.8,
          color: textSecondary(c),
        ),
      ),
    );
  }

  /// Standard bordered surface card.
  static BoxDecoration card(BuildContext c, {Color? accentBorder, double borderWidth = 1}) {
    return BoxDecoration(
      color: surface(c),
      borderRadius: BorderRadius.circular(rLg),
      border: Border.all(color: accentBorder ?? border(c), width: borderWidth),
    );
  }

  /// A small status/label pill.
  static Widget pill(String text, Color color, {IconData? icon}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: sm, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(rSm),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 0.7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 10, color: color), const SizedBox(width: 3)],
          Text(
            text,
            style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: color),
          ),
        ],
      ),
    );
  }

  /// Circular avatar that shows a network image with graceful initials fallback.
  /// Handles relative image paths by delegating to [absoluteUrl].
  static Widget avatar(
    String? url,
    String name, {
    double radius = 18,
    Color? color,
  }) {
    final c = color ?? AppTheme.primary;
    final resolved = absoluteUrl(url);
    final initials = _initials(name);

    // Initials are ALWAYS rendered as the base layer. When a photo URL is
    // present we layer the network image on top; if it fails to load (404 /
    // auth-required / offline) the initials remain visible instead of a blank
    // circle.
    final fallback = Container(
      width: radius * 2,
      height: radius * 2,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: c.withValues(alpha: 0.12), shape: BoxShape.circle),
      child: Text(
        initials,
        style: TextStyle(fontSize: radius * 0.7, fontWeight: FontWeight.w800, color: c),
      ),
    );

    if (resolved == null) return fallback;

    return ClipOval(
      child: SizedBox(
        width: radius * 2,
        height: radius * 2,
        child: Stack(
          fit: StackFit.expand,
          children: [
            fallback,
            // Authenticated platform media + inline data: photos; initials stay
            // visible while loading or if the image is unavailable.
            SecureImage(url: resolved, fit: BoxFit.cover, fallback: fallback),
          ],
        ),
      ),
    );
  }

  static String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return 'V';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }

  /// Base host used to resolve relative API image paths.
  static const String _imageBase = 'https://app.bharatlytics.com/blgroup';
  static final RegExp _base64Re = RegExp(r'^[A-Za-z0-9+/=\s]+$');

  /// Turn a possibly-relative image path into an absolute, loadable URL.
  /// Returns null for empty/whitespace values so callers can fall back to initials.
  static String? absoluteUrl(String? raw) {
    if (raw == null) return null;
    final v = raw.trim();
    if (v.isEmpty) return null;
    if (v.startsWith('http://') || v.startsWith('https://') || v.startsWith('data:')) {
      return v;
    }
    // Raw base64 (no data: prefix) is how many walk-in/gate photos are stored.
    // JPEG base64 begins with "/9j/", which would otherwise be read as a path.
    if (v.length > 200 && _base64Re.hasMatch(v.substring(0, 200))) {
      final mime = v.startsWith('iVBOR') ? 'image/png' : 'image/jpeg';
      return 'data:$mime;base64,$v';
    }
    if (v.startsWith('/')) return '$_imageBase$v';
    // A bare token/filename — treat as an employee/visitor image id endpoint.
    return '$_imageBase/api/employees/image/$v';
  }

  /// Compact primary button used across sheets/screens.
  static Widget primaryButton({
    required String label,
    required VoidCallback? onTap,
    IconData? icon,
    bool loading = false,
    Color color = AppTheme.primary,
  }) {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        onPressed: loading ? null : onTap,
        icon: loading
            ? const SizedBox(
                width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            : (icon != null ? Icon(icon, size: 18) : const SizedBox.shrink()),
        label: Text(label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: tTitle)),
        style: ElevatedButton.styleFrom(
          backgroundColor: color,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(vertical: md),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(rLg)),
        ),
      ),
    );
  }

  /// Small icon action chip (used sparingly — avoid duplicating menu actions).
  static Widget iconAction({
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
    String? tooltip,
  }) {
    final btn = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(rSm),
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(rSm),
        ),
        child: Icon(icon, size: 15, color: color),
      ),
    );
    return tooltip != null ? Tooltip(message: tooltip, child: btn) : btn;
  }

  /// Empty-state block used by lists.
  static Widget emptyState({
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? action,
    Color color = AppTheme.primary,
  }) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(xxl),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(lg),
              decoration: BoxDecoration(color: color.withValues(alpha: 0.1), shape: BoxShape.circle),
              child: Icon(icon, size: 40, color: color),
            ),
            const SizedBox(height: md),
            Text(title,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: tHeading, fontWeight: FontWeight.w800)),
            if (subtitle != null) ...[
              const SizedBox(height: xs),
              Builder(builder: (c) {
                return Text(subtitle,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: tBody, color: textSecondary(c)));
              }),
            ],
            if (action != null) ...[const SizedBox(height: lg), action],
          ],
        ),
      ),
    );
  }
}

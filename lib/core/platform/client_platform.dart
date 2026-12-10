import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

/// Real client platform facts for telemetry headers / payloads (instead of
/// hardcoded "Android" strings).
class ClientPlatform {
  ClientPlatform._();

  /// 'iOS' | 'Android' | other OS names for non-mobile targets.
  static String get osName {
    if (kIsWeb) return 'Web';
    switch (defaultTargetPlatform) {
      case TargetPlatform.iOS:
        return 'iOS';
      case TargetPlatform.android:
        return 'Android';
      case TargetPlatform.macOS:
        return 'macOS';
      case TargetPlatform.windows:
        return 'Windows';
      case TargetPlatform.linux:
        return 'Linux';
      case TargetPlatform.fuchsia:
        return 'Fuchsia';
    }
  }

  static bool get isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// e.g. 'Mobile App (Android)' / 'Mobile App (iOS)'.
  static String get deviceTypeLabel => 'Mobile App ($osName)';

  static ui.FlutterView? get _view {
    final d = ui.PlatformDispatcher.instance;
    return d.implicitView ?? (d.views.isNotEmpty ? d.views.first : null);
  }

  /// Physical screen size in pixels, e.g. '1080x2400'.
  static String get screenResolution {
    final v = _view;
    if (v == null) return 'unknown';
    final s = v.physicalSize;
    return '${s.width.round()}x${s.height.round()}';
  }

  /// Logical viewport size in dp, e.g. '412x915'.
  static String get viewportSize {
    final v = _view;
    if (v == null || v.devicePixelRatio == 0) return 'unknown';
    final s = v.physicalSize / v.devicePixelRatio;
    return '${s.width.round()}x${s.height.round()}';
  }

  /// User-Agent for API calls.
  static String userAgent(String appVersion) {
    final os = isIOS ? 'iPhone; CPU iPhone OS like Mac OS X' : 'Linux; Android; Mobile';
    return 'Mozilla/5.0 ($os) BharatlyticsMobile/$appVersion';
  }

  /// Headers for loading third-party images (tenant logos). Hosts like
  /// Wikimedia reject the default `Dart/x (dart:io)` agent with 403.
  static Map<String, String> imageHeaders(String appVersion) => {
        'User-Agent': '${userAgent(appVersion)} (+https://app.bharatlytics.com)',
        'Accept': 'image/png,image/jpeg,image/webp,image/*;q=0.8',
      };
}

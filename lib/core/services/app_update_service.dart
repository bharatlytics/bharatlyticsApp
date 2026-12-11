import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../network/api_client.dart';

/// Keeps the Android app up to date from the Bharatlytics server.
///
/// An admin uploads a new APK on the web Devices page. While someone is signed in, this
/// service asks the server every few hours (and when the Devices page sends "Update app")
/// whether a newer build exists, downloads it, and hands it to Android's installer through
/// AppUpdater.kt, which first checks the file's SHA-256 against the server's. Android shows
/// its own "Install" confirmation unless it allows the update silently.
class AppUpdateService {
  AppUpdateService._();
  static final AppUpdateService _instance = AppUpdateService._();
  factory AppUpdateService() => _instance;

  static const _channel = MethodChannel('bharatlytics/app_update');
  static const _latestPath = '/api/tenant/app-releases/latest';
  static const _interval = Duration(hours: 4);

  /// Human-readable state for any screen that wants to show it.
  static final ValueNotifier<String?> status = ValueNotifier<String?>(null);

  Timer? _timer;
  Timer? _startupTimer;
  bool _busy = false;
  Map<String, dynamic>? _version;

  /// Tests run off-device; they set this to exercise the Android path.
  @visibleForTesting
  static bool? supportedOverride;

  bool get _supported => supportedOverride ?? (!kIsWeb && Platform.isAndroid);

  /// Installed version: {versionName, versionCode}. Null off Android.
  Future<Map<String, dynamic>?> installedVersion() async {
    if (!_supported) return null;
    if (_version != null) return _version;
    try {
      final v = await _channel.invokeMethod<Map>('version');
      _version = v == null ? null : Map<String, dynamic>.from(v);
    } catch (e) {
      debugPrint('[AppUpdate] version unavailable: $e');
    }
    return _version;
  }

  void start() {
    if (!_supported) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'installStatus') {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        final code = args['status'] as int? ?? 1;
        // PackageInstaller: -1 pending user action, 0 success, anything else failed.
        if (code == -1) {
          status.value = 'Tap Install to finish the update';
        } else if (code != 0) {
          status.value = 'Update was not installed${args['message'] != null ? ': ${args['message']}' : ''}';
        }
      }
    });
    _timer ??= Timer.periodic(_interval, (_) => checkNow());
    _startupTimer?.cancel();
    // Run shortly after sign-in so users immediately see an available update.
    _startupTimer = Timer(const Duration(seconds: 3), checkNow);
  }

  void stop() {
    _startupTimer?.cancel();
    _startupTimer = null;
    _timer?.cancel();
    _timer = null;
    status.value = null;
  }

  /// Open Android "Install unknown apps" settings for this app.
  Future<void> openInstallSettings() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod('openInstallSettings');
    } catch (_) {}
  }

  /// Ask the server for a newer build and install it. Safe to call often.
  Future<void> checkNow() async {
    if (!_supported || _busy) return;
    _busy = true;
    try {
      final v = await installedVersion();
      final build = (v?['versionCode'] as num?)?.toInt();
      if (build == null) return;

      final res = await ApiClient().get(_latestPath, queryParameters: {'build': build, 'platform': 'android'});
      final update = (res.data is Map) ? res.data['update'] : null;
      if (update is! Map) {
        status.value = null;
        return;
      }
      final newBuild = (update['versionCode'] as num?)?.toInt() ?? 0;
      final sha = update['sha256']?.toString() ?? '';
      final path = update['downloadPath']?.toString() ?? '';
      if (newBuild <= build || sha.isEmpty || path.isEmpty) return;

      final dir = await _channel.invokeMethod<String>('updateDir');
      if (dir == null) return;
      final file = File('$dir/bharatlytics-$newBuild.apk');
      // Clear older downloads; keep this one if it is already complete.
      for (final f in Directory(dir).listSync().whereType<File>()) {
        if (f.path != file.path) {
          try { f.deleteSync(); } catch (_) {}
        }
      }
      final expectedSize = (update['size'] as num?)?.toInt();
      if (!file.existsSync() || (expectedSize != null && file.lengthSync() != expectedSize)) {
        status.value = 'Update available (v${update['versionName']}) — downloading…';
        // The client's normal 12 s limits are for API calls, not a large file on a slow link.
        await ApiClient().dio.download(
          path,
          file.path,
          options: Options(receiveTimeout: const Duration(minutes: 10), sendTimeout: const Duration(minutes: 1)),
          onReceiveProgress: (received, total) {
            final denom = total > 0 ? total : (expectedSize ?? 0);
            if (denom > 0) {
              final pct = ((received / denom) * 100).clamp(0, 100).toInt();
              status.value = 'Downloading v${update['versionName']} ($pct%)…';
            }
          },
        );
      }

      status.value = 'Installing v${update['versionName']}…';
      final r = await _channel.invokeMethod<Map>('install', {'path': file.path, 'sha256': sha});
      final ok = r?['ok'] == true;
      if (!ok) {
        final err = r?['error']?.toString() ?? 'install_failed';
        status.value = err == 'needs_permission'
            ? 'Allow "Install unknown apps" for Bharatlytics to receive updates'
            : err == 'checksum_mismatch'
                ? 'Downloaded update was damaged; it will be fetched again'
                : 'Update could not be installed ($err)';
      }
    } catch (e) {
      debugPrint('[AppUpdate] check failed: $e');
    } finally {
      _busy = false;
    }
  }
}

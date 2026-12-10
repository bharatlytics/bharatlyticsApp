import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Dart side of the `bharatlytics/device_network` channel (MainActivity.kt).
///
/// Every call is safe on platforms without the native side (iOS, desktop,
/// tests): it degrades to a no-op / `false` instead of throwing.
class DeviceNetwork {
  DeviceNetwork._() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'hotspotLost') hotspotLost.value++;
    });
  }
  static final DeviceNetwork instance = DeviceNetwork._();

  static const MethodChannel _channel = MethodChannel('bharatlytics/device_network');

  /// Increments whenever the joined controller hotspot drops.
  final ValueNotifier<int> hotspotLost = ValueNotifier(0);

  Future<void> keepScreenOn(bool on) async {
    try {
      await _channel.invokeMethod('keepScreenOn', {'on': on});
    } catch (_) {}
  }

  Future<int> sdkInt() async {
    try {
      return (await _channel.invokeMethod<int>('sdkInt')) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  Future<bool> ensureWifiPermission() async {
    try {
      if (await _channel.invokeMethod<bool>('hasNearbyWifiPermission') == true) return true;
      return (await _channel.invokeMethod<bool>('requestNearbyWifi')) == true;
    } catch (_) {
      return false;
    }
  }

  /// Joins [ssid] (WPA2) and binds app traffic to it. Shows Android's system
  /// "connect to device" prompt. Returns `(ok, error)`; error codes:
  /// unavailable, permission_denied, unsupported_os, missing_credentials.
  Future<({bool ok, String? error})> connectHotspot({
    required String ssid,
    required String password,
    Duration timeout = const Duration(seconds: 45),
  }) async {
    try {
      final res = await _channel.invokeMethod<Map>('connectHotspot', {
        'ssid': ssid,
        'password': password,
        'timeoutMs': timeout.inMilliseconds,
      });
      return (ok: res?['ok'] == true, error: res?['error']?.toString());
    } on MissingPluginException {
      return (ok: false, error: 'unsupported_os');
    } catch (e) {
      return (ok: false, error: e.toString());
    }
  }

  /// Pre-Android-10 path: bind to the Wi-Fi the operator joined in Settings.
  Future<bool> bindToCurrentWifi() async {
    try {
      return (await _channel.invokeMethod<bool>('bindToCurrentWifi')) == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> releaseHotspot() async {
    try {
      await _channel.invokeMethod('releaseHotspot');
    } catch (_) {}
  }

  Future<void> openWifiSettings() async {
    try {
      await _channel.invokeMethod('openWifiSettings');
    } catch (_) {}
  }
}

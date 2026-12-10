import 'dart:io';
import 'package:geolocator/geolocator.dart';
import '../utils/log.dart';

class DeviceFingerprintService {
  static Map<String, dynamic>? _cachedLocation;
  static DateTime? _lastAcquiredTime;

  /// Synchronous: returns whatever location is currently cached, or a default.
  /// Used by the API interceptor so it NEVER blocks HTTP requests.
  static Map<String, dynamic> getCachedLocation() {
    if (_cachedLocation != null) {
      return {
        ..._cachedLocation!,
        'cachedAt': _lastAcquiredTime?.toIso8601String(),
      };
    }
    return {
      'latitude': 0.0,
      'longitude': 0.0,
      'accuracy': 0.0,
      'source': 'PENDING',
    };
  }

  static Map<String, dynamic> collectSessionTelemetry() {
    return {
      'platform': Platform.operatingSystem,
      'osVersion': Platform.operatingSystemVersion,
      'isMobileApp': true,
      'appEngine': 'Flutter/Dart Enterprise Runtime',
      'locale': Platform.localeName,
      'timestamp': DateTime.now().toUtc().toIso8601String(),
      'securityTier': 'ZERO_TRUST_HARDWARE_FINGERPRINTED',
      'clientCapabilities': {
        'biometrics': true,
        'secureStorage': true,
        'gpsWatch': true,
        'webSocketTelemetry': true,
      },
    };
  }

  /// Acquires real high-precision GPS coordinates from device hardware,
  /// with automatic fallback to the last known position. When no fix exists,
  /// an empty (0,0 / UNAVAILABLE) location is returned and the server derives
  /// approximate location from the request IP — no third-party lookup.
  static Future<Map<String, dynamic>> acquireDeviceLocation({bool forceFresh = false}) async {
    // For non-fresh calls, return ANY cached location immediately
    if (!forceFresh && _cachedLocation != null) {
      return _cachedLocation!;
    }

    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        logDebug('[DeviceLocation] Location service is disabled on device');
        return await _fallbackToCachedOrNetwork();
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        logDebug('[DeviceLocation] Location permission denied: $permission');
        return await _fallbackToCachedOrNetwork();
      }

      // Try acquiring precise hardware GPS position
      final position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 8),
      );

      final locationMap = {
        'latitude': position.latitude,
        'longitude': position.longitude,
        'accuracy': position.accuracy,
        'altitude': position.altitude,
        'heading': position.heading,
        'speed': position.speed,
        'source': 'HARDWARE_GPS_PRECISION',
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      };

      _cachedLocation = locationMap;
      _lastAcquiredTime = DateTime.now();
      return locationMap;
    } catch (e) {
      logDebug('[DeviceLocation] GPS hardware fix error: $e');
      return await _fallbackToCachedOrNetwork();
    }
  }

  static Future<Map<String, dynamic>> _fallbackToCachedOrNetwork() async {
    try {
      final lastKnown = await Geolocator.getLastKnownPosition();
      if (lastKnown != null) {
        final locationMap = {
          'latitude': lastKnown.latitude,
          'longitude': lastKnown.longitude,
          'accuracy': lastKnown.accuracy,
          'altitude': lastKnown.altitude,
          'source': 'HARDWARE_GPS_CACHED',
          'timestamp': DateTime.now().toUtc().toIso8601String(),
        };
        _cachedLocation = locationMap;
        _lastAcquiredTime = DateTime.now();
        return locationMap;
      }
    } catch (_) {}

    return _cachedLocation ?? _unavailableLocation();
  }

  /// No GPS fix available. Never fabricate coordinates: a zero location makes
  /// the server fall back to its own IP geolocation (heartbeat route).
  static Map<String, dynamic> _unavailableLocation() {
    return {
      'latitude': 0.0,
      'longitude': 0.0,
      'accuracy': 0.0,
      'source': 'UNAVAILABLE',
      'timestamp': DateTime.now().toUtc().toIso8601String(),
    };
  }
}

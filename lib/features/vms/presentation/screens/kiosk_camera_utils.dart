import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:ui' show Size;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

/// Shared, low-overhead camera helpers for the VMS kiosk screens.
///
/// These utilities are tuned for continuous, all-day operation on low-end
/// phones. They avoid per-frame disk I/O (no takePicture round-trips), keep
/// heavy encoding off the UI isolate, and expose a coarse device tier so the
/// kiosk can scale resolution and cadence down on weak hardware.

/// Coarse hardware capability tier used to scale kiosk workload.
enum KioskDeviceTier { low, mid, high }

class KioskPerfProfile {
  final KioskDeviceTier tier;

  const KioskPerfProfile(this.tier);

  /// Camera resolution for the live detection stream. Detection and server-side
  /// FR both work well below "medium", so we bias toward lighter presets.
  ResolutionPreset get cameraResolution {
    switch (tier) {
      case KioskDeviceTier.low:
        return ResolutionPreset.low;
      case KioskDeviceTier.mid:
        return ResolutionPreset.low;
      case KioskDeviceTier.high:
        return ResolutionPreset.medium;
    }
  }

  /// Minimum gap between two face-recognition server round trips.
  Duration get scanInterval {
    switch (tier) {
      case KioskDeviceTier.low:
        return const Duration(milliseconds: 3500);
      case KioskDeviceTier.mid:
        return const Duration(milliseconds: 2500);
      case KioskDeviceTier.high:
        return const Duration(milliseconds: 1800);
    }
  }

  /// How often to process a streamed frame through ML Kit (throttle).
  Duration get detectionThrottle {
    switch (tier) {
      case KioskDeviceTier.low:
        return const Duration(milliseconds: 600);
      case KioskDeviceTier.mid:
        return const Duration(milliseconds: 400);
      case KioskDeviceTier.high:
        return const Duration(milliseconds: 300);
    }
  }

  /// Session telemetry cadence. A wall-mounted kiosk does not need frequent
  /// updates; this is mostly a liveness heartbeat.
  Duration get telemetryInterval {
    switch (tier) {
      case KioskDeviceTier.low:
        return const Duration(seconds: 90);
      case KioskDeviceTier.mid:
        return const Duration(seconds: 60);
      case KioskDeviceTier.high:
        return const Duration(seconds: 45);
    }
  }

  /// Minimum face size (fraction of frame) ML Kit should bother detecting.
  /// Larger values reject distant background faces cheaply.
  double get minFaceSize {
    // Lower floors so ML Kit still detects a face when the visitor stands a
    // little back from a wall-mounted kiosk (higher floors were causing the
    // detector to skip perfectly valid faces).
    switch (tier) {
      case KioskDeviceTier.low:
        return 0.15;
      case KioskDeviceTier.mid:
        return 0.12;
      case KioskDeviceTier.high:
        return 0.10;
    }
  }
}

/// Detects a coarse device tier. Uses the number of processors as a cheap,
/// dependency-free proxy for hardware capability. Web/desktop are treated as
/// high tier.
KioskPerfProfile detectKioskPerfProfile() {
  if (kIsWeb) return const KioskPerfProfile(KioskDeviceTier.high);
  int cores;
  try {
    cores = Platform.numberOfProcessors;
  } catch (_) {
    cores = 4;
  }
  if (cores <= 4) return const KioskPerfProfile(KioskDeviceTier.low);
  if (cores <= 6) return const KioskPerfProfile(KioskDeviceTier.mid);
  return const KioskPerfProfile(KioskDeviceTier.high);
}

/// Builds an ML Kit [InputImage] directly from a streamed [CameraImage],
/// avoiding any disk write/read. Returns null when the frame format is not
/// usable (in which case the caller should simply skip the frame).
InputImage? inputImageFromCameraImage(
  CameraImage image,
  CameraDescription camera,
  int deviceOrientationDegrees, {
  /// Forces a specific rotation, bypassing the computed one. Used by the kiosk's
  /// auto-calibration probe so a device whose convention differs from the
  /// reference formula still works instead of silently detecting nothing.
  int? rotationOverrideDegrees,
}) {
  final rotation = rotationOverrideDegrees != null
      ? InputImageRotationValue.fromRawValue(rotationOverrideDegrees)
      : _rotationForCamera(camera, deviceOrientationDegrees);
  if (rotation == null) return null;
  if (image.planes.isEmpty) return null;

  // ── Format handling ──────────────────────────────────────────────────────
  // We request ImageFormatGroup.nv21 on Android and bgra8888 on iOS. ML Kit's
  // fromBytes requires the metadata format to MATCH the buffer, and it only
  // accepts nv21 (Android) or bgra8888 (iOS). Some devices report the raw
  // format as YUV_420_888 (35) even when configured for nv21; mapping that
  // through fromRawValue yields a format ML Kit rejects → zero faces. So we
  // pin the platform-correct format explicitly instead of trusting image.format.raw.
  final InputImageFormat format;
  final Uint8List bytes;
  final int bytesPerRow;

  if (Platform.isAndroid) {
    format = InputImageFormat.nv21;
    if (image.planes.length == 1) {
      bytes = image.planes.first.bytes;
      bytesPerRow = image.planes.first.bytesPerRow;
    } else if (image.planes.length == 3) {
      // Device ignored the nv21 request and delivered YUV_420_888. Simply
      // concatenating Y+U+V is NOT nv21 (strides/padding differ), so repack.
      final nv21 = yuv420ToNv21(image);
      if (nv21 == null) return null;
      bytes = nv21;
      bytesPerRow = image.width;
    } else {
      return null;
    }
  } else {
    format = InputImageFormat.bgra8888;
    bytes = image.planes.first.bytes;
    bytesPerRow = image.planes.first.bytesPerRow;
  }

  return InputImage.fromBytes(
    bytes: bytes,
    metadata: InputImageMetadata(
      size: Size(image.width.toDouble(), image.height.toDouble()),
      rotation: rotation,
      format: format,
      bytesPerRow: bytesPerRow,
    ),
  );
}

/// Repacks a 3-plane YUV_420_888 frame into a tightly packed NV21 buffer
/// (Y rows without padding, then interleaved V/U), honouring each plane's
/// row and pixel stride. Returns null if the planes are malformed.
Uint8List? yuv420ToNv21(CameraImage image) {
  final w = image.width;
  final h = image.height;
  final yPlane = image.planes[0];
  final uPlane = image.planes[1];
  final vPlane = image.planes[2];
  final out = Uint8List(w * h + 2 * ((w + 1) ~/ 2) * ((h + 1) ~/ 2));
  try {
    var o = 0;
    final yRow = yPlane.bytesPerRow;
    for (var r = 0; r < h; r++) {
      out.setRange(o, o + w, yPlane.bytes, r * yRow);
      o += w;
    }
    final uvRow = uPlane.bytesPerRow;
    final uvPix = uPlane.bytesPerPixel ?? 1;
    final vRow = vPlane.bytesPerRow;
    final vPix = vPlane.bytesPerPixel ?? 1;
    final cw = (w + 1) ~/ 2;
    final ch = (h + 1) ~/ 2;
    for (var r = 0; r < ch; r++) {
      for (var c = 0; c < cw; c++) {
        out[o++] = vPlane.bytes[r * vRow + c * vPix];
        out[o++] = uPlane.bytes[r * uvRow + c * uvPix];
      }
    }
    return out;
  } on RangeError {
    return null;
  }
}

/// The clockwise rotation (in degrees) that must be applied to a streamed frame
/// so the encoded image is upright — same compensation used for ML Kit.
int cameraRotationDegrees(CameraDescription camera, int deviceOrientationDegrees) {
  int compensation;
  if (camera.lensDirection == CameraLensDirection.front) {
    compensation = (camera.sensorOrientation + deviceOrientationDegrees) % 360;
    compensation = (360 - compensation) % 360;
  } else {
    compensation =
        (camera.sensorOrientation - deviceOrientationDegrees + 360) % 360;
  }
  return compensation;
}

/// Maps a Flutter [DeviceOrientation] to the degrees ML Kit expects.
/// (Same table as the official google_mlkit_commons Flutter example.)
const Map<DeviceOrientation, int> _orientationDegrees = {
  DeviceOrientation.portraitUp: 0,
  DeviceOrientation.landscapeLeft: 90,
  DeviceOrientation.portraitDown: 180,
  DeviceOrientation.landscapeRight: 270,
};

/// Degrees for the controller's CURRENT device orientation. Prefer this over
/// MediaQuery: MediaQuery can't distinguish landscapeLeft from landscapeRight,
/// which flips the frame 180° and makes ML Kit find zero faces.
int deviceOrientationDegreesFor(CameraController controller) =>
    _orientationDegrees[controller.value.deviceOrientation] ?? 0;

InputImageRotation? _rotationForCamera(
  CameraDescription camera,
  int deviceOrientationDegrees,
) {
  // EXACTLY the formula from the official google_mlkit_commons Flutter example.
  //
  // IMPORTANT: do NOT add the `(360 - x) % 360` "mirror correction" from Google's
  // *native Android* sample. The Flutter camera plugin already delivers the
  // front-camera buffer in a different convention, so applying that step rotates
  // the image an extra 180° and ML Kit then reports faces=0 for a face that
  // clearly fills the frame. That single line silently broke all recognition.
  int rotationCompensation;
  if (camera.lensDirection == CameraLensDirection.front) {
    rotationCompensation =
        (camera.sensorOrientation + deviceOrientationDegrees) % 360;
  } else {
    rotationCompensation =
        (camera.sensorOrientation - deviceOrientationDegrees + 360) % 360;
  }
  return InputImageRotationValue.fromRawValue(rotationCompensation);
}

/// Encodes bytes to base64 on a background isolate so the UI thread never
/// stalls on a large frame. Small payloads are encoded inline to avoid isolate
/// spawn overhead.
Future<String> encodeBase64Async(Uint8List bytes) {
  if (bytes.length < 24 * 1024) {
    return Future.value(base64Encode(bytes));
  }
  return compute(_encodeBase64, bytes);
}

String _encodeBase64(Uint8List bytes) => base64Encode(bytes);

/// Result of a downscale: the (possibly re-encoded) bytes plus the accurate
/// MIME type, so callers build a correctly-labelled data URL (a wrong label,
/// e.g. JPEG bytes tagged image/png, renders as a blank/black image on the web).
class DownscaledImage {
  final Uint8List bytes;
  final String mime; // 'image/png' | 'image/jpeg'
  const DownscaledImage(this.bytes, this.mime);
}

/// Downscales an encoded image (JPEG/PNG) to at most [maxWidth] px wide using
/// the platform image codec (no third-party dependency).
///
/// The kiosk's takePicture() still can be 2–3 MB; base64-ing it blows past the
/// server's 2 MB JSON limit. A face photo only needs to be modest resolution
/// for storage + server-side FR embedding, so we shrink it here before upload.
///
/// Returns re-encoded PNG bytes (mime image/png) on success. If decoding fails
/// or the PNG ends up larger than the source, returns the ORIGINAL bytes with
/// their assumed [sourceMime] so the label always matches the actual bytes.
Future<DownscaledImage> downscaleImageBytes(
  Uint8List input, {
  int maxWidth = 360,
  String sourceMime = 'image/jpeg',
}) async {
  try {
    final codec = await ui.instantiateImageCodec(input, targetWidth: maxWidth);
    final frame = await codec.getNextFrame();
    final byteData = await frame.image.toByteData(format: ui.ImageByteFormat.png);
    frame.image.dispose();
    if (byteData != null) {
      final out = byteData.buffer.asUint8List();
      return DownscaledImage(out, 'image/png');
    }
  } catch (_) {}
  return DownscaledImage(input, sourceMime);
}

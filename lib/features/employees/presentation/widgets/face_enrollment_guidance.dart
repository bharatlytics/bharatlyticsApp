import 'dart:typed_data';
import 'dart:ui' show Rect, Size;

import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

/// Pure, UI-free quality gate for guided face enrollment.
///
/// Thresholds are deliberately a little STRICTER than the server's
/// registration gate (fr_service.validate_registration_face: |yaw|,|pitch|,
/// |roll| <= 16°, face >= 70 px, brightness 40..225, one significant face) so a
/// frame that passes on-device almost always passes server validation too.

enum EnrollPose { center, firstSide, secondSide }

/// Why the current frame is not yet acceptable. Ordered roughly by priority:
/// the first failing check is the one shown to the user.
enum FaceIssue {
  none,
  noFace,
  multipleFaces,
  tooFar,
  tooClose,
  offCenter,
  tooDark,
  tooBright,
  headTilted,
  lookUpDown,
  eyesClosed,
  lookStraight,
  turnMore,
  turnLess,
  turnOtherWay,
  moving,
}

class EnrollmentThresholds {
  /// Face width as a fraction of the upright frame width.
  final double minFaceWidth;
  final double maxFaceWidth;

  /// Max offset of the face centre from the guide centre (fraction of frame).
  final double maxCenterOffsetX;
  final double maxCenterOffsetY;

  /// Guide centre (fraction of frame) — slightly above middle, like the oval.
  final double guideCenterY;

  final double maxRoll;
  final double maxPitch;

  /// Frontal pose window for the centre shot.
  final double maxCenterYaw;

  /// Side-pose yaw window (absolute degrees).
  final double minSideYaw;
  final double maxSideYaw;

  /// Mean luma (0..255) window measured over the central region of the frame.
  final double minBrightness;
  final double maxBrightness;

  /// Eyes-open probability floor (ignored when ML Kit returns null).
  final double minEyeOpen;

  /// Max frame-to-frame movement of the face centre (fraction of frame width)
  /// still counted as "holding steady".
  final double maxJitter;

  /// Secondary faces narrower than this fraction of the primary are ignored,
  /// matching the server's FR_REG_SECONDARY_FACE_RATIO.
  final double secondaryFaceRatio;

  const EnrollmentThresholds({
    this.minFaceWidth = 0.30,
    this.maxFaceWidth = 0.72,
    this.maxCenterOffsetX = 0.14,
    this.maxCenterOffsetY = 0.16,
    this.guideCenterY = 0.46,
    this.maxRoll = 12,
    this.maxPitch = 14,
    this.maxCenterYaw = 9,
    this.minSideYaw = 18,
    this.maxSideYaw = 42,
    this.minBrightness = 55,
    this.maxBrightness = 215,
    this.minEyeOpen = 0.35,
    this.maxJitter = 0.035,
    this.secondaryFaceRatio = 0.2,
  });
}

class FrameAssessment {
  final FaceIssue issue;
  final Face? face;

  /// Signed yaw of the primary face (ML Kit headEulerAngleY), if any.
  final double? yaw;

  const FrameAssessment(this.issue, {this.face, this.yaw});

  bool get ok => issue == FaceIssue.none;
}

/// Evaluates one detection result against the requirements for [pose].
///
/// [uprightSize] is the frame size in the coordinate space ML Kit reports
/// bounding boxes in (i.e. after rotation). [avoidYawSign] is the yaw sign of
/// the side already captured, so a side pose must turn the opposite way.
/// [previousCenter] is the primary face centre from the last
/// evaluated frame (normalised), used for the steadiness check.
FrameAssessment assessFrame({
  required List<Face> faces,
  required Size uprightSize,
  required EnrollPose pose,
  double? brightness,
  int? avoidYawSign,
  ({double x, double y})? previousCenter,
  EnrollmentThresholds t = const EnrollmentThresholds(),
}) {
  if (faces.isEmpty || uprightSize.width <= 0 || uprightSize.height <= 0) {
    return const FrameAssessment(FaceIssue.noFace);
  }

  final sorted = [...faces]
    ..sort((a, b) => b.boundingBox.width.compareTo(a.boundingBox.width));
  final primary = sorted.first;
  final pw = primary.boundingBox.width;
  final competing =
      sorted.skip(1).where((f) => f.boundingBox.width >= pw * t.secondaryFaceRatio);
  if (competing.isNotEmpty) {
    return FrameAssessment(FaceIssue.multipleFaces, face: primary);
  }

  final Rect box = primary.boundingBox;
  final widthFrac = box.width / uprightSize.width;
  if (widthFrac < t.minFaceWidth) return FrameAssessment(FaceIssue.tooFar, face: primary);
  if (widthFrac > t.maxFaceWidth) return FrameAssessment(FaceIssue.tooClose, face: primary);

  final cx = box.center.dx / uprightSize.width;
  final cy = box.center.dy / uprightSize.height;
  if ((cx - 0.5).abs() > t.maxCenterOffsetX || (cy - t.guideCenterY).abs() > t.maxCenterOffsetY) {
    return FrameAssessment(FaceIssue.offCenter, face: primary);
  }

  if (brightness != null) {
    if (brightness < t.minBrightness) return FrameAssessment(FaceIssue.tooDark, face: primary);
    if (brightness > t.maxBrightness) return FrameAssessment(FaceIssue.tooBright, face: primary);
  }

  final roll = primary.headEulerAngleZ ?? 0;
  final pitch = primary.headEulerAngleX ?? 0;
  final yaw = primary.headEulerAngleY ?? 0;

  if (roll.abs() > t.maxRoll) return FrameAssessment(FaceIssue.headTilted, face: primary, yaw: yaw);
  if (pitch.abs() > t.maxPitch) return FrameAssessment(FaceIssue.lookUpDown, face: primary, yaw: yaw);

  // Eye-open probabilities are unreliable at large yaw; only enforce frontally.
  if (pose == EnrollPose.center) {
    final l = primary.leftEyeOpenProbability;
    final r = primary.rightEyeOpenProbability;
    if (l != null && r != null && (l < t.minEyeOpen || r < t.minEyeOpen)) {
      return FrameAssessment(FaceIssue.eyesClosed, face: primary, yaw: yaw);
    }
  }

  switch (pose) {
    case EnrollPose.center:
      if (yaw.abs() > t.maxCenterYaw) {
        return FrameAssessment(FaceIssue.lookStraight, face: primary, yaw: yaw);
      }
      break;
    case EnrollPose.firstSide:
    case EnrollPose.secondSide:
      if (avoidYawSign != null &&
          yaw.abs() >= t.minSideYaw * 0.5 &&
          yaw.sign.toInt() == avoidYawSign) {
        return FrameAssessment(FaceIssue.turnOtherWay, face: primary, yaw: yaw);
      }
      if (yaw.abs() < t.minSideYaw) return FrameAssessment(FaceIssue.turnMore, face: primary, yaw: yaw);
      if (yaw.abs() > t.maxSideYaw) return FrameAssessment(FaceIssue.turnLess, face: primary, yaw: yaw);
      break;
  }

  if (previousCenter != null) {
    final dx = (cx - previousCenter.x).abs();
    final dy = (cy - previousCenter.y).abs();
    if (dx > t.maxJitter || dy > t.maxJitter) {
      return FrameAssessment(FaceIssue.moving, face: primary, yaw: yaw);
    }
  }

  return FrameAssessment(FaceIssue.none, face: primary, yaw: yaw);
}

/// Normalised centre of a face box within [uprightSize].
({double x, double y}) faceCenter(Face face, Size uprightSize) => (
      x: face.boundingBox.center.dx / uprightSize.width,
      y: face.boundingBox.center.dy / uprightSize.height,
    );

/// Short instruction for an issue, phrased as an action.
String issueMessage(FaceIssue issue, EnrollPose pose) {
  switch (issue) {
    case FaceIssue.none:
      return 'Perfect, hold still';
    case FaceIssue.noFace:
      return 'Place your face inside the oval';
    case FaceIssue.multipleFaces:
      return 'Only one person should be in view';
    case FaceIssue.tooFar:
      return 'Move a little closer';
    case FaceIssue.tooClose:
      return 'Move back a little';
    case FaceIssue.offCenter:
      return 'Center your face in the oval';
    case FaceIssue.tooDark:
      return 'Too dark. Face a window or light';
    case FaceIssue.tooBright:
      return 'Too bright. Avoid direct light';
    case FaceIssue.headTilted:
      return 'Keep your head level';
    case FaceIssue.lookUpDown:
      return 'Keep your chin level';
    case FaceIssue.eyesClosed:
      return 'Keep your eyes open';
    case FaceIssue.lookStraight:
      return 'Look straight at the camera';
    case FaceIssue.turnMore:
      return pose == EnrollPose.firstSide
          ? 'Slowly turn your head to one side'
          : 'Now slowly turn to the other side';
    case FaceIssue.turnLess:
      return 'Turned too far. Ease back a little';
    case FaceIssue.turnOtherWay:
      return 'Turn to the other side';
    case FaceIssue.moving:
      return 'Hold still';
  }
}

/// Maps server FR validation codes to user-facing guidance.
String serverCodeMessage(String? code, String? fallback) {
  switch (code) {
    case 'NO_FACE':
      return 'No face found in the photo. Retake with the face clearly visible.';
    case 'MULTIPLE_FACES':
      return 'More than one face in the photo. Make sure only one person is in view.';
    case 'FACE_TOO_SMALL':
      return 'Face is too small. Move closer to the camera.';
    case 'POSE_YAW':
      return 'Face was not looking straight at the camera.';
    case 'POSE_PITCH':
      return 'Head was tilted up or down. Keep the chin level.';
    case 'POSE_ROLL':
      return 'Head was tilted sideways. Keep the head level.';
    case 'TOO_DARK':
      return 'Photo is too dark. Move to a brighter spot.';
    case 'OVEREXPOSED':
      return 'Photo is overexposed. Avoid direct light on the face.';
    case 'BLURRY':
      return 'Photo is blurry. Hold the phone steady and retake.';
    case 'BAD_IMAGE':
      return 'The photo could not be read. Please retake.';
  }
  return (fallback == null || fallback.isEmpty) ? 'Photo did not pass quality checks. Please retake.' : fallback;
}

/// Mean luma (0..255) of the central 40% x 40% region of a streamed frame.
///
/// Sampling the centre keeps this rotation-independent and roughly tracks the
/// face, which is what the server's brightness check measures.
/// [isNv21] selects Y-plane sampling (Android) vs BGRA (iOS).
double? centralBrightness({
  required Uint8List bytes,
  required int width,
  required int height,
  required int bytesPerRow,
  required bool isNv21,
}) {
  if (width <= 0 || height <= 0) return null;
  final x0 = (width * 0.3).floor();
  final x1 = (width * 0.7).floor();
  final y0 = (height * 0.3).floor();
  final y1 = (height * 0.7).floor();
  const step = 6;
  var sum = 0;
  var n = 0;
  for (var y = y0; y < y1; y += step) {
    final row = y * bytesPerRow;
    for (var x = x0; x < x1; x += step) {
      if (isNv21) {
        final i = row + x;
        if (i >= bytes.length) continue;
        sum += bytes[i];
      } else {
        final i = row + x * 4;
        if (i + 2 >= bytes.length) continue;
        // BGRA → Rec.601 luma (integer approximation).
        sum += (29 * bytes[i] + 150 * bytes[i + 1] + 77 * bytes[i + 2]) >> 8;
      }
      n++;
    }
  }
  return n == 0 ? null : sum / n;
}

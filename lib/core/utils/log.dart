import 'package:flutter/foundation.dart';

/// Debug-only logging. Compiled to a no-op in profile/release builds so tokens,
/// headers, user JSON and other PII never reach device logs in production.
void logDebug(Object? message) {
  if (kDebugMode) debugPrint(message?.toString());
}

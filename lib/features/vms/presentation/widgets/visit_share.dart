import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../models/vms_visit_model.dart';

/// Shared helpers to send visitor communications over WhatsApp / SMS / the OS
/// share sheet, with proper, human-readable message bodies.
class VisitShare {
  const VisitShare._();

  static String _cleanPhone(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return '';
    // Default to India country code when a bare 10-digit number is given.
    return digits.length == 10 ? '91$digits' : digits;
  }

  /// Message body for a fully-issued digital gate pass.
  static String passMessage(VmsVisitModel visit, {String? companyName}) {
    final passCode = visit.passCode ?? visit.id;
    final passUrl = visit.passLink ?? 'https://app.bharatlytics.com/blgroup/vms/pass/$passCode';
    final arrival = visit.expectedArrival != null
        ? DateFormat('EEE, d MMM yyyy · hh:mm a').format(visit.expectedArrival!)
        : 'your scheduled time';

    return '🏛️ *${companyName ?? "Enterprise"} — Biometric Visitor Pass*\n\n'
        'Hello ${visit.visitorName},\n\n'
        'Your visit has been approved. Facility gates operate on automated Face Recognition Readers.\n\n'
        '👤 *Visitor:* ${visit.visitorName}\n'
        '👨‍💼 *Host:* ${visit.hostEmployeeName}\n'
        '🎯 *Purpose:* ${visit.purpose}\n'
        '🕒 *Scheduled Arrival:* $arrival\n'
        '🎫 *Clearance Pass Code:* $passCode\n'
        '🔗 *Digital Biometric Pass:* $passUrl\n\n'
        '⚡ *Turnstile Access:* Approach the face reader camera directly at the gate for touchless clearance.';
  }

  /// Message body inviting a visitor to complete their biometric self-registration.
  static String selfRegistrationMessage({
    required String visitorName,
    required String hostName,
    required String link,
    String? companyName,
    DateTime? expectedArrival,
    String? purpose,
  }) {
    final greetName = visitorName.trim().isNotEmpty ? visitorName.trim() : 'there';
    final whenLine = expectedArrival != null
        ? '🕒 *Arrival Window:* ${DateFormat('EEE, d MMM yyyy · hh:mm a').format(expectedArrival)}\n'
        : '';
    final purposeLine = (purpose != null && purpose.trim().isNotEmpty)
        ? '🎯 *Purpose:* ${purpose.trim()}\n'
        : '';

    return '🏛️ *${companyName ?? "Enterprise"} — Biometric Face Self-Registration*\n\n'
        'Hello $greetName,\n\n'
        'You have been invited by *$hostName* for an on-site visit. '
        'Our facility turnstiles operate on automated Biometric Face Recognition Readers.\n\n'
        'Please complete your one-time face photo registration & security pass clearance using the link below:\n\n'
        '$purposeLine'
        '$whenLine'
        '📸 *Register Biometric Face & Pass:* $link\n\n'
        'Once your photo selfie is registered, your digital entry credential will be activated at the gate turnstiles.';
  }

  /// Open WhatsApp directly for a phone number, optionally with a pre-filled message.
  /// Tries native app (whatsapp://) -> wa.me universal link -> web api.
  static Future<bool> openWhatsApp({
    required String phone,
    String? message,
  }) async {
    final p = _cleanPhone(phone);
    if (p.isEmpty) return false;

    final query = message != null && message.trim().isNotEmpty
        ? '&text=${Uri.encodeComponent(message.trim())}'
        : '';
    final webQuery = message != null && message.trim().isNotEmpty
        ? '?text=${Uri.encodeComponent(message.trim())}'
        : '';

    final nativeUri = Uri.parse('whatsapp://send?phone=$p$query');
    final waMeUri = Uri.parse('https://wa.me/$p$webQuery');
    final webUri = Uri.parse('https://api.whatsapp.com/send?phone=$p$query');

    // 1. Try native WhatsApp
    try {
      if (await launchUrl(nativeUri, mode: LaunchMode.externalApplication)) {
        return true;
      }
    } catch (_) {}

    // 2. Try wa.me universal link
    try {
      if (await launchUrl(waMeUri, mode: LaunchMode.externalApplication)) {
        return true;
      }
    } catch (_) {}

    // 3. Try api.whatsapp.com web link
    try {
      if (await launchUrl(webUri, mode: LaunchMode.externalApplication)) {
        return true;
      }
    } catch (_) {}

    return false;
  }

  /// Open WhatsApp (native → web → OS share fallback) with the given [message]
  /// pre-filled, optionally addressed to [phone].
  static Future<void> sendWhatsApp(String message, {String? phone}) async {
    final p = phone != null ? _cleanPhone(phone) : '';
    if (p.isNotEmpty) {
      final success = await openWhatsApp(phone: p, message: message);
      if (success) return;
    } else {
      final encoded = Uri.encodeComponent(message);
      final native = Uri.parse('whatsapp://send?text=$encoded');
      final web = Uri.parse('https://api.whatsapp.com/send?text=$encoded');
      try {
        if (await launchUrl(native, mode: LaunchMode.externalApplication)) return;
      } catch (_) {}
      try {
        if (await launchUrl(web, mode: LaunchMode.externalApplication)) return;
      } catch (_) {}
    }
    await Share.share(message);
  }

  /// Open the SMS composer with the message pre-filled.
  static Future<void> sendSms(String message, {String? phone}) async {
    final p = phone != null ? _cleanPhone(phone) : '';
    final uri = Uri.parse('sms:$p?body=${Uri.encodeComponent(message)}');
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      }
    } catch (_) {}
    await Share.share(message);
  }

  /// Generic OS share sheet.
  static Future<void> shareGeneric(String message) => Share.share(message);
}

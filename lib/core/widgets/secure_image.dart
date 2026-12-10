import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../network/api_client.dart';

/// Image loader for platform media.
///
///  • `data:image/...;base64,...` (walk-in / gate photos stored inline) is
///    decoded once and cached — `Image.network` cannot load data URIs at all.
///  • Platform URLs (`/api/...` on our host) are fetched WITH the session's
///    bearer token; the media routes are tenant-protected and refuse anonymous
///    requests, which is why photos used to fall back to initials.
///  • Anything else loads as a plain network image.
/// While loading, or if the image can't be loaded, [fallback] is shown.
class SecureImage extends StatefulWidget {
  final String? url;
  final BoxFit fit;
  final Widget fallback;
  final double? width;
  final double? height;

  const SecureImage({
    super.key,
    required this.url,
    required this.fallback,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
  });

  static const String _host = 'app.bharatlytics.com';
  static final Map<int, Uint8List> _dataCache = {};

  static Uint8List? decodeDataUri(String uri) {
    final key = uri.hashCode;
    final hit = _dataCache[key];
    if (hit != null) return hit;
    try {
      final comma = uri.indexOf(',');
      if (comma < 0) return null;
      final bytes = base64Decode(uri.substring(comma + 1).replaceAll(RegExp(r'\s'), ''));
      if (_dataCache.length > 120) _dataCache.remove(_dataCache.keys.first);
      _dataCache[key] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  @override
  State<SecureImage> createState() => _SecureImageState();
}

class _SecureImageState extends State<SecureImage> {
  String? _resolvedToken;
  String? _resolvedCompanyId;

  @override
  void initState() {
    super.initState();
    _resolvedToken = ApiClient.currentToken;
    _resolvedCompanyId = ApiClient.currentCompanyId;
    _loadStoredAuth();
  }

  Future<void> _loadStoredAuth() async {
    try {
      // Tokens live in secure storage, loaded into memory once per launch.
      await ApiClient.ensureSessionLoaded();
      if (mounted) {
        _resolvedToken = ApiClient.currentToken ?? _resolvedToken;
        _resolvedCompanyId = ApiClient.currentCompanyId ?? _resolvedCompanyId;
        setState(() {});
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    var u = widget.url?.trim();
    if (u == null || u.isEmpty) return widget.fallback;

    if (u.startsWith('data:')) {
      final bytes = SecureImage.decodeDataUri(u);
      if (bytes == null) return widget.fallback;
      return Image.memory(
        bytes,
        fit: widget.fit,
        width: widget.width,
        height: widget.height,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => widget.fallback,
      );
    }

    // Prepend base url if relative
    if (u.startsWith('/')) {
      final base = AppConfig.baseUrl.endsWith('/')
          ? AppConfig.baseUrl.substring(0, AppConfig.baseUrl.length - 1)
          : AppConfig.baseUrl;
      u = '$base$u';
    }

    final uri = Uri.tryParse(u);
    final baseUri = Uri.tryParse(AppConfig.baseUrl);
    final token = ApiClient.currentToken ?? _resolvedToken;
    final isOurHost = uri != null && (uri.host == SecureImage._host || (baseUri != null && uri.host == baseUri.host));

    final Map<String, String>? headers;
    if (isOurHost && token != null && token.isNotEmpty) {
      headers = {
        'Authorization': 'Bearer $token',
        if (_resolvedCompanyId != null && _resolvedCompanyId!.isNotEmpty)
          'x-company-id': _resolvedCompanyId!,
      };
    } else {
      headers = null;
    }

    return Image.network(
      u,
      fit: widget.fit,
      width: widget.width,
      height: widget.height,
      gaplessPlayback: true,
      headers: headers,
      loadingBuilder: (ctx, child, progress) => progress == null ? child : widget.fallback,
      errorBuilder: (_, __, ___) => widget.fallback,
    );
  }
}

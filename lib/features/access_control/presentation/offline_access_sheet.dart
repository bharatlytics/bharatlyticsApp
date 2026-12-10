import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/platform/device_network.dart';
import '../data/access_terminal_api.dart';
import '../data/local_control_client.dart';

/// Opens the offline (on-site) control flow for [controller].
///
/// Offline mode is PIN-gated operator control over the controller's own Wi-Fi
/// hotspot. Face recognition needs the platform, so it is not available here.
Future<void> showOfflineAccessSheet(BuildContext context, AcController controller) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    isDismissible: false,
    enableDrag: false,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (_) => _OfflineAccessSheet(controller: controller),
  );
}

enum _Stage { choose, credentials, connecting, control }

class _OfflineAccessSheet extends StatefulWidget {
  final AcController controller;
  const _OfflineAccessSheet({required this.controller});

  @override
  State<_OfflineAccessSheet> createState() => _OfflineAccessSheetState();
}

class _OfflineAccessSheetState extends State<_OfflineAccessSheet> {
  _Stage _stage = _Stage.choose;
  final _wifiCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  bool _obscureWifi = true;
  String? _error;
  String _progress = '';
  late final LocalControlClient _client = LocalControlClient(host: widget.controller.localHost);
  bool _hotspotJoined = false;
  int? _busyRelay;
  final List<String> _log = [];
  Timer? _idleTicker;
  int _sdk = 0;
  late final VoidCallback _lostListener;

  static const _reasons = [
    'Cloud outage — authorised entry',
    'Emergency evacuation',
    'Maintenance / technician',
    'Delivery / logistics',
  ];
  String? _reason;

  @override
  void initState() {
    super.initState();
    DeviceNetwork.instance.sdkInt().then((v) => mounted ? setState(() => _sdk = v) : null);
    _lostListener = () {
      if (!mounted || !_hotspotJoined) return;
      setState(() {
        _hotspotJoined = false;
        _client.signOut();
        _stage = _Stage.credentials;
        _error = 'The controller hotspot disconnected. It closes as soon as the controller is back online — '
            'if so, use the normal face terminal.';
      });
    };
    DeviceNetwork.instance.hotspotLost.addListener(_lostListener);
  }

  @override
  void dispose() {
    _idleTicker?.cancel();
    DeviceNetwork.instance.hotspotLost.removeListener(_lostListener);
    _wifiCtrl.dispose();
    _pinCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    _idleTicker?.cancel();
    _client.signOut();
    if (_hotspotJoined) await DeviceNetwork.instance.releaseHotspot();
    _hotspotJoined = false;
    if (mounted) Navigator.of(context).pop();
    // Back on the normal network: try to upload what was done offline.
    unawaited(OfflineEventStore.instance.sync());
  }

  // ── Connect ────────────────────────────────────────────────────────────────

  Future<void> _connect() async {
    final wifi = _wifiCtrl.text.trim();
    final pin = _pinCtrl.text.trim();
    if (wifi.length < 8) return setState(() => _error = 'Enter the hotspot Wi-Fi password (at least 8 characters).');
    if (pin.length != 8) return setState(() => _error = 'Enter the 8-character control PIN.');
    if (_reason == null) return setState(() => _error = 'Select why offline access is needed. It is recorded for audit.');

    setState(() {
      _stage = _Stage.connecting;
      _error = null;
      _progress = 'Requesting Wi-Fi permission…';
    });

    if (!await DeviceNetwork.instance.ensureWifiPermission()) {
      return _fail('Allow "Nearby devices" permission so the app can join the controller hotspot.');
    }

    if (!_hotspotJoined) {
      setState(() => _progress = 'Joining ${widget.controller.ssid}… confirm the system prompt.');
      final join = await DeviceNetwork.instance.connectHotspot(ssid: widget.controller.ssid, password: wifi);
      if (!join.ok) {
        if (join.error == 'unsupported_os') {
          return _fail('This Android version cannot join automatically. Tap "Open Wi-Fi settings", join '
              '${widget.controller.ssid}, come back and tap Connect again.', allowManual: true);
        }
        if (join.error == 'permission_denied') return _fail('Wi-Fi permission was denied.');
        return _fail('Could not join ${widget.controller.ssid}. Check the password, stay near the door, and make sure '
            'the controller has been offline for at least 45 seconds (it only raises the hotspot then).');
      }
      _hotspotJoined = true;
    }

    setState(() => _progress = 'Reaching the controller…');
    var reachable = false;
    for (var i = 0; i < 4 && !reachable; i++) {
      reachable = await _client.isReachable();
      if (!reachable) await Future.delayed(const Duration(milliseconds: 900));
    }
    if (!reachable) return _fail('Joined the hotspot but the controller is not answering at ${widget.controller.localHost}.');

    setState(() => _progress = 'Signing in with the control PIN…');
    final err = await _client.signIn(pin);
    if (err != null) return _fail(err, keepHotspot: true);

    _pinCtrl.clear(); // never keep the PIN around once used
    _startIdleTicker();
    setState(() {
      _stage = _Stage.control;
      _progress = '';
    });
  }

  Future<void> _connectManual() async {
    setState(() {
      _stage = _Stage.connecting;
      _error = null;
      _progress = 'Binding to the joined Wi-Fi…';
    });
    if (!await DeviceNetwork.instance.bindToCurrentWifi()) {
      return _fail('No Wi-Fi connection found. Join ${widget.controller.ssid} in Settings first.', allowManual: true);
    }
    _hotspotJoined = true;
    await _connect();
  }

  bool _offerManual = false;

  void _fail(String message, {bool allowManual = false, bool keepHotspot = false}) async {
    if (!keepHotspot && _hotspotJoined) {
      await DeviceNetwork.instance.releaseHotspot();
      _hotspotJoined = false;
    }
    if (!mounted) return;
    setState(() {
      _stage = _Stage.credentials;
      _error = message;
      _offerManual = allowManual || _sdk > 0 && _sdk < 29;
    });
  }

  void _startIdleTicker() {
    _idleTicker?.cancel();
    _idleTicker = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted) return;
      if (_stage == _Stage.control && !_client.isSignedIn) {
        _idleTicker?.cancel();
        setState(() {
          _stage = _Stage.credentials;
          _error = 'The local session timed out after 2 minutes idle. Enter the PIN again.';
        });
      }
    });
  }

  // ── Control ────────────────────────────────────────────────────────────────

  Future<void> _act(AcRelay relay, String action) async {
    if (_busyRelay != null) return;
    if (action == 'on') {
      final ok = await _confirmHoldOn(relay);
      if (ok != true) return;
    }
    HapticFeedback.mediumImpact();
    setState(() => _busyRelay = relay.index);
    final res = await _client.act(relay: relay.index, action: action);
    final note = [_reason, _noteCtrl.text.trim()].where((s) => s != null && s.isNotEmpty).join(' · ');
    await OfflineEventStore.instance.record(relay: relay.index, action: action, ok: res.error == null, note: note);
    if (!mounted) return;
    final stamp = TimeOfDay.now().format(context);
    setState(() {
      _busyRelay = null;
      _log.insert(0, res.error == null
          ? '$stamp  ${_actionLabel(action)} · ${relay.label}'
          : '$stamp  FAILED ${_actionLabel(action)} · ${relay.label}: ${res.error}');
      if (res.needsSignIn) {
        _stage = _Stage.credentials;
        _error = res.error;
      }
    });
  }

  Future<bool?> _confirmHoldOn(AcRelay relay) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hold relay ON?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: Text(
          '${relay.label} stays ON until you press OFF. If the controller loses its operator session it '
          'switches everything OFF after 2 minutes (fail-secure).',
          style: const TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Hold ON')),
        ],
      ),
    );
  }

  static String _actionLabel(String a) => a == 'pulse' ? 'Pulse' : (a == 'on' ? 'Hold ON' : 'OFF');

  // ── UI ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.9),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _header(),
                  const SizedBox(height: 12),
                  if (_error != null) _banner(_error!, const Color(0xFFB91C1C), const Color(0xFFFEF2F2), Icons.error_outline),
                  if (_stage == _Stage.choose) ..._chooseTransport(),
                  if (_stage == _Stage.credentials) ..._credentials(),
                  if (_stage == _Stage.connecting) _connecting(),
                  if (_stage == _Stage.control) ..._controls(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() => Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: const Color(0xFFFEF3C7), borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.wifi_tethering_rounded, color: Color(0xFFD97706), size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Offline access', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                Text(widget.controller.name, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
              ],
            ),
          ),
          IconButton(tooltip: 'Close offline access', onPressed: _close, icon: const Icon(Icons.close_rounded)),
        ],
      );

  Widget _banner(String text, Color fg, Color bg, IconData icon) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10), border: Border.all(color: fg.withValues(alpha: 0.25))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 16, color: fg),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: TextStyle(fontSize: 12, color: fg, height: 1.35))),
          ],
        ),
      );

  List<Widget> _chooseTransport() => [
        _banner(
          'Use this only when the platform is unreachable. Offline control is operated with the controller '
          'PIN; face recognition is not available offline. Every action is logged and synced later.',
          const Color(0xFF92400E),
          const Color(0xFFFFFBEB),
          Icons.info_outline,
        ),
        _transportTile(
          icon: Icons.wifi_rounded,
          title: 'Wi-Fi hotspot',
          subtitle: widget.controller.offlineEnabled
              ? 'Join "${widget.controller.ssid}". Raised by the controller after 45s without the cloud.'
              : 'Disabled for this controller by the administrator.',
          enabled: widget.controller.offlineEnabled,
          onTap: () => setState(() {
            _stage = _Stage.credentials;
            _error = null;
          }),
        ),
        const SizedBox(height: 8),
        _transportTile(
          icon: Icons.bluetooth_rounded,
          title: 'Bluetooth',
          subtitle: widget.controller.bluetoothSupported
              ? 'Connect over Bluetooth Low Energy.'
              : 'Not supported by this controller firmware. Needs a Bluetooth-capable firmware update.',
          enabled: false,
          onTap: null,
        ),
      ];

  Widget _transportTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool enabled,
    required VoidCallback? onTap,
  }) {
    return Semantics(
      button: enabled,
      enabled: enabled,
      label: '$title. $subtitle',
      child: Opacity(
        opacity: enabled ? 1 : 0.55,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: enabled ? onTap : null,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: enabled ? const Color(0xFF4F46E5) : const Color(0xFFE2E8F0)),
            ),
            child: Row(
              children: [
                Icon(icon, color: enabled ? const Color(0xFF4F46E5) : const Color(0xFF94A3B8)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(subtitle, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), height: 1.3)),
                    ],
                  ),
                ),
                if (enabled) const Icon(Icons.chevron_right_rounded, color: Color(0xFF4F46E5)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _credentials() => [
        Text('Hotspot: ${widget.controller.ssid}',
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF0F172A))),
        const SizedBox(height: 4),
        const Text(
          'Get the Wi-Fi password and control PIN from your security supervisor (Controller → Offline access in the '
          'web console). They are not stored on this phone.',
          style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B), height: 1.35),
        ),
        const SizedBox(height: 12),
        if (!_hotspotJoined)
          TextField(
            controller: _wifiCtrl,
            obscureText: _obscureWifi,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: 'Hotspot Wi-Fi password',
              border: const OutlineInputBorder(),
              isDense: true,
              suffixIcon: IconButton(
                tooltip: _obscureWifi ? 'Show password' : 'Hide password',
                icon: Icon(_obscureWifi ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                onPressed: () => setState(() => _obscureWifi = !_obscureWifi),
              ),
            ),
          ),
        if (!_hotspotJoined) const SizedBox(height: 10),
        TextField(
          controller: _pinCtrl,
          obscureText: true,
          maxLength: 8,
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: TextCapitalization.characters,
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9A-Fa-f]'))],
          decoration: const InputDecoration(labelText: 'Control PIN (8 characters)', border: OutlineInputBorder(), isDense: true),
        ),
        const SizedBox(height: 4),
        const Text('Reason (recorded for audit)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final r in _reasons)
              ChoiceChip(
                label: Text(r, style: const TextStyle(fontSize: 11.5)),
                selected: _reason == r,
                onSelected: (_) => setState(() => _reason = r),
              ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _noteCtrl,
          maxLength: 120,
          decoration: const InputDecoration(labelText: 'Note (optional)', border: OutlineInputBorder(), isDense: true),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 46,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF4F46E5),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: _connect,
            icon: const Icon(Icons.link_rounded, size: 18),
            label: Text(_hotspotJoined ? 'Sign in to controller' : 'Connect', style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ),
        if (_offerManual) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: DeviceNetwork.instance.openWifiSettings,
            icon: const Icon(Icons.settings_rounded, size: 18),
            label: const Text('Open Wi-Fi settings'),
          ),
          TextButton(onPressed: _connectManual, child: const Text("I've joined the hotspot — continue")),
        ],
      ];

  Widget _connecting() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Column(
          children: [
            const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.4)),
            const SizedBox(height: 14),
            Text(_progress, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569))),
          ],
        ),
      );

  List<Widget> _controls() {
    final relays = widget.controller.controllableRelays;
    return [
      _banner('Connected to ${widget.controller.ssid}. The local session ends after 2 minutes without a command.',
          const Color(0xFF166534), const Color(0xFFF0FDF4), Icons.check_circle_outline),
      for (final r in relays) _relayCard(r),
      if (_log.isNotEmpty) ...[
        const SizedBox(height: 6),
        const Text('This session', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        for (final l in _log.take(8))
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(l, style: const TextStyle(fontSize: 11, fontFamily: 'monospace', color: Color(0xFF475569))),
          ),
      ],
      const SizedBox(height: 10),
      OutlinedButton.icon(
        onPressed: _close,
        icon: const Icon(Icons.logout_rounded, size: 18),
        label: const Text('End offline session'),
      ),
    ];
  }

  Widget _relayCard(AcRelay r) {
    final busy = _busyRelay == r.index;
    final isPrimary = r.index == widget.controller.primaryRelay;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: isPrimary ? const Color(0xFF4F46E5) : const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('${r.label}${r.purpose.isNotEmpty ? ' · ${r.purpose}' : ''}',
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
              ),
              if (isPrimary)
                const Text('ACCESS RELAY', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF4F46E5))),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: SizedBox(
                  height: 44,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB), foregroundColor: Colors.white),
                    onPressed: busy ? null : () => _act(r, 'pulse'),
                    child: busy
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : Text('${r.actionVerb} ${r.defaultSeconds}s', style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: OutlinedButton(onPressed: busy ? null : () => _act(r, 'on'), child: const Text('Hold ON')),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: OutlinedButton(onPressed: busy ? null : () => _act(r, 'off'), child: const Text('OFF')),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

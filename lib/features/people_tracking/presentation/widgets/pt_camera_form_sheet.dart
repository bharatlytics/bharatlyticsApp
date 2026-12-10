import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../models/people_tracking_models.dart';
import '../../../../providers/people_tracking_provider.dart';
import '../../../../core/network/api_client.dart';
import '../pt_ui.dart';

/// Add / edit an IP camera. Builds the RTSP URL the same way the web
/// "Connect IP Camera" modal does (Hikvision / Dahua / CP Plus patterns).
///
/// Returns `true` from the sheet when the camera was saved.
class PtCameraFormSheet extends StatefulWidget {
  final PtCamera? camera;
  const PtCameraFormSheet({super.key, this.camera});

  static Future<bool?> show(BuildContext context, {PtCamera? camera}) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PtCameraFormSheet(camera: camera),
    );
  }

  @override
  State<PtCameraFormSheet> createState() => _PtCameraFormSheetState();
}

class _PtCameraFormSheetState extends State<PtCameraFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _location;
  late final TextEditingController _ip;
  late final TextEditingController _port;
  late final TextEditingController _user;
  late final TextEditingController _pass;
  late final TextEditingController _channel;
  late final TextEditingController _customUrl;

  String _classification = 'ENTRY';
  String _manufacturer = 'Hikvision';
  String _sourceType = 'DIRECT_CAMERA';
  String? _orgUnitId; // selected facility / org unit (optional)
  List<Map<String, String>> _orgUnits = const []; // {id, name}
  bool _loadingOrgUnits = false;
  bool _useCustomUrl = false;
  bool _updateConnection = true; // edit mode: off → stream URL left untouched
  bool _obscure = true;
  bool _saving = false;
  String? _error;

  bool get _isEdit => widget.camera != null;

  static const _classes = {
    'ENTRY': 'Entry (counts IN)',
    'EXIT': 'Exit (counts OUT)',
    'BIDIRECTIONAL': 'Bidirectional',
    'INTERNAL': 'Internal / area',
  };
  static const _brands = ['Hikvision', 'Dahua', 'CP Plus', 'Other'];

  @override
  void initState() {
    super.initState();
    final c = widget.camera;
    _name = TextEditingController(text: c?.name ?? '');
    _location = TextEditingController(text: c?.location ?? '');
    _ip = TextEditingController(text: c?.ipAddress ?? '');
    _port = TextEditingController(text: '${c?.port ?? 554}');
    _user = TextEditingController(text: 'admin');
    _pass = TextEditingController();
    _channel = TextEditingController(text: c?.nvrChannel ?? '1');
    _customUrl = TextEditingController();
    if (c != null) {
      _classification = _classes.containsKey(c.classification) ? c.classification : 'ENTRY';
      _manufacturer = _brands.firstWhere(
        (b) => b.toLowerCase() == c.manufacturer.toLowerCase(),
        orElse: () => c.manufacturer.isEmpty ? 'Hikvision' : 'Other',
      );
      _sourceType = c.sourceType == 'NVR_MULTIPLEX' ? 'NVR_MULTIPLEX' : 'DIRECT_CAMERA';
      _updateConnection = false;
      // Prefill the username from the masked URL (rtsp://user:****@host).
      final m = RegExp(r'^\w+://([^:@/]+):').firstMatch(c.rtspUrl);
      if (m != null) _user.text = Uri.decodeComponent(m.group(1)!);
      _orgUnitId = c.orgUnitId;
    }
    _loadOrgUnits();
  }

  /// Load the tenant's org units so a camera can be placed in a facility
  /// (required server-side for Level-1/Level-3 scoping of the feed).
  Future<void> _loadOrgUnits() async {
    setState(() => _loadingOrgUnits = true);
    try {
      final res = await ApiClient().get('/api/tenant/org/entities');
      final data = res.data;
      final list = (data is Map ? (data['entities'] ?? data['data'] ?? data['units']) : data);
      final units = <Map<String, String>>[];
      if (list is List) {
        for (final e in list) {
          if (e is Map) {
            final id = (e['_id'] ?? e['id'])?.toString();
            final name = (e['name'] ?? e['unitName'] ?? e['title'] ?? e['code'])?.toString();
            if (id != null && id.isNotEmpty) units.add({'id': id, 'name': name ?? id});
          }
        }
      }
      if (mounted) setState(() { _orgUnits = units; _loadingOrgUnits = false; });
    } catch (_) {
      if (mounted) setState(() => _loadingOrgUnits = false);
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _location, _ip, _port, _user, _pass, _channel, _customUrl]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Mirrors `buildRtspUrlFromInputs` in the web Cameras.jsx.
  String _buildRtspUrl() {
    if (_useCustomUrl) return _customUrl.text.trim();
    final u = Uri.encodeComponent(_user.text.trim());
    final p = Uri.encodeComponent(_pass.text);
    final ip = _ip.text.trim();
    final port = _port.text.trim().isEmpty ? '554' : _port.text.trim();
    final ch = _channel.text.trim().isEmpty ? '1' : _channel.text.trim();
    final auth = u.isEmpty ? '' : (p.isEmpty ? '$u@' : '$u:$p@');
    final brand = _manufacturer.toLowerCase();
    if (brand == 'dahua' || brand == 'cp plus') {
      final channel = _sourceType == 'NVR_MULTIPLEX' ? ch : '1';
      return 'rtsp://$auth$ip:$port/cam/realmonitor?channel=$channel&subtype=0';
    }
    // Hikvision (and generic default)
    if (_sourceType == 'NVR_MULTIPLEX') {
      final hikCh = ch.length == 1 ? '${ch}01' : ch;
      return 'rtsp://$auth$ip:$port/Streaming/Channels/$hikCh';
    }
    return 'rtsp://$auth$ip:$port/Streaming/Channels/101';
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final body = <String, dynamic>{
      'name': _name.text.trim(),
      'location': _location.text.trim(),
      'cameraClassification': _classification,
      'manufacturer': _manufacturer,
      'sourceType': _sourceType,
      if (_orgUnitId != null && _orgUnitId!.isNotEmpty) 'orgUnitId': _orgUnitId,
    };
    if (!_isEdit || _updateConnection) {
      body['rtspUrl'] = _buildRtspUrl();
      if (!_useCustomUrl) {
        body['ipAddress'] = _ip.text.trim();
        body['port'] = int.tryParse(_port.text.trim()) ?? 554;
        if (_sourceType == 'NVR_MULTIPLEX') body['nvrChannel'] = _channel.text.trim();
      }
    }
    final res = await context.read<PeopleTrackingProvider>().saveCamera(body, id: widget.camera?.id);
    if (!mounted) return;
    if (res['success'] == true) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _saving = false;
        _error = res['error']?.toString() ?? 'Could not save camera.';
      });
    }
  }

  InputDecoration _dec(String label, {String? hint, Widget? suffix}) => InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
        suffixIcon: suffix,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(AppUi.rMd)),
        contentPadding: const EdgeInsets.symmetric(horizontal: AppUi.md, vertical: AppUi.md),
      );

  String? _required(String? v) => (v == null || v.trim().isEmpty) ? 'Required' : null;

  @override
  Widget build(BuildContext context) {
    final showConnection = !_isEdit || _updateConnection;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        decoration: BoxDecoration(
          color: AppUi.surface(context),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(AppUi.rXl)),
        ),
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.92),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: AppUi.sm),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: AppUi.border(context), borderRadius: BorderRadius.circular(2)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppUi.lg, AppUi.md, AppUi.lg, AppUi.sm),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(AppUi.sm),
                    decoration: BoxDecoration(color: kPtAccentLight, borderRadius: BorderRadius.circular(AppUi.rMd)),
                    child: Icon(_isEdit ? Icons.edit_rounded : Icons.add_a_photo_rounded, color: kPtAccent, size: 20),
                  ),
                  const SizedBox(width: AppUi.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_isEdit ? 'Edit Camera' : 'Connect IP Camera',
                            style: const TextStyle(fontSize: AppUi.tHeading, fontWeight: FontWeight.w800)),
                        Text(
                          _isEdit ? 'Update name, placement or stream connection' : 'Register an RTSP feed for edge AI tracking',
                          style: TextStyle(fontSize: AppUi.tCaption, color: AppUi.textSecondary(context)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: Form(
                key: _formKey,
                child: ListView(
                  shrinkWrap: true,
                  padding: AppUi.sheetPad,
                  children: [
                    AppUi.sectionLabel(context, 'Identity & placement'),
                    TextFormField(controller: _name, decoration: _dec('Camera name', hint: 'e.g. Main Gate Entry'), validator: _required),
                    const SizedBox(height: AppUi.md),
                    TextFormField(controller: _location, decoration: _dec('Location', hint: 'e.g. North Campus - Gate 1'), validator: _required),
                    const SizedBox(height: AppUi.md),
                    DropdownButtonFormField<String>(
                      initialValue: _classification,
                      decoration: _dec('Direction role'),
                      items: _classes.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value))).toList(),
                      onChanged: (v) => setState(() => _classification = v ?? 'ENTRY'),
                    ),
                    const SizedBox(height: AppUi.md),
                    // Facility placement — controls who can see this feed (Level-1/Level-3 scope).
                    DropdownButtonFormField<String>(
                      initialValue: _orgUnitId,
                      isExpanded: true,
                      decoration: _dec(
                        'Facility / org unit',
                        hint: _loadingOrgUnits ? 'Loading facilities…' : 'Unassigned',
                      ),
                      items: [
                        const DropdownMenuItem<String>(value: null, child: Text('Unassigned')),
                        ..._orgUnits.map((u) => DropdownMenuItem<String>(
                              value: u['id'],
                              child: Text(u['name'] ?? u['id']!, overflow: TextOverflow.ellipsis),
                            )),
                      ],
                      onChanged: _loadingOrgUnits ? null : (v) => setState(() => _orgUnitId = v),
                    ),
                    const SizedBox(height: AppUi.lg),
                    AppUi.sectionLabel(context, 'Stream connection'),
                    if (_isEdit)
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        value: _updateConnection,
                        onChanged: (v) => setState(() => _updateConnection = v),
                        title: const Text('Change stream connection', style: TextStyle(fontSize: AppUi.tTitle, fontWeight: FontWeight.w700)),
                        subtitle: Text(
                          'Current: ${widget.camera!.rtspUrl.isEmpty ? 'not set' : widget.camera!.rtspUrl}',
                          style: kPtMono.copyWith(fontSize: 11, color: AppUi.textSecondary(context)),
                        ),
                      ),
                    if (showConnection) ...[
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        value: _useCustomUrl,
                        onChanged: (v) => setState(() => _useCustomUrl = v),
                        title: const Text('Enter full RTSP URL', style: TextStyle(fontSize: AppUi.tTitle, fontWeight: FontWeight.w700)),
                      ),
                      if (_useCustomUrl)
                        TextFormField(
                          controller: _customUrl,
                          keyboardType: TextInputType.url,
                          decoration: _dec('RTSP URL', hint: 'rtsp://user:pass@10.0.0.10:554/...'),
                          validator: (v) {
                            final s = v?.trim() ?? '';
                            if (s.isEmpty) return 'Required';
                            if (!s.toLowerCase().startsWith('rtsp://')) return 'Must start with rtsp://';
                            return null;
                          },
                        )
                      else ...[
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: _manufacturer,
                                decoration: _dec('Brand'),
                                items: _brands.map((b) => DropdownMenuItem(value: b, child: Text(b))).toList(),
                                onChanged: (v) => setState(() => _manufacturer = v ?? 'Hikvision'),
                              ),
                            ),
                            const SizedBox(width: AppUi.md),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: _sourceType,
                                decoration: _dec('Source'),
                                items: const [
                                  DropdownMenuItem(value: 'DIRECT_CAMERA', child: Text('Direct camera')),
                                  DropdownMenuItem(value: 'NVR_MULTIPLEX', child: Text('NVR channel')),
                                ],
                                onChanged: (v) => setState(() => _sourceType = v ?? 'DIRECT_CAMERA'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppUi.md),
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: TextFormField(
                                controller: _ip,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: _dec('IP address', hint: '192.168.1.64'),
                                validator: (v) {
                                  final s = v?.trim() ?? '';
                                  if (s.isEmpty) return 'Required';
                                  final ok = RegExp(r'^(\d{1,3}\.){3}\d{1,3}$').hasMatch(s) &&
                                      s.split('.').every((p) => int.parse(p) <= 255);
                                  return ok ? null : 'Invalid IPv4';
                                },
                              ),
                            ),
                            const SizedBox(width: AppUi.md),
                            Expanded(
                              flex: 2,
                              child: TextFormField(
                                controller: _port,
                                keyboardType: TextInputType.number,
                                decoration: _dec('Port'),
                                validator: (v) {
                                  final n = int.tryParse(v?.trim() ?? '');
                                  return (n == null || n < 1 || n > 65535) ? '1-65535' : null;
                                },
                              ),
                            ),
                          ],
                        ),
                        if (_sourceType == 'NVR_MULTIPLEX') ...[
                          const SizedBox(height: AppUi.md),
                          TextFormField(
                            controller: _channel,
                            keyboardType: TextInputType.number,
                            decoration: _dec('NVR channel', hint: '1'),
                            validator: _required,
                          ),
                        ],
                        const SizedBox(height: AppUi.md),
                        Row(
                          children: [
                            Expanded(child: TextFormField(controller: _user, decoration: _dec('Username'))),
                            const SizedBox(width: AppUi.md),
                            Expanded(
                              child: TextFormField(
                                controller: _pass,
                                obscureText: _obscure,
                                decoration: _dec(
                                  'Password',
                                  suffix: IconButton(
                                    tooltip: _obscure ? 'Show password' : 'Hide password',
                                    icon: Icon(_obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded, size: 18),
                                    onPressed: () => setState(() => _obscure = !_obscure),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppUi.sm),
                        Text(
                          'Credentials are stored on the server and shown masked in the app.',
                          style: TextStyle(fontSize: 10.5, color: AppUi.textMuted(context)),
                        ),
                      ],
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: AppUi.md),
                      Text(_error!, style: const TextStyle(color: AppTheme.error, fontSize: AppUi.tBody, fontWeight: FontWeight.w600)),
                    ],
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            // Footer: Left = Cancel, Right = primary action.
            Padding(
              padding: EdgeInsets.fromLTRB(AppUi.lg, AppUi.md, AppUi.lg, AppUi.md + MediaQuery.of(context).padding.bottom),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving ? null : () => Navigator.pop(context, false),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppUi.rLg)),
                      ),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: AppUi.md),
                  Expanded(
                    flex: 2,
                    child: AppUi.primaryButton(
                      label: _isEdit ? 'Save Changes' : 'Connect Camera',
                      icon: Icons.check_rounded,
                      loading: _saving,
                      color: kPtAccent,
                      onTap: _save,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

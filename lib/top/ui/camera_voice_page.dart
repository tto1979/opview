// the speed camera's words on the device in this phone's voice: which of its voices with Taiwan's accent, to listen to, and sent to the
// device sentence by sentence. The device has them for good then, without the phone

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:opview/services/wake_lock_service.dart' as wake_lock;
import 'package:opview/top/api/camera_voice_status.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/phone_voice.dart';
import 'package:opview/top/ui/pairing.dart';

class CameraVoicePage extends StatefulWidget {
  final DeviceApi api;

  const CameraVoicePage({super.key, required this.api});

  @override
  State<CameraVoicePage> createState() => _CameraVoicePageState();
}

class _CameraVoicePageState extends State<CameraVoicePage> {
  CameraVoiceStatus? _status;
  String? _error;
  List<String>? _voices; // null: not looked for yet
  String? _chosen;
  int? _sent; // of the sentences, while they're sent
  bool _busy = false;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    wake_lock.setKeepScreenOn(true);
    _load();
    _look();
  }

  @override
  void dispose() {
    PhoneVoice.close();
    wake_lock.setKeepScreenOn(false);
    super.dispose();
  }

  bool _unpaired = false; // the code isn't the device's any more

  Widget? get _pairAgain => _unpaired ? FilledButton(onPressed: _pair, child: Text(T.pairAgain)) : null;

  Future<void> _pair() async {
    if (await ensurePaired(context, widget.api, stillWanted: () => mounted) && mounted) await _load();
  }

  String _why(ApiException e) {
    _unpaired = e.unpaired;
    if (e.unpaired) unawaited(PairingStore.clear(widget.api.deviceKey)); // it isn't the device's any more
    return _reason(e);
  }

  String _reason(ApiException e) => e.status == 0 ? T.networkError : (e.unpaired ? T.pairingWrong : (T.cameraVoiceError(e.code) ?? e.message));

  Future<void> _load() async {
    setState(() {
      _error = null;
      _unpaired = false;
    });
    try {
      final status = await widget.api.cameraVoice();
      if (!mounted) return;
      setState(() {
        _status = status;
        _choose();
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = _why(e));
    }
  }

  Future<void> _look() async {
    if (_voices != null) setState(() => _voices = null);
    final voices = await PhoneVoice.voices();
    if (!mounted) return;
    setState(() {
      _voices = voices;
      _choose();
    });
  }

  /// the one the device has, else the first, until another is
  void _choose() {
    final voices = _voices, used = _status?.voice;
    if (voices == null || voices.isEmpty) return;
    if (!voices.contains(_chosen)) _chosen = voices.contains(used) ? used : voices.first;
  }

  Future<void> _getVoices() async {
    if (!await PhoneVoice.getVoices() && mounted) _say(T.phoneVoiceGetHow);
  }

  Future<void> _listen(String voice) async {
    setState(() => _chosen = voice);
    final heard = await PhoneVoice.listen(_status!.sample, voice);
    if (!heard && mounted) _say(T.phoneVoiceFailed);
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 6)));

  /// all of them or none: the device takes them once it has every one
  Future<void> _send(CameraVoiceStatus status, String voice) async {
    setState(() {
      _sent = 0;
      _done = false;
      _error = null;
      _unpaired = false;
    });
    String? error;
    CameraVoiceStatus? now;
    try {
      await widget.api.startCameraVoice();
      for (final (i, sentence) in status.sentences.indexed) {
        // once more: an engine now and then says nothing
        final wav = await PhoneVoice.synthesize(sentence.text, voice) ?? await PhoneVoice.synthesize(sentence.text, voice);
        if (!mounted) return;
        if (wav == null) {
          error = T.phoneVoiceFailed;
          break;
        }
        await widget.api.sendCameraVoiceClip(sentence.name, wav);
        if (!mounted) return;
        setState(() => _sent = i + 1);
      }
      if (error == null) now = await widget.api.saveCameraVoice(voice);
    } on ApiException catch (e) {
      error = _why(e);
    }
    if (!mounted) return;
    setState(() {
      _sent = null;
      _error = error;
      _done = now != null;
      _status = now ?? _status;
    });
  }

  Future<void> _reset() async {
    setState(() {
      _busy = true;
      _done = false;
      _error = null;
      _unpaired = false;
    });
    try {
      final status = await widget.api.resetCameraVoice();
      if (mounted) setState(() => _status = status);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = _why(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: _sent == null, // it would be left halfway
        child: Scaffold(
          appBar: AppBar(title: Text(T.cameraVoice), toolbarHeight: 48),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView(padding: const EdgeInsets.only(bottom: 24), children: _content()),
              ),
            ),
          ),
        ),
      );

  List<Widget> _content() {
    final status = _status, error = _error, sent = _sent;
    final colors = Theme.of(context).colorScheme;
    if (status == null) {
      return [
        if (error == null)
          const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
        else
          _note(Icons.cloud_off, error, color: colors.error, button: _pairAgain ?? OutlinedButton(onPressed: _load, child: Text(T.retry))),
      ];
    }
    final own = status.voice;
    return [
      _title(T.cameraVoiceNow),
      ListTile(
        title: Text(own == null || status.incomplete ? T.cameraVoiceBuiltIn : _nameOf(own)),
        subtitle: status.incomplete
            ? Text(T.cameraVoiceIncomplete)
            : status.missing.isEmpty
                ? null
                : Text(T.cameraVoiceMissing(status.missing)),
        trailing: own == null || sent != null
            ? null
            : OutlinedButton(onPressed: status.offroad && !_busy ? _reset : null, child: Text(T.cameraVoiceReset)),
      ),
      if (_done) _note(Icons.check_circle, T.cameraVoiceDone, color: colors.primary),
      if (error != null) _note(Icons.error_outline, error, color: colors.error, button: _pairAgain),
      if (!status.spoken) _note(Icons.volume_off, T.cameraVoiceOff),
      if (!status.offroad) _note(Icons.directions_car, T.cameraVoiceOnroad),
      _title(T.phoneVoices),
      if (sent != null) _progress(sent, status.sentences.length) else ..._phone(status),
    ];
  }

  String _nameOf(String voice) {
    final voices = _voices ?? const [];
    if (PhoneVoice.isDefault(voice)) return T.phoneVoiceDefault;
    final others = voices.where((v) => !PhoneVoice.isDefault(v)).toList();
    return voices.length > 1 && others.contains(voice) ? T.phoneVoice(others.indexOf(voice) + 1) : T.phoneVoiceOnly;
  }

  List<Widget> _phone(CameraVoiceStatus status) {
    final voices = _voices, chosen = _chosen;
    if (!PhoneVoice.available) return [_note(Icons.info_outline, T.phoneVoiceAndroid)];
    if (voices == null) return [const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))];
    if (voices.isEmpty) {
      return [
        _note(Icons.info_outline, T.phoneVoiceMissing,
            button: Wrap(spacing: 12, children: [
              FilledButton(onPressed: _getVoices, child: Text(T.phoneVoiceGet)),
              OutlinedButton(onPressed: _look, child: Text(T.retry)),
            ])),
      ];
    }
    return [
      for (final voice in voices)
        ListTile(
          leading: Icon(voice == chosen ? Icons.radio_button_checked : Icons.radio_button_unchecked,
              color: voice == chosen ? Theme.of(context).colorScheme.primary : null),
          title: Text(_nameOf(voice)),
          trailing: OutlinedButton.icon(
              onPressed: () => _listen(voice), icon: const Icon(Icons.volume_up, size: 18), label: Text(T.tryIt)),
          onTap: () => setState(() => _chosen = voice),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: FilledButton(
          onPressed: status.offroad && !_busy && chosen != null && status.sentences.isNotEmpty ? () => _send(status, chosen) : null,
          child: Text(T.cameraVoiceUse),
        ),
      ),
      Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 0), child: Text(T.cameraVoiceHint(status.sentences.length))),
    ];
  }

  Widget _progress(int sent, int all) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(T.cameraVoiceSending(sent, all), style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            LinearProgressIndicator(value: all == 0 ? null : sent / all),
            const SizedBox(height: 12),
            Text(T.cameraVoiceStay),
          ],
        ),
      );

  Widget _title(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text(text, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
      );

  Widget _note(IconData icon, String text, {Color? color, Widget? button}) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(leading: Icon(icon, color: color), title: Text(text)),
          if (button != null) Padding(padding: const EdgeInsets.fromLTRB(56, 0, 16, 8), child: button),
        ],
      );
}

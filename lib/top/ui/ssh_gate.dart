// before the terminal and the files: this phone's key allowed on the device, once, by somebody at its screen (the code on both is the same),
// then the connection. Lost, it's made again with a tap

import 'dart:async';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/ssh_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/device_ssh.dart';
import 'package:opview/top/services/phone_files.dart';
import 'package:opview/top/services/phone_key.dart';

const _pollInterval = Duration(seconds: 2);

enum _Step { looking, ask, waiting, connecting, failed, ready }

typedef ConnectSsh = Future<SSHClient> Function(DeviceApi api, PhoneKey key, SshStatus status);

class SshGate extends StatefulWidget {
  final DeviceApi api;

  /// with the connection, on a page of its own: another one each time it's made again
  final Widget Function(BuildContext context, SSHClient client) builder;

  /// the page around it until then
  final Widget Function(Widget body)? frame;

  final ConnectSsh connect;

  const SshGate({super.key, required this.api, required this.builder, this.frame, this.connect = connectSsh});

  @override
  State<SshGate> createState() => _SshGateState();
}

class _SshGateState extends State<SshGate> {
  _Step _step = _Step.looking;
  PhoneKey? _key;
  SSHClient? _client;
  String _error = '';
  Timer? _timer;
  bool _justAllowed = false; // SSH starts only then

  @override
  void initState() {
    super.initState();
    unawaited(_look());
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_client?.close());
    super.dispose();
  }

  void _fail(Object e) {
    if (!mounted) return;
    setState(() {
      _step = _Step.failed;
      _error = e is ApiException ? _explain(e) : sshError(e);
    });
  }

  static String _explain(ApiException e) => switch (e.code) {
        'onroad' => T.sshOnroad,
        'ssh_busy' => T.sshBusy,
        'ssh_wait' => T.sshWait,
        'ssh_off' => T.sshStarting,
        'unpaired' => T.pairingWrong,
        'network' || 'timeout' => T.networkError,
        _ => e.message,
      };

  /// whether the key is allowed already
  Future<void> _look() async {
    setState(() => _step = _Step.looking);
    try {
      final key = _key ??= await PhoneKey.load(widget.api.deviceKey);
      final status = await widget.api.sshStatus(key.publicKey);
      if (mounted) await _have(status);
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _have(SshStatus status) async {
    if (status.allowed) {
      _justAllowed = _step == _Step.waiting;
      return _connect(status);
    }
    if (status.state == SshKeyState.allowed) return _fail(ApiException(409, T.sshOff));
    setState(() => _step = status.state == SshKeyState.waiting ? _Step.waiting : _Step.ask);
    if (_step == _Step.waiting) _pollLater();
  }

  Future<void> _ask() async {
    if (_step != _Step.ask) return;
    setState(() => _step = _Step.looking); // asked once, however often it's tapped
    try {
      final status = await widget.api.requestSsh(_key!.publicKey, await phoneName());
      if (mounted) await _have(status);
    } catch (e) {
      _fail(e);
    }
  }

  void _pollLater() {
    _timer?.cancel();
    _timer = Timer(_pollInterval, () async {
      try {
        final status = await widget.api.sshStatus(_key!.publicKey);
        if (mounted && _step == _Step.waiting) await _have(status);
      } on ApiException catch (e) {
        if (!mounted || _step != _Step.waiting) return;
        if (e.status == 0) {
          _pollLater(); // out of reach for a moment
        } else {
          _fail(e);
        }
      }
    });
  }

  Future<void> _giveUp() async {
    _timer?.cancel();
    setState(() => _step = _Step.ask);
    try {
      await widget.api.forgetSsh(_key!.publicKey); // nobody is asked on the device any more
    } on ApiException {
      // it's over by itself, after a while
    }
  }

  Future<void> _connect(SshStatus status) async {
    setState(() => _step = _Step.connecting);
    for (var tries = _justAllowed ? 8 : 1; mounted; tries--) {
      try {
        final client = await widget.connect(widget.api, _key!, status);
        if (!mounted) {
          unawaited(client.close());
          return;
        }
        setState(() {
          _client = client;
          _step = _Step.ready;
        });
        unawaited(client.done.then((_) => _lost(client), onError: (Object _) => _lost(client)));
        return;
      } catch (e) {
        final starting = e is ApiException && (e.code == 'ssh_off' || e.code == sshNoAnswerCode);
        if (tries <= 1 || !starting) return _fail(e);
        await Future<void>.delayed(_pollInterval);
      }
    }
  }

  void _lost(SSHClient client) {
    if (!mounted || _client != client) return;
    _client = null;
    _fail(SSHStateError('closed'));
  }

  @override
  Widget build(BuildContext context) {
    final client = _client;
    if (_step == _Step.ready && client != null) return widget.builder(context, client);
    final body = Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(mainAxisSize: MainAxisSize.min, spacing: 16, children: _content(Theme.of(context))),
        ),
      ),
    );
    return widget.frame?.call(body) ?? body;
  }

  List<Widget> _content(ThemeData theme) => switch (_step) {
        _Step.looking || _Step.connecting || _Step.ready => [
            const CircularProgressIndicator(),
            Text(_step == _Step.connecting ? T.sshConnecting : T.connecting),
          ],
        _Step.ask => [
            const Icon(Icons.key, size: 40),
            Text(T.sshFirst, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
            Text(T.sshFirstWhat),
            FilledButton(onPressed: _ask, child: Text(T.sshAsk)),
          ],
        _Step.waiting => [
            Text(T.sshAllow, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
            Text(_key!.code, style: theme.textTheme.headlineMedium?.copyWith(letterSpacing: 2), textAlign: TextAlign.center),
            Text(T.sshAllowHow),
            const LinearProgressIndicator(),
            TextButton(onPressed: _giveUp, child: Text(T.cancel)),
          ],
        _Step.failed => [
            Icon(Icons.link_off, size: 40, color: theme.colorScheme.error),
            Text(_error, textAlign: TextAlign.center),
            FilledButton(onPressed: _look, child: Text(T.retry)),
          ],
      };
}

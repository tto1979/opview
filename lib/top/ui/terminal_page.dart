// a terminal on the device (SSH, ssh_gate.dart), with the keys a phone's keyboard doesn't have

import 'dart:async';
import 'dart:convert';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opview/services/wake_lock_service.dart' as wake_lock;
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/theme.dart';
import 'package:opview/top/ui/ssh_gate.dart';
import 'package:xterm/xterm.dart';

class TerminalPage extends StatelessWidget {
  final DeviceApi api;

  const TerminalPage({super.key, required this.api});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('SSH · ${api.host}'), toolbarHeight: 44),
        body: SafeArea(child: SshGate(api: api, builder: (_, client) => TerminalPane(key: ObjectKey(client), client: client))),
      );
}

/// Ctrl with [text], one letter from the keyboard: "c" is the 3rd letter, ^C the character 3
String withCtrl(String text) {
  if (text.length != 1) return text;
  final code = text.toUpperCase().codeUnitAt(0);
  return code >= 0x40 && code < 0x60 ? String.fromCharCode(code & 0x1f) : text;
}

class TerminalPane extends StatefulWidget {
  final SSHClient client;

  const TerminalPane({super.key, required this.client});

  @override
  State<TerminalPane> createState() => _TerminalPaneState();
}

class _TerminalPaneState extends State<TerminalPane> {
  final _terminal = Terminal(maxLines: 5000);
  final _controller = TerminalController();
  final _focus = FocusNode();
  SSHSession? _session;
  bool _ctrl = false; // for the next key

  @override
  void initState() {
    super.initState();
    wake_lock.setKeepScreenOn(this, true);
    _terminal
      ..onOutput = _type
      ..onResize = (width, height, pixelWidth, pixelHeight) => _session?.resizeTerminal(width, height, pixelWidth, pixelHeight);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_start())); // its size is known then
  }

  @override
  void dispose() {
    wake_lock.setKeepScreenOn(this, false);
    _session?.close();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (!mounted) return;
    try {
      final session = await widget.client.shell(pty: SSHPtyConfig(width: _terminal.viewWidth, height: _terminal.viewHeight));
      if (!mounted) {
        session.close();
        return;
      }
      _session = session;
      for (final output in [session.stdout, session.stderr]) {
        output.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true)).listen(_terminal.write, onError: (Object _) {});
      }
      await session.done;
      if (mounted && !widget.client.isClosed) unawaited(widget.client.close()); // "exit": over, as if the connection was lost
    } catch (_) {
      // the connection: SshGate says so
    }
  }

  void _send(String text) {
    if (!widget.client.isClosed) _session?.write(utf8.encode(text));
  }

  void _type(String text) {
    if (_ctrl) {
      text = withCtrl(text);
      setState(() => _ctrl = false);
    }
    _send(text);
  }

  void _press(TerminalKey key) => _terminal.keyInput(key);

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text != null && mounted) _terminal.paste(text);
  }

  Future<void> _copy() async {
    final selection = _controller.selection;
    if (selection == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(T.terminalCopyHow)));
      return;
    }
    await Clipboard.setData(ClipboardData(text: _terminal.buffer.getText(selection)));
    _controller.clearSelection();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(T.copied)));
  }

  @override
  Widget build(BuildContext context) => Column(children: [
        Expanded(
          child: TerminalView(
            _terminal,
            controller: _controller,
            focusNode: _focus,
            autofocus: true,
            deleteDetection: true,
            keyboardType: TextInputType.visiblePassword, // no suggestions: each letter comes as it's typed
            textStyle: const TerminalStyle(fontSize: 12, fontFamily: 'monospace', fontFamilyFallback: [topFont, ...topFontFallback]),
            padding: const EdgeInsets.all(6),
          ),
        ),
        _keys(),
      ]);

  Widget _keys() {
    final colors = Theme.of(context).colorScheme;
    Widget key(Widget child, VoidCallback onTap, {bool lit = false}) => InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minWidth: 44),
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.center,
            color: lit ? colors.primaryContainer : null,
            child: child,
          ),
        );
    Widget icon(IconData icon, TerminalKey k) => key(Icon(icon, size: 18), () => _press(k));
    return Material(
      color: colors.surfaceContainer,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          key(const Text('Esc'), () => _press(TerminalKey.escape)),
          key(const Text('Tab'), () => _press(TerminalKey.tab)),
          key(const Text('Ctrl'), () => setState(() => _ctrl = !_ctrl), lit: _ctrl),
          key(const Text('^C'), () => _send(withCtrl('c'))),
          icon(Icons.keyboard_arrow_up, TerminalKey.arrowUp),
          icon(Icons.keyboard_arrow_down, TerminalKey.arrowDown),
          icon(Icons.keyboard_arrow_left, TerminalKey.arrowLeft),
          icon(Icons.keyboard_arrow_right, TerminalKey.arrowRight),
          for (final sign in ['/', '-', '|', '~']) key(Text(sign), () => _type(sign)),
          key(const Icon(Icons.copy, size: 18), _copy),
          key(const Icon(Icons.paste, size: 18), _paste),
        ]),
      ),
    );
  }
}

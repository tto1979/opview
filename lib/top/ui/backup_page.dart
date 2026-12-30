// the device's settings kept on this phone, and put back (settings_backup.dart): what would change is shown first

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/home_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/downloader.dart';
import 'package:opview/top/services/phone_files.dart';
import 'package:opview/top/services/settings_backup.dart';
import 'package:opview/top/ui/device_state.dart';
import 'package:opview/top/ui/route_page.dart' show downloadsSnackBar;

String _when(DateTime time) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}';
}

/// Download/topview/backup: only backups are there, not the drives' files too
const _folder = 'backup';

class BackupPage extends StatefulWidget {
  final DeviceState state;

  const BackupPage({super.key, required this.state});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  List<SettingsBackup>? _backups;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    unawaited(_show(BackupStore.load()));
  }

  Future<void> _show(Future<List<SettingsBackup>> backups) async {
    final now = await backups;
    if (mounted) setState(() => _backups = now);
  }

  void _say(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// as the device has them now, not as they were when the page before was opened
  Future<void> _backUp() async {
    setState(() => _saving = true);
    final state = widget.state;
    await state.load();
    final sections = state.sections;
    if (state.error == null && sections != null) {
      final info = state.api.info;
      final backup =
          SettingsBackup.of(sections, time: DateTime.now(), device: deviceModel(info?.deviceType ?? ''), version: info?.version ?? '');
      await _show(BackupStore.add(backup));
      _say(T.backupDone(backup.settings.length));
    } else {
      _say(state.error ?? T.networkError);
    }
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _open(SettingsBackup backup, {bool fromFile = false}) => Navigator.push(
      context, MaterialPageRoute<void>(builder: (_) => RestorePage(state: widget.state, backup: backup, fromFile: fromFile)));

  Future<void> _fromFile() async {
    try {
      final picked = await pickFile(saved: 'json', folder: _folder, largest: largestBackup);
      if (picked == null) return;
      final SettingsBackup? backup;
      try {
        backup = SettingsBackup.fromFile(await picked.file.readAsBytes());
      } finally {
        await picked.file.delete();
      }
      if (backup == null) {
        _say(T.backupNotOne);
      } else if (mounted) {
        await _open(backup, fromFile: true);
      }
    } catch (_) {
      _say(T.backupNotRead);
    }
  }

  Future<void> _toFile(SettingsBackup backup) async {
    final when = _when(backup.time).replaceAll(':', '').replaceAll(' ', '_');
    try {
      final saved = await saveFile('topview_settings_$when.json', backup.toFile(), folder: _folder);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(downloadsSnackBar(T.downloaded(saved)));
    } on DownloadException catch (e) {
      _say(e.message);
    }
  }

  Future<void> _delete(SettingsBackup backup) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(T.backupDelete),
        content: Text(_when(backup.time)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(T.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(T.delete)),
        ],
      ),
    );
    if (sure == true) await _show(BackupStore.remove(backup));
  }

  @override
  Widget build(BuildContext context) {
    final backups = _backups;
    return Scaffold(
      appBar: AppBar(title: Text(T.backup), toolbarHeight: 48),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
              Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 12), child: Text(T.backupWhat)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(spacing: 12, runSpacing: 8, children: [
                  FilledButton.icon(
                    onPressed: _saving ? null : _backUp,
                    icon: const Icon(Icons.save_outlined, size: 20),
                    label: Text(T.backupNow),
                  ),
                  if (canPickFiles)
                    OutlinedButton.icon(
                      onPressed: _fromFile,
                      icon: const Icon(Icons.file_open_outlined, size: 20),
                      label: Text(T.backupFromFile),
                    ),
                ]),
              ),
              const SizedBox(height: 12),
              if (backups != null && backups.isEmpty)
                Padding(padding: const EdgeInsets.all(24), child: Text(T.backupNone, textAlign: TextAlign.center)),
              for (final backup in backups ?? const <SettingsBackup>[])
                ListTile(
                  leading: const Icon(Icons.settings_backup_restore),
                  title: Text(_when(backup.time)),
                  subtitle: Text([
                    [backup.device, if (backup.version.isNotEmpty) 'TOP ${backup.version}'].where((s) => s.isNotEmpty).join(' · '),
                    T.backupCount(backup.settings.length),
                  ].where((s) => s.isNotEmpty).join('\n')),
                  onTap: () => _open(backup),
                  trailing: PopupMenuButton<VoidCallback>(
                    onSelected: (action) => action(),
                    itemBuilder: (_) => [
                      PopupMenuItem(value: () => _open(backup), child: Text(T.restore)),
                      if (FileDownloader.available) PopupMenuItem(value: () => _toFile(backup), child: Text(T.backupToFile)),
                      PopupMenuItem(value: () => _delete(backup), child: Text(T.delete)),
                    ],
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// what a backup would change on the device, each to be left out, and how it went
class RestorePage extends StatefulWidget {
  final DeviceState state;
  final SettingsBackup backup;

  /// not one this phone made: anybody's
  final bool fromFile;

  const RestorePage({super.key, required this.state, required this.backup, this.fromFile = false});

  @override
  State<RestorePage> createState() => _RestorePageState();
}

class _RestorePageState extends State<RestorePage> {
  late final _except = {if (widget.fromFile) ...drivingSettings};
  int? _done; // while it's being put back: how many are
  Restored? _result;

  @override
  void initState() {
    super.initState();
    unawaited(widget.state.load()); // compared with how they are, not with how they were when the first page was opened
  }

  /// null with the car off, as the device says now. Else why not
  Future<String?> _notNow() async {
    try {
      return await widget.state.api.isOffroad() ? null : T.notWhileDriving;
    } on ApiException {
      return T.networkError;
    }
  }

  Future<void> _restore() async {
    final state = widget.state;
    setState(() => _done = 0);
    final why = await _notNow();
    if (!mounted) return;
    if (why != null) {
      setState(() => _done = null);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(why)));
      return;
    }
    final result = await restoreSettings(
      widget.backup,
      except: _except,
      now: () => state.sections ?? const <SettingSection>[],
      put: (item, value) async => await _notNow() ?? await state.set(item, value), // the car can be started meanwhile
      progress: (done) {
        if (mounted) setState(() => _done = done);
      },
    );
    await state.refresh(asked: true);
    if (mounted) {
      setState(() {
        _done = null;
        _result = result;
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: _done == null, // halfway it's neither the one nor the other
        child: Scaffold(
          appBar: AppBar(title: Text(T.restore), toolbarHeight: 48),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListenableBuilder(listenable: widget.state, builder: (context, _) => _body(context)),
              ),
            ),
          ),
        ),
      );

  Widget _what(String change, String key) => !drivingSettings.contains(key)
      ? Text(change)
      : Text.rich(TextSpan(text: change, children: [
          TextSpan(text: '\n${T.restoreDriving}', style: TextStyle(color: Theme.of(context).colorScheme.tertiary)),
        ]));

  Widget _body(BuildContext context) {
    final theme = Theme.of(context), result = _result, done = _done;
    if (done != null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(T.restoring(done)),
        ]),
      );
    }
    final changes = result?.left ?? widget.backup.changes(widget.state.sections ?? const []);
    final can = [for (final c in changes) if (c.cannot == null) c];
    final cannot = [for (final c in changes) if (c.cannot != null) c];
    final chosen = can.where((c) => !_except.contains(c.item.key)).length;
    final notShown = result != null ? const <SavedSetting>[] : widget.backup.notShown(widget.state.sections ?? const []);
    void tick(String key, bool? on) => setState(() => on == true ? _except.remove(key) : _except.add(key));
    return Column(children: [
      Expanded(
        child: ListView(padding: const EdgeInsets.only(bottom: 16), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              result != null
                  ? T.restored(result.changed)
                  : changes.isEmpty
                      ? T.restoreNothing
                      : T.restoreWhat(_when(widget.backup.time)),
              style: result != null ? theme.textTheme.titleMedium : null,
            ),
          ),
          if (widget.fromFile && result == null && can.any((c) => drivingSettings.contains(c.item.key)))
            Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 4), child: Text(T.restoreFromFile, style: TextStyle(color: theme.colorScheme.tertiary))),
          for (final c in can)
            CheckboxListTile(
              value: !_except.contains(c.item.key),
              onChanged: (on) => tick(c.item.key, on),
              title: Text(c.item.title),
              subtitle: _what('${c.from}  →  ${c.to}', c.item.key),
            ),
          if (notShown.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(T.restoreNotShown, style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
            ),
            for (final s in notShown)
              CheckboxListTile(
                value: !_except.contains(s.key),
                onChanged: (on) => tick(s.key, on),
                title: Text(s.title),
                subtitle: _what('→  ${s.shown}', s.key),
              ),
          ],
          if (cannot.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(T.restoreCannot, style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
            ),
            for (final c in cannot)
              ListTile(
                title: Text(c.item.title),
                subtitle: Text('${c.from}  →  ${c.to}\n${c.cannot}'),
              ),
          ],
        ]),
      ),
      if (result == null && can.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(onPressed: chosen == 0 ? null : _restore, child: Text(T.restoreCount(chosen))),
          ),
        ),
    ]);
  }
}

// device settings in dashy's format: toggles, choices, numbers, car model; TOP's actions (OSM maps)
// names, descriptions and why something can't be changed now come translated from the device
// at the end topview's own ones (the stop-and-go reminders), and the app's version and the device's, copied with a tap (to
// report a problem)

import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/stop_go.dart';
import 'package:opview/top/services/reminders.dart';
import 'package:opview/top/version.dart';
import 'package:opview/top/ui/freeway_reminders.dart';

class SettingsView extends StatefulWidget {
  final DeviceApi api;
  final VoidCallback onUnpaired;

  /// to the software update's page
  final VoidCallback? onUpdate;

  /// the speed camera's words in this phone's voice, null on a device without it
  final VoidCallback? onCameraVoice;

  const SettingsView({super.key, required this.api, required this.onUnpaired, this.onUpdate, this.onCameraVoice});

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  List<SettingSection>? _sections;
  String? _error;
  final _busy = <String>{};
  final _expanded = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  int _look = 0;

  Future<void> _load() async {
    final look = ++_look; // the newest answer counts: one asked for before a setting was changed can come after it
    try {
      final sections = await widget.api.settings();
      if (!mounted || look != _look) return;
      setState(() {
        _sections = sections;
        _error = null;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.unpaired) {
        widget.onUnpaired();
        return;
      }
      if (look != _look) return;
      setState(() => _error = e.status == 0 ? T.networkError : e.message);
    }
  }

  Future<void> _set(SettingItem item, dynamic value) async {
    setState(() => _busy.add(item.key));
    try {
      await widget.api.setParam(item.key, value);
      await _load(); // other settings can change with this one (e.g. NNFF and lag learning)
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.unpaired) {
        widget.onUnpaired();
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.status == 0 ? T.networkError : e.message)));
    } finally {
      if (mounted) setState(() => _busy.remove(item.key));
    }
  }

  /// how the device's freeway traffic goes: there while it's on, the last of its settings
  static const _freewayStatus = 'FreewayTrafficStatus';
  bool get _freewayOn => _sections?.any((s) => s.items.any((i) => i.key == _freewayStatus)) ?? false;

  @override
  Widget build(BuildContext context) {
    final sections = _sections;
    if (sections == null) {
      if (_error == null) return const Center(child: CircularProgressIndicator());
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(T.loadFailed(_error!)),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () {
                setState(() => _error = null);
                _load();
              },
              child: Text(T.retry),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          for (final section in sections) ...[
            _title(section.title),
            for (final item in section.items) ...[
              _item(item),
              if (item.key == _freewayStatus) const FreewayReminders(),
              if (item.key == 'SpeedCameraVoice' && item.value == true && widget.onCameraVoice != null)
                ListTile(title: Text(T.cameraVoiceChange), trailing: const Icon(Icons.chevron_right), onTap: widget.onCameraVoice),
            ],
          ],
          _title(T.reminders),
          ListenableBuilder(listenable: Reminders.instance, builder: (context, _) => _reminders()),
          _title(T.software),
          if (widget.onUpdate != null)
            ListTile(title: Text(T.update), trailing: const Icon(Icons.chevron_right), onTap: widget.onUpdate),
          ..._versions(),
        ],
      ),
    );
  }

  Widget _title(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text(
          text,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary),
        ),
      );

  /// the ones that need another are there with it on
  Widget _reminders() {
    final settings = Reminders.instance;
    Widget toggle(String title, String hint, bool value, ValueChanged<bool> onChanged) =>
        SwitchListTile(title: Text(title), subtitle: Text(hint), value: value, onChanged: onChanged);
    Widget listen(String title, Reminder reminder) => OutlinedButton.icon(
          onPressed: () => settings.play(reminder),
          icon: const Icon(Icons.volume_up, size: 18),
          label: Text(title),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        toggle(T.remindersShown, T.remindersShownHint, settings.shown, (on) => settings.shown = on),
        if (settings.canSound && settings.shown)
          toggle(T.reminderSound, T.reminderSoundHint, settings.sound, (on) => settings.sound = on),
        if (settings.sounds) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Wrap(spacing: 12, runSpacing: 4, children: [
              listen(T.leadMoved, Reminder.leadMoved),
              listen(T.greenLight, Reminder.greenLight),
            ]),
          ),
        ],
        toggle(T.reminderTimer, T.reminderTimerHint, settings.timer, (on) => settings.timer = on),
        if (settings.sounds || _freewayOn && settings.freewaySounds)
          toggle(T.reminderBackground, T.reminderBackgroundHint, settings.background, (on) => settings.background = on),
        if (settings.backgroundBlocked)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [
              Text(T.reminderBackgroundOff, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              OutlinedButton(onPressed: settings.openNotificationSettings, child: Text(T.notificationSettings)),
            ]),
          ),
      ],
    );
  }

  List<Widget> _versions() {
    final device = widget.api.info?.version ?? ''; // '': not TOP
    final versions = [('topview', appVersion), if (device.isNotEmpty) (T.deviceTop, device)];

    Future<void> copy() async {
      await Clipboard.setData(ClipboardData(text: [for (final (name, version) in versions) '$name: $version'].join('\n')));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(T.versionsCopied)));
    }

    return [
      for (final (name, version) in versions)
        ListTile(title: Text(name), subtitle: Text(version), trailing: const Icon(Icons.copy, size: 20), onTap: copy),
    ];
  }

  Widget _item(SettingItem item) {
    final theme = Theme.of(context);
    final canChange = item.enabled && !_busy.contains(item.key);
    final description = htmlToText(item.description);
    final expanded = _expanded.contains(item.key);

    final subtitle = <Widget>[
      if (item.disabledReason != null)
        Text(item.disabledReason!, style: TextStyle(color: theme.colorScheme.tertiary)),
      if (description.isNotEmpty)
        Text(
          description,
          maxLines: expanded ? null : 2,
          overflow: expanded ? null : TextOverflow.ellipsis,
        ),
    ];

    void toggleDescription() => setState(() {
          if (!_expanded.remove(item.key)) _expanded.add(item.key);
        });

    VoidCallback? onTap = description.isEmpty ? null : toggleDescription;
    Widget? trailing;

    switch (item.type) {
      case 'toggle_item':
        trailing = Switch(value: item.value == true, onChanged: canChange ? (v) => _set(item, v) : null);
      case 'text_spin_button_item':
        final index = item.value is num ? (item.value as num).toInt() : 0;
        trailing = DropdownButton<int>(
          value: index >= 0 && index < item.options.length ? index : null,
          underline: const SizedBox.shrink(),
          items: [
            for (var i = 0; i < item.options.length; i++) DropdownMenuItem(value: i, child: Text(item.options[i])),
          ],
          onChanged: canChange
              ? (v) {
                  if (v != null && v != index) _set(item, v);
                }
              : null,
        );
      case 'spin_button_item':
      case 'double_spin_button_item':
        if (!item.hasRange) {
          trailing = _valueText(item.value);
        } else if (item.slider) {
          subtitle.insert(0, _SettingSlider(item: item, onChanged: canChange ? (v) => _set(item, v) : null));
        } else {
          trailing = _spinner(item, canChange);
        }
      case 'select_item':
        trailing = _valueText(item.value);
        if (canChange) {
          onTap = () async {
            final picked = await showSearchPicker(context, item.title, item.options, '${item.value}');
            if (picked != null && picked != '${item.value}') _set(item, picked);
          };
        }
      case 'button_item':
        trailing = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: _valueWidth(150)),
              child: Text(item.value == null ? '' : '${item.value}', overflow: TextOverflow.ellipsis, textAlign: TextAlign.end),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: canChange
                  ? () async {
                      if (await _confirm(item) && mounted) _set(item, true);
                    }
                  : null,
              child: Text(item.button.isEmpty ? T.ok : item.button),
            ),
          ],
        );
      case 'text_input_item':
        trailing = _valueText(item.value);
        if (canChange) {
          onTap = () async {
            final text = await _askText(item);
            if (text != null && text != '${item.value ?? ''}') _set(item, text);
          };
        }
      default:
        trailing = _valueText(item.value);
    }

    return ListTile(
      title: Text(item.title, style: canChange ? null : TextStyle(color: theme.disabledColor)),
      subtitle: subtitle.isEmpty
          ? null
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: subtitle),
      trailing: _busy.contains(item.key)
          ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
          : trailing,
      onTap: onTap,
    );
  }

  /// a value's room beside the title: up to [max], and at most a third of the width (upright: a phone's narrow
  /// screen, orientation.dart), so the title keeps most of the row
  double _valueWidth(double max) => min(max, MediaQuery.sizeOf(context).width / 3);

  Widget _valueText(dynamic value) => ConstrainedBox(
        constraints: BoxConstraints(maxWidth: _valueWidth(220)),
        child: Text(
          value == null ? '' : '$value'.replaceAll('_', ' '),
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.end,
        ),
      );

  Widget _spinner(SettingItem item, bool canChange) {
    final isDouble = item.type == 'double_spin_button_item';
    final value = item.value is num ? item.value as num : item.minVal;
    final decimals = isDouble ? _decimals(item.step) : 0;

    void change(int direction) {
      var next = value + direction * item.step;
      if (next < item.minVal) next = item.minVal;
      if (next > item.maxVal) next = item.maxVal;
      if (next == value) return;
      _set(item, isDouble ? double.parse(next.toStringAsFixed(decimals)) : next.round());
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: const Icon(Icons.remove),
          onPressed: canChange && value > item.minVal ? () => change(-1) : null,
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 64),
          child: Text('${value.toStringAsFixed(decimals)}${item.suffix}', textAlign: TextAlign.center),
        ),
        IconButton(
          icon: const Icon(Icons.add),
          onPressed: canChange && value < item.maxVal ? () => change(1) : null,
        ),
      ],
    );
  }

  static int _decimals(num step) {
    final text = step.toString();
    final dot = text.indexOf('.');
    return dot < 0 ? 0 : min(text.length - dot - 1, 4);
  }

  Future<bool> _confirm(SettingItem item) async {
    if (item.confirm.isEmpty) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(item.title),
        content: Text(item.confirm),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(T.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(item.confirmButton.isEmpty ? T.ok : item.confirmButton),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<String?> _askText(SettingItem item) {
    final controller = TextEditingController(text: '${item.value ?? ''}');
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(item.title),
        content: TextField(controller: controller, autofocus: true, onSubmitted: (v) => Navigator.pop(context, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(T.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text), child: Text(T.ok)),
        ],
      ),
    );
  }
}

/// long option lists (the car model): a dialog with a search box
Future<String?> showSearchPicker(BuildContext context, String title, List<String> options, String current) {
  return showDialog<String>(
    context: context,
    builder: (context) => _SearchPicker(title: title, options: options, current: current),
  );
}

class _SearchPicker extends StatefulWidget {
  final String title;
  final List<String> options;
  final String current;

  const _SearchPicker({required this.title, required this.options, required this.current});

  @override
  State<_SearchPicker> createState() => _SearchPickerState();
}

class _SearchPickerState extends State<_SearchPicker> {
  String _query = '';

  static String _label(String option) => option.replaceAll('_', ' ');

  @override
  Widget build(BuildContext context) {
    final query = _query.toLowerCase().replaceAll('_', ' ');
    final filtered = widget.options.where((o) => _label(o).toLowerCase().contains(query)).toList();
    final size = MediaQuery.of(context).size;
    return Dialog(
      child: SizedBox(
        width: 560,
        height: size.height * 0.9,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      autofocus: true,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: '${T.search} ${widget.title}',
                        isDense: true,
                      ),
                      onChanged: (v) => setState(() => _query = v.trim()),
                    ),
                  ),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: filtered.length,
                itemBuilder: (context, i) => ListTile(
                  dense: true,
                  title: Text(_label(filtered[i])),
                  selected: filtered[i] == widget.current,
                  onTap: () => Navigator.pop(context, filtered[i]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// a value on a slider, sent when it's let go
class _SettingSlider extends StatefulWidget {
  final SettingItem item;
  final ValueChanged<int>? onChanged; // null: read only right now

  const _SettingSlider({required this.item, this.onChanged});

  @override
  State<_SettingSlider> createState() => _SettingSliderState();
}

class _SettingSliderState extends State<_SettingSlider> {
  double? _moved; // from where it's moved until the device has it

  @override
  void didUpdateWidget(_SettingSlider old) {
    super.didUpdateWidget(old);
    // the device answered (or refused it): its own value again
    if (old.onChanged == null && widget.onChanged != null) _moved = null;
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item, onChanged = widget.onChanged;
    final value = _moved ?? (item.value is num ? (item.value as num).toDouble() : item.minVal.toDouble());
    final shown = value.clamp(item.minVal.toDouble(), item.maxVal.toDouble());
    final text = '${shown.round()}${item.suffix}';
    return Row(
      children: [
        Expanded(
          child: Slider(
            value: shown,
            min: item.minVal.toDouble(),
            max: item.maxVal.toDouble(),
            divisions: max(1, (item.maxVal - item.minVal).round()),
            label: text,
            onChanged: onChanged == null ? null : (v) => setState(() => _moved = v),
            onChangeEnd: onChanged == null ? null : (v) => onChanged(v.round()),
          ),
        ),
        SizedBox(width: 52, child: Text(text, textAlign: TextAlign.end)),
      ],
    );
  }
}

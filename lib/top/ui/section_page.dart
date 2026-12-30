// one of the settings' sections, in dashy's format: toggles, choices, numbers, car model; TOP's actions (OSM maps)
// names, descriptions and why something can't be changed now come translated from the device

import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/home_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/ui/device_state.dart';
import 'package:opview/top/ui/freeway_reminders.dart';

/// how often the device is asked how it goes, while something is under way. Else only every fifth time: it can start one by itself
const _followInterval = Duration(seconds: 2);
const _followIdle = 5;

class SectionPage extends StatefulWidget {
  final DeviceState state;

  /// the section's, and which one of those with that title: by them it's found again when the settings are loaded anew
  final String title;
  final int nth;

  /// the speed camera's words in this phone's voice, null on a device without it
  final VoidCallback? onCameraVoice;

  const SectionPage({super.key, required this.state, required this.title, this.nth = 0, this.onCameraVoice});

  @override
  State<SectionPage> createState() => _SectionPageState();
}

class _SectionPageState extends State<SectionPage> {
  final _expanded = <String>{};

  DeviceState get _state => widget.state;

  List<SettingItem> get _items => _state.section(widget.title, widget.nth)?.items ?? const <SettingItem>[];

  late final Timer _timer;
  int _ticks = -1; // the first one asks: the settings can be from a while ago

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(_followInterval, (_) => _follow());
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  void _follow() {
    final items = _items;
    if (!items.any((item) => item.changesByItself)) return;
    _ticks++;
    if (_ticks % _followIdle == 0 || items.any((item) => item.underWay)) unawaited(_state.follow());
  }

  Future<void> _set(SettingItem item, dynamic value) async {
    final why = await _state.set(item, value);
    if (why != null && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(why)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.title), toolbarHeight: 48),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListenableBuilder(
                listenable: _state,
                builder: (context, _) {
                  final items = _items;
                  return RefreshIndicator(
                    onRefresh: _state.load,
                    child: ListView(
                      padding: const EdgeInsets.only(bottom: 24),
                      children: [
                        if (items.isEmpty) Padding(padding: const EdgeInsets.all(48), child: Text(T.sectionGone, textAlign: TextAlign.center)),
                        for (final item in items) ...[
                          _item(item),
                          if (item.key == freewayStatus) const FreewayReminders(),
                          if (item.key == 'SpeedCameraVoice' && item.value == true && widget.onCameraVoice != null)
                            ListTile(title: Text(T.cameraVoiceChange), trailing: const Icon(Icons.chevron_right), onTap: widget.onCameraVoice),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );

  Widget _item(SettingItem item) {
    final theme = Theme.of(context);
    final canChange = item.enabled && !_state.busy.contains(item.key);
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
        final label = item.key == 'CarModel' ? carLabel : null;
        trailing = _valueText(label == null ? item.value : label('${item.value}'));
        if (canChange) {
          onTap = () async {
            final picked = await showSearchPicker(context, item.title, item.options, '${item.value}', label: label);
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
      trailing: _state.busy.contains(item.key)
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

/// an option of CarModel as it's shown
String carLabel(String option) => option == carNotPicked ? T.carAuto : carTitle(option);

/// long option lists (the car model): a dialog with a search box. [label]: an option as it's shown
Future<String?> showSearchPicker(BuildContext context, String title, List<String> options, String current, {String Function(String option)? label}) {
  return showDialog<String>(
    context: context,
    builder: (context) => _SearchPicker(title: title, options: options, current: current, label: label ?? (option) => option.replaceAll('_', ' ')),
  );
}

class _SearchPicker extends StatefulWidget {
  final String title;
  final List<String> options;
  final String current;
  final String Function(String option) label;

  const _SearchPicker({required this.title, required this.options, required this.current, required this.label});

  @override
  State<_SearchPicker> createState() => _SearchPickerState();
}

class _SearchPickerState extends State<_SearchPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final query = _query.toLowerCase().replaceAll('_', ' ');
    final filtered = widget.options.where((o) => widget.label(o).toLowerCase().contains(query) || o.toLowerCase().replaceAll('_', ' ').contains(query)).toList();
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
                  title: Text(widget.label(filtered[i])),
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

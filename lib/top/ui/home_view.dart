// the device's first page: which car it's in and what it's doing, a picture of the car, the shortcuts (openpilot kept off, SSH, the files,
// a backup of the settings), then the settings by category, each on a page of its own (section_page.dart), and topview's own ones

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/home_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/phone_files.dart';
import 'package:opview/top/ui/backup_page.dart';
import 'package:opview/top/ui/car_picture.dart';
import 'package:opview/top/ui/device_state.dart';
import 'package:opview/top/ui/files_page.dart';
import 'package:opview/top/ui/reminder_settings.dart';
import 'package:opview/top/ui/section_page.dart';
import 'package:opview/top/ui/terminal_page.dart';
import 'package:opview/top/version.dart';

/// the car, to be tapped for another one, and under it whether the device answers and what the car is doing
class HomeHeader extends StatelessWidget {
  final DeviceState state;

  const HomeHeader({super.key, required this.state});

  Future<void> _pickCar(BuildContext context) async {
    final item = state.item('CarModel');
    if (item == null) return;
    if (!item.enabled) {
      _say(context, item.disabledReason ?? T.backupLocked);
      return;
    }
    final picked = await showSearchPicker(context, item.title, item.options, '${item.value}', label: carLabel);
    if (picked == null || picked == '${item.value}') return;
    final why = await state.set(item, picked);
    unawaited(state.refresh(asked: true));
    if (why != null && context.mounted) _say(context, why);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: state,
        builder: (context, _) {
          final theme = Theme.of(context);
          final item = state.item('CarModel');
          final (kind, text) = state.status;
          final color = switch (kind) { DeviceDoes.away => Colors.grey, DeviceDoes.keptOff => Colors.amber, DeviceDoes.on => Colors.green };
          final car = state.car;
          return InkWell(
            onTap: item == null || state.busy.contains(item.key) ? null : () => _pickCar(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(children: [
                    Flexible(
                      child: Text(car == null ? '' : (car.isEmpty ? T.carUnknown : carTitle(car)), style: theme.textTheme.titleLarge, overflow: TextOverflow.ellipsis),
                    ),
                    if (item != null) const Icon(Icons.expand_more, size: 22),
                  ]),
                  Row(children: [
                    Container(width: 9, height: 9, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(text, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant), overflow: TextOverflow.ellipsis),
                    ),
                  ]),
                ],
              ),
            ),
          );
        },
      );
}

void _say(BuildContext context, String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

class HomeView extends StatelessWidget {
  final DeviceState state;
  final VoidCallback? onCameraVoice;

  const HomeView({super.key, required this.state, this.onCameraVoice});

  void _open(BuildContext context, Widget page) => unawaited(Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page)));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: state,
        builder: (context, _) => LayoutBuilder(builder: (context, box) {
          final car = Column(mainAxisSize: MainAxisSize.min, children: [
            CarPicture(device: state.api.deviceKey, car: state.car),
            _shortcuts(context),
          ]);
          final settings = _settings(context);
          if (box.maxWidth < 640) {
            return RefreshIndicator(
              onRefresh: _again,
              child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [car, const Divider(height: 24), ...settings]),
            );
          }
          // wide (a phone on its side, a tablet): the car on the left, the settings on the right
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: (box.maxWidth * 0.42).clamp(280.0, 460.0), child: SingleChildScrollView(child: car)),
            const VerticalDivider(width: 1),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _again,
                child: ListView(padding: const EdgeInsets.only(top: 4, bottom: 24), children: settings),
              ),
            ),
          ]);
        }),
      );

  Future<void> _again() async {
    await state.refresh(asked: true);
    await state.load();
  }

  // -- shortcuts --

  Widget _shortcuts(BuildContext context) {
    final api = state.api, offroadMode = state.home.offroadMode;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (api.flavor == ApiFlavor.top) ...[
          _Shortcut(
            icon: offroadMode ? Icons.play_arrow : Icons.power_settings_new,
            text: offroadMode ? T.goOnline : T.goOffline,
            lit: offroadMode,
            faded: !api.hasHomeApi,
            onTap: () => _needsTop(context, () => _toggleOffroadMode(context)),
          ),
          _Shortcut(
              icon: Icons.terminal,
              text: 'SSH',
              faded: !api.hasHomeApi,
              onTap: () => _needsTop(context, () => _open(context, TerminalPage(api: api)))),
          _Shortcut(
              icon: Icons.folder_outlined,
              text: T.files,
              faded: !api.hasHomeApi,
              onTap: () => _needsTop(context, () => _open(context, FilesPage(api: api)))),
        ],
        _Shortcut(
            icon: Icons.settings_backup_restore,
            text: T.backup,
            faded: state.sections == null,
            onTap: () {
              if (state.sections != null) _open(context, BackupPage(state: state));
            }),
      ]),
    );
  }

  /// the first three are of a TOP that has them
  void _needsTop(BuildContext context, VoidCallback go) => state.api.hasHomeApi ? go() : _say(context, T.homeNeedsTop);

  Future<void> _toggleOffroadMode(BuildContext context) async {
    final off = !state.home.offroadMode;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(off ? T.goOffline : T.goOnline),
        content: Text(off ? T.goOfflineWhat : T.goOnlineWhat),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(T.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(T.ok)),
        ],
      ),
    );
    if (sure != true) return;
    final why = await state.setOffroadMode(off);
    if (why != null && context.mounted) _say(context, why);
  }

  // -- settings --

  List<Widget> _settings(BuildContext context) {
    final sections = state.sections;
    return [
      if (sections == null && state.error == null)
        const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
      else if (sections == null)
        Padding(
          padding: const EdgeInsets.all(24),
          child: Column(children: [
            Text(T.loadFailed(state.error!), textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(onPressed: state.retry, child: Text(T.retry)),
          ]),
        )
      else
        for (final (i, section) in sections.indexed)
          if (section.items.isNotEmpty)
            _row(_iconOf(section), section.title, section.items.map((i) => i.title).join(T.comma), () {
              final nth = sections.take(i).where((s) => s.title == section.title).length;
              _open(context, SectionPage(state: state, title: section.title, nth: nth, onCameraVoice: onCameraVoice));
            }),
      const Divider(height: 24),
      _row(Icons.notifications_none, T.reminders, T.remindersWhat, () => _open(context, ReminderPage(state: state))),
      ..._versions(context),
    ];
  }

  Widget _row(IconData icon, String title, String what, VoidCallback onTap) => ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(what, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      );

  /// the app's version and the device's, copied with a tap (to report a problem)
  List<Widget> _versions(BuildContext context) {
    final device = state.api.info?.version ?? ''; // '': not TOP
    final versions = [('topview', appVersion), if (device.isNotEmpty) (T.deviceTop, device)];

    Future<void> copy() async {
      await Clipboard.setData(ClipboardData(text: [for (final (name, version) in versions) '$name: $version'].join('\n')));
      if (context.mounted) _say(context, T.versionsCopied);
    }

    return [
      for (final (name, version) in versions)
        ListTile(
          leading: Icon(name == 'topview' ? Icons.phone_android : Icons.memory),
          title: Text(name),
          subtitle: Text(version),
          trailing: const Icon(Icons.copy, size: 20),
          onTap: copy,
        ),
    ];
  }

  // a section's title comes translated: known by a setting that's in it
  static const _icons = {
    'OpenpilotEnabledToggle': Icons.developer_board,
    'LanguageSetting': Icons.developer_board,
    'LongitudinalPersonality': Icons.speed,
    'CarModel': Icons.directions_car_outlined,
    'dp_atl': Icons.swap_horiz,
    'LaneCentering': Icons.swap_horiz,
    'NudgelessLaneChange': Icons.swap_horiz,
    'SmartCruiseControlVision': Icons.turn_right,
    'SpeedLimitMode': Icons.do_not_disturb_on_outlined,
    'SpeedCameraVoice': Icons.photo_camera_outlined,
    'NavigationEnabled': Icons.navigation_outlined,
    'MapdVersion': Icons.map_outlined,
    'QuietDrive': Icons.volume_up_outlined,
    'dp_dev_opview': Icons.phonelink_ring,
  };

  static IconData _iconOf(SettingSection section) =>
      section.items.map((i) => _icons[i.key]).whereType<IconData>().firstOrNull ?? Icons.tune;
}

class _Shortcut extends StatelessWidget {
  final IconData icon;
  final String text;
  final bool lit;
  final bool faded; // it says why it can't when it's tapped
  final VoidCallback onTap;

  const _Shortcut({required this.icon, required this.text, this.lit = false, this.faded = false, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    return Expanded(
      child: Opacity(
        opacity: faded ? 0.45 : 1,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: lit ? Colors.amber : colors.surfaceContainerHighest,
                foregroundColor: lit ? Colors.black : colors.onSurface,
                child: Icon(icon, size: 26),
              ),
              const SizedBox(height: 8),
              Text(text, style: theme.textTheme.labelMedium, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis),
            ]),
          ),
        ),
      ),
    );
  }
}

/// the driver's own photo, or the illustration. The button on it changes it
class CarPicture extends StatefulWidget {
  final String device;
  final String? car; // null: not known yet

  const CarPicture({super.key, required this.device, required this.car});

  @override
  State<CarPicture> createState() => _CarPictureState();
}

class _CarPictureState extends State<CarPicture> {
  Uint8List? _photo;
  bool _looked = false; // whether there's a photo

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(CarPicture old) {
    super.didUpdateWidget(old);
    if (old.device == widget.device) return;
    _photo = null;
    _looked = false;
    unawaited(_load());
  }

  Future<void> _load() async {
    final device = widget.device;
    Uint8List? photo;
    try {
      photo = await CarPhoto.load(device);
    } on PlatformException {
      // the illustration then
    }
    if (!mounted || device != widget.device) return;
    setState(() {
      _photo = photo;
      _looked = true;
    });
  }

  Future<void> _change() async {
    if (_photo != null) {
      final own = await showModalBottomSheet<bool>(
        context: context,
        builder: (context) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(leading: const Icon(Icons.photo_library_outlined), title: Text(T.carPhotoOther), onTap: () => Navigator.pop(context, true)),
            ListTile(leading: const Icon(Icons.undo), title: Text(T.carPhotoNone), onTap: () => Navigator.pop(context, false)),
          ]),
        ),
      );
      if (own == null || !mounted) return;
      if (!own) {
        await _keep(null);
        return;
      }
    }
    try {
      final picked = await pickFile(photo: true, largest: largestPhoto);
      if (picked == null) return;
      final Uint8List? photo;
      try {
        photo = await smallPhoto(await picked.file.readAsBytes());
      } finally {
        await picked.file.delete();
      }
      if (photo == null) throw PlatformException(code: 'read');
      await _keep(photo);
    } catch (_) {
      if (mounted) _say(context, T.carPhotoFailed);
    }
  }

  Future<void> _keep(Uint8List? photo) async {
    await CarPhoto.save(widget.device, photo);
    if (mounted) setState(() => _photo = photo);
  }

  @override
  Widget build(BuildContext context) {
    final photo = _photo, illustration = CarIllustration(model: _looked ? widget.car : null);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Stack(children: [
        if (photo != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: Image.memory(photo, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => illustration), // damaged
            ),
          )
        else
          illustration,
        if (canPickFiles)
          Positioned(
            right: 4,
            bottom: 4,
            child: IconButton(
              icon: const Icon(Icons.add_a_photo_outlined, size: 20),
              tooltip: T.carPhoto,
              style: IconButton.styleFrom(backgroundColor: Colors.black45),
              onPressed: _change,
            ),
          ),
      ]),
    );
  }
}

// topview's own settings, on this phone: the stop-and-go reminders (stop_go.dart), and staying connected behind another app

import 'package:flutter/material.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/stop_go.dart';
import 'package:opview/top/services/reminders.dart';
import 'package:opview/top/ui/device_state.dart';

class ReminderPage extends StatelessWidget {
  final DeviceState state;

  const ReminderPage({super.key, required this.state});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(T.reminders), toolbarHeight: 48),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
                ListenableBuilder(
                  listenable: Listenable.merge([Reminders.instance, state]),
                  builder: (context, _) => _reminders(context),
                ),
              ]),
            ),
          ),
        ),
      );

  /// the ones that need another are there with it on
  Widget _reminders(BuildContext context) {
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
        if (settings.sounds || state.freewayOn && settings.freewaySounds)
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
}

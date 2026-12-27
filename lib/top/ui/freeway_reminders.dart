// what this phone tells of the traffic ahead on the freeway (freeway_notices.dart): under the device's own switch for it, while
// that's on, in the settings and on the navigation page

import 'package:flutter/material.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/freeway.dart';
import 'package:opview/top/onroad/freeway_notices.dart';
import 'package:opview/top/services/reminders.dart';

class FreewayReminders extends StatelessWidget {
  const FreewayReminders({super.key});

  /// as it will be: a drop in speed, spoken or its sound
  static const _sample = FreewayNotice(FreewayNoticeKind.drop, FreewayItem('jam', distance: 1200, length: 6000, speed: 25));

  Future<void> _listen(BuildContext context) async {
    if (await Reminders.instance.tell(_sample) || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(Reminders.instance.onlyOnline ? T.voiceOnlyOnline : T.voiceMissing), duration: const Duration(seconds: 8)));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Reminders.instance,
        builder: (context, _) {
          final settings = Reminders.instance;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                title: Text(T.dropReminder),
                subtitle: Text(settings.canSound ? T.dropReminderHint : T.dropReminderHintSilent),
                value: settings.drops,
                onChanged: (on) => settings.drops = on,
              ),
              if (settings.canSound)
                SwitchListTile(
                  title: Text(T.freewayVoice),
                  subtitle: Text(T.freewayVoiceHint),
                  value: settings.voice,
                  onChanged: (on) => settings.voice = on,
                ),
              if (settings.speaks)
                SwitchListTile(
                  title: Text(T.freewayVoiceOnline),
                  subtitle: Text(T.freewayVoiceOnlineHint),
                  value: settings.online,
                  onChanged: (on) => settings.online = on,
                ),
              if (settings.freewaySounds)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: OutlinedButton.icon(
                    onPressed: () => _listen(context),
                    icon: const Icon(Icons.volume_up, size: 18),
                    label: Text(T.tryIt),
                  ),
                ),
            ],
          );
        },
      );
}

// the pages of a device's settings, all of them on one screen: each section's, then the reminders'

import 'package:flutter/material.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/ui/device_state.dart';
import 'package:opview/top/ui/reminder_settings.dart';
import 'package:opview/top/ui/section_page.dart';

class AllSettings extends StatefulWidget {
  final DeviceApi api;

  const AllSettings({super.key, required this.api});

  @override
  State<AllSettings> createState() => _AllSettingsState();
}

class _AllSettingsState extends State<AllSettings> {
  late final state = DeviceState(widget.api, onUnpaired: () {});

  @override
  void dispose() {
    state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: ListenableBuilder(
          listenable: state,
          builder: (context, _) => Column(children: [
            for (final section in state.sections ?? const <SettingSection>[]) Expanded(child: SectionPage(state: state, title: section.title)),
            Expanded(child: ReminderPage(state: state)),
          ]),
        ),
      );
}

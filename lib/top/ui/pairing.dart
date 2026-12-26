// pairing with the device: its code asked for until it works, with which device asks for it, and what it means when it isn't
// the one this phone was paired with. And a device without pairing at all (dashy): asked about once

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opview/top/api/answers.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// the device's pairing code: the one kept for it, else asked until it works; false when the user gives up, or it isn't
/// [stillWanted] by the time it would be asked for
Future<bool> ensurePaired(BuildContext context, DeviceApi api, {bool Function()? stillWanted}) async {
  await api.loadPairing();
  if (api.token != null) {
    if (await api.pairingWorks()) {
      await api.keepPairing();
      return true;
    }
    await PairingStore.clear(api.deviceKey); // it isn't the device's any more
  }
  String? error;
  while (true) {
    if (!context.mounted || stillWanted?.call() == false) return false;
    final code = await showPairingDialog(context, api, error: error);
    if (code == null || code.isEmpty) return false;
    api.token = code;
    if (await api.pairingWorks()) {
      await api.keepPairing(anew: true);
      return true;
    }
    api.token = null;
    error = T.pairingWrong;
  }
}

/// "C3X · 192.168.43.1", and its dongle id: as the device says it, which any other could too
String _who(DeviceApi api) {
  final info = api.info;
  final kind = switch (info?.deviceType) { 'tici' => 'C3', 'tizi' => 'C3X', 'mici' => 'C4', _ => '' };
  final dongle = plainLine(info?.dongleId ?? '');
  return ['${kind.isEmpty ? '' : '$kind · '}${api.host}', if (dongle.isNotEmpty) 'Dongle ID: $dongle'].join('\n');
}

Future<String?> showPairingDialog(BuildContext context, DeviceApi api, {String? error}) {
  final controller = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      return AlertDialog(
        scrollable: true,
        title: Text(api.unproven ? T.unprovenDevice : T.pairingTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (api.unproven) ...[
              Text(T.unprovenWhy, style: TextStyle(color: theme.colorScheme.error)),
              const SizedBox(height: 12),
            ],
            Text(_who(api), style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(T.pairingWho, style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            Text(T.pairingHint),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: !api.unproven, // read first
              keyboardType: TextInputType.number,
              maxLength: 6,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: const TextStyle(fontSize: 28, letterSpacing: 8),
              decoration: InputDecoration(errorText: error, border: const OutlineInputBorder(), counterText: ''),
              onSubmitted: (v) => Navigator.pop(context, v.trim()),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(T.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: Text(T.ok)),
        ],
      );
    },
  );
}

/// dashy (dragonpilot) has no pairing: anyone on the network can see the drives and change the settings. Said once for each device, since
/// it's also what's left of a TOP device whose own port doesn't answer, or of another one in its place
Future<bool> acceptDashy(BuildContext context, DeviceApi api) async {
  if (api.flavor != ApiFlavor.dashy) return true;
  final key = 'opview_dashy_${api.host}';
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool(key) ?? false) return true;
  if (!context.mounted) return false;
  final go = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(T.dashyTitle),
      content: Text(T.dashyWhy(api.host)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(T.cancel)),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(T.dashyGo)),
      ],
    ),
  );
  if (go != true) return false;
  await prefs.setBool(key, true);
  return true;
}

// TOP: a place shared from Google Maps (or any text with a Google / Apple Maps link or coordinates) as the
// navigation destination: the device reads it (/api/nav/search: the link found in the text, short links followed),
// the user confirms (or picks one of several), then /api/nav/destination

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/ui/device_page.dart' show showPairingDialog;
import 'package:opview/top/ui/nav_view.dart' show navErrorText;

/// the device's pairing code: the one kept for it, else asked until it works; false when the user gives up, or it isn't
/// [stillWanted] by the time it would be asked for
Future<bool> ensurePaired(BuildContext context, DeviceApi api, {bool Function()? stillWanted}) async {
  Future<bool> works() async {
    try {
      await api.checkPairing();
      return true;
    } on ApiException catch (e) {
      if (e.unpaired) return false;
      rethrow;
    }
  }

  api.token = await PairingStore.load(api.deviceKey);
  if (api.token != null && await works()) return true;
  String? error;
  while (true) {
    if (!context.mounted || stillWanted?.call() == false) return false;
    final code = await showPairingDialog(context, error: error);
    if (code == null || code.isEmpty) return false;
    api.token = code;
    if (await works()) {
      await PairingStore.save(api.deviceKey, code);
      return true;
    }
    error = T.pairingWrong;
  }
}

/// the shared text to the destination; host: the device the app last reached (null: none yet)
Future<void> shareDestination(BuildContext context,
    {required String? host, required String language, required String text, http.Client? client}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  // the newest only: one queued behind another waited out that one's 4 s ("reading the place…" before the result)
  void say(String message) {
    messenger?.clearSnackBars();
    messenger?.showSnackBar(SnackBar(content: Text(message)));
  }

  if (host == null || host.isEmpty) {
    say(T.navShareNoDevice);
    return;
  }
  final api = DeviceApi(host, language: language, client: client);
  try {
    say(T.navShareLooking);
    await api.connect();
    if (!api.hasNavApi) {
      say(T.navNeedsUpdate);
      return;
    }
    if (!context.mounted) return;
    if (!await ensurePaired(context, api)) return;
    final results = await api.navSearch(text);
    if (results.isEmpty) {
      say(T.navNoResults);
      return;
    }
    messenger?.clearSnackBars();
    if (!context.mounted) return;
    final place = results.length == 1 ? await _confirm(context, results.first) : await _choose(context, results);
    if (place == null) return;
    final saved = await api.setNavDestination(place);
    say(T.navDestinationSet(saved.title));
  } on ApiException catch (e) {
    if (e.unpaired) await PairingStore.clear(api.deviceKey); // the device's code changed: asked again next time
    say(e.noApi ? T.navShareNoDevice : navErrorText(e));
  } finally {
    api.close();
  }
}

String _detail(NavPlace place) =>
    place.address.isNotEmpty && place.address != place.name ? place.address : place.coordinates;

Future<NavPlace?> _confirm(BuildContext context, NavPlace place) => showDialog<NavPlace>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(T.navShareTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(place.title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(_detail(place), style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(T.cancel)),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, place),
            icon: const Icon(Icons.navigation),
            label: Text(T.navShareGo),
          ),
        ],
      ),
    );

Future<NavPlace?> _choose(BuildContext context, List<NavPlace> places) => showDialog<NavPlace>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(T.navShareChoose),
        children: [
          for (final place in places)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, place),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.place_outlined),
                title: Text(place.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(_detail(place), maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
        ],
      ),
    );

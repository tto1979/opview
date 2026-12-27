// TOP: a place shared from Google Maps (or any text with a Google / Apple Maps link or coordinates) as the
// navigation destination: asked first, since any app can share something, then the device reads it (/api/nav/search: the
// link found in the text, short links followed). The very place of the link goes to /api/nav/destination, any other one is
// shown before that (or one of several picked)

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/ui/nav_view.dart' show navErrorText;
import 'package:opview/top/ui/pairing.dart';

const _longest = 4096; // characters: a Google Maps link with its encoded name runs past 400

final _link = RegExp(r"""https?://[^\s<>"']+"""); // the device goes by the first one (nav.py's LINK_RE)

/// without what can't be seen, and empty lines that would push the rest out of sight: this is what's shown, and what the device gets
String _readable(String text) => text
    .replaceAll(RegExp(r'[^\S\n\r\u2028\u2029]+'), ' ')
    .replaceAll(RegExp(r'[^\P{C}\n\r]+', unicode: true), '')
    .replaceAll(RegExp(r'\s*[\n\r\u2028\u2029]\s*'), '\n')
    .trim();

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
  if (text.length > _longest) {
    say(T.navShareTooLong);
    return;
  }
  text = _readable(text);
  if (text.isEmpty) return;
  if (!await _ask(context, text)) return;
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
    final (places: results, :named) = await api.navFind(text);
    if (results.isEmpty) {
      say(T.navNoResults);
      return;
    }
    messenger?.clearSnackBars();
    if (!context.mounted) return;
    final only = results.length == 1 ? results.first : null;
    final NavPlace? place;
    if (only == null) {
      place = await _choose(context, results);
    } else if (named) {
      place = only; // the one that was just said yes to
    } else {
      place = await _confirm(context, only);
    }
    if (place == null) return;
    final saved = await api.setNavDestination(place);
    say(T.navDestinationSet(saved.title));
  } on ApiException catch (e) {
    if (e.unpaired) await api.forgetCode(); // the device's code changed: asked again next time
    say(e.noApi ? T.navShareNoDevice : navErrorText(e));
  } finally {
    api.close();
  }
}

/// before anything is done with it: the device follows its link, or asks Mapbox about it
Future<bool> _ask(BuildContext context, String text) async {
  final link = _link.stringMatch(text);
  return await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(T.navShareAsk),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // a long one: where it leads to first, that needn't be in what's seen of it
              if (link != null && (text.length > 300 || '\n'.allMatches(text).length > 5)) ...[
                Text(link, style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
              ],
              Text(text),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(T.cancel)),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.navigation),
            label: Text(T.navShareGo),
          ),
        ],
      ),
      ) ??
      false;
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

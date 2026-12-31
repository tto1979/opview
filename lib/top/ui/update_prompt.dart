// asking about an update, by itself (now, later, or skip this one): first a newer TOP for the device, once that's done a
// newer topview for this phone. The phone finds both itself. Never both at once: one waits for the other's answer

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/update_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/links.dart';
import 'package:opview/top/services/top_releases.dart';
import 'package:opview/top/services/topview_releases.dart';
import 'package:opview/top/services/update_prompts.dart';
import 'package:opview/top/version.dart';

const _askAgain = Duration(seconds: 2);
const _checks = 45; // times: the device's git gives up after a minute

Completer<void>? _open; // the question on the screen, until it's answered or gone

/// one of the questions here is on the screen
bool get updatePromptOpen => _open != null;

Future<void> _turn() async {
  while (_open != null) {
    await _open!.future;
  }
}

enum _Answer { now, later, skip }

/// how a TOP gets on the device: right away, ready for the next boot, with openpilot kept offroad for it, not before the car is off, or not
/// from here at all
enum _How { parked, nextBoot, carOn, carOff, onDevice }

/// for a device that can be updated from here
_How _howOn(UpdateStatus status, TopUpdate update, DeviceApi api) => status.nextBootFor(update)
    ? _How.nextBoot
    : (status.offroad ? _How.parked : (api.hasHomeApi ? _How.carOn : _How.carOff));

/// a newer TOP for this device, by the phone's own look: at once, and with the car on too. A phone that can't look waits for the
/// device's. Then the driver is asked, if there's one. [onUpdate]: wants it. [stillWanted]: no longer when another page is open
/// meanwhile. False when it came to nothing: no answer, not wanted any more, or it's on its way and may still need something
Future<bool> offerUpdate(BuildContext context, DeviceApi api,
    {required void Function(TopUpdate update) onUpdate, bool Function()? stillWanted, String app = appVersionNumber}) async {
  if (!api.hasUpdateApi) return false;
  bool wanted() => context.mounted && stillWanted?.call() != false;
  final tops = TopReleases.instance;
  UpdateStatus status;
  var old = false; // a TOP before updates from the phone
  try {
    status = await api.updateStatus();
    await tops.look();
    for (var i = 0; tops.ago == null && i < _checks && status.checking && wanted(); i++) {
      await Future<void>.delayed(_askAgain);
      if (!wanted()) return false;
      status = await api.updateStatus();
    }
  } on ApiException catch (e) {
    if (e.unpaired) await api.forgetCode(); // the device's code changed: not sent every minute it's parked
    if (e.status != 404) return false; // not paired, or gone
    old = true;
    status = UpdateStatus(offroad: api.info?.isOffroad ?? false, version: api.info?.version ?? '');
    await tops.look();
  }
  await tops.remember(status);
  status = tops.on(status);
  final update = status.offer;
  // with the car on it takes offline mode
  final next = status.next;
  if (next != null && (next.ask || next.error == 'space')) return await _askNext(context, api, next, stillWanted: stillWanted);
  if (update != null && next != null && next.isFor(update)) return next.ready; // else it's on its way
  final how = old || update == null ? _How.onDevice : _howOn(status, update, api);
  final id = update == null ? '' : (how == _How.carOff ? '${update.id} once the car is off' : update.id);
  if (update != null && await UpdatePrompts.instance.wants(update.id) && await UpdatePrompts.instance.wants(id)) {
    if (_open != null) {
      await _turn(); // the driver may have left it there for long: the device is asked anew
      if (!context.mounted || !wanted()) return false;
      return offerUpdate(context, api, onUpdate: onUpdate, stillWanted: stillWanted, app: app);
    }
    if (!context.mounted || !wanted()) return false;
    final answer = await _askTop(context, status, update, how);
    switch (answer) {
      case _Answer.now:
        onUpdate(update.accepted(carOn: how == _How.carOn, nextBoot: how == _How.nextBoot));
      case _Answer.skip:
        await UpdatePrompts.instance.skip(update.id);
      case _Answer.later:
        UpdatePrompts.instance.later(id);
      case null: // closed without an answer, or by the car that was started: asked again another time
    }
    return true;
  }
  if (!context.mounted || !wanted()) return false;
  await offerTopview(context, status: status, stillWanted: stillWanted, app: app);
  return true;
}

/// what the one that's got ready waits for: a yes to its AGNOS over a hotspot ("Wait": asked again when the app is next opened, it may
/// never see a Wi-Fi), or space, which is only said
Future<bool> _askNext(BuildContext context, DeviceApi api, NextTop next, {bool Function()? stillWanted}) async {
  final id = 'top ${next.branch} ${next.commit} ${next.ask ? 'metered' : 'space'}';
  do {
    await _turn();
    if (!await UpdatePrompts.instance.wants(id)) return true;
  } while (_open != null);
  if (!context.mounted || stillWanted?.call() == false) return false;
  final answer = next.ask
      ? await _ask(context, title: T.updateFound, head: next.name, body: [T.nextAsk(next.bytes ?? 0)], yes: T.nextUseThis, no: T.nextWait)
      : await _ask(context, title: T.update, head: next.name, body: [T.nextNoSpace], yes: null, no: T.ok);
  if (answer != null) UpdatePrompts.instance.later(id);
  if (answer != _Answer.now) return true;
  try {
    await api.updateWithNextBoot(next.branch, next.commit, metered: true);
  } on ApiException {
    // the update page shows how it is
  }
  return true;
}

/// it's downloaded, and there with the next boot: only said. [stillWanted] as it's closed: by the driver, however that was (a tap beside
/// it too). Else by the car that moved off, or another page: said another time
Future<void> tellReady(BuildContext context, String device, NextTop next, {required bool Function() stillWanted}) async {
  final answer = await _ask(context, title: T.nextReadyTitle, head: next.name, body: [T.nextReadyHow], yes: null, no: T.ok);
  if (answer != null || stillWanted()) await UpdatePrompts.instance.readyTold(device, next);
}

/// there's an APK to open, on iOS only the page
bool get _android => defaultTargetPlatform == TargetPlatform.android;

String topviewButton(String version) => _android ? T.topviewGet(version) : T.topviewPage;

/// a newer topview than [app] that can be downloaded, as the phone found it. A phone that can't look: the one for the device's
/// TOP, if the device ([status]) found that
String? newTopview(UpdateStatus? status, String app) {
  final releases = TopviewReleases.instance;
  if (releases.ago != null) return releases.newer(app);
  return status != null && status.topviewIsThere ? status.topviewFor(app) : null;
}

/// a newer TOP comes first, then the topview that goes with that one. Unless the TOP it has needs a newer one than [app] already, or
/// the driver doesn't want that TOP
Future<bool> topFirst(UpdateStatus status, String app) async {
  final top = status.offer;
  if (top == null || status.topviewIsOurs && status.topviewFor(app) != null) return false;
  return !await UpdatePrompts.instance.skipped(top.id);
}

/// why [version], and not the [app] that's on the phone
String topviewReason(UpdateStatus? status, String version, String app) => status != null && status.topviewIsOurs && status.topviewFor(app) == version
    ? T.topviewWhy(shortVersion(status.version), version, app)
    : T.topviewNewer(version, app);

/// a newer topview for this phone: whatever the device is doing, and without one. But not before a newer TOP that the device
/// ([status], else the last one) could have. [stillWanted] says whether it may be asked now
Future<void> offerTopview(BuildContext context, {UpdateStatus? status, bool Function()? stillWanted, String app = appVersionNumber}) async {
  if (versionNumbers(app).isEmpty) return;
  final releases = TopviewReleases.instance, tops = TopReleases.instance;
  bool wanted() => context.mounted && stillWanted?.call() != false;
  final top = status ?? await tops.remembered();
  if (top != null) {
    await tops.look();
    if (await topFirst(tops.on(top), app)) return;
  }
  // the one for the device's TOP may have come out since the last look
  final needed = status != null && status.topviewIsOurs ? status.topviewFor(app) : null;
  await releases.look(app, within: Duration(minutes: needed != null && needed != releases.newer(app) ? 1 : 60));
  final version = newTopview(status, app);
  if (version == null || !wanted()) return;
  final id = 'topview $version';
  do {
    await _turn();
    if (!await UpdatePrompts.instance.wants(id)) return;
  } while (_open != null); // another one came first meanwhile
  if (!context.mounted || !wanted()) return;
  final answer = await _ask(
    context,
    title: T.topviewOld,
    head: 'topview $version',
    body: [topviewReason(status, version, app), if (_android) T.topviewHow],
    yes: topviewButton(version),
  );
  switch (answer) {
    case _Answer.now:
      UpdatePrompts.instance.later(id); // not again while it's being installed
      if (context.mounted) await getTopview(context, version);
    case _Answer.skip:
      await UpdatePrompts.instance.skip(id);
    case _Answer.later:
      UpdatePrompts.instance.later(id);
    case null: // closed by the car that was started, or whatever was opened: asked again after it
      if (wanted()) UpdatePrompts.instance.closed(id);
  }
}

/// [version]'s download in the phone's browser, or the link copied without one. Null: the page with all of them
Future<void> getTopview(BuildContext context, String? version) async {
  final link = topviewLink(version, android: _android);
  if (await openLink(link)) return;
  await Clipboard.setData(ClipboardData(text: '$link'));
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(T.linkCopied)));
}

/// asked on the update page, where it was tapped: only to be sure
Future<bool> confirmUpdate(BuildContext context, DeviceApi api, UpdateStatus status, TopUpdate update) async {
  UpdatePrompts.instance.later(update.id); // seen: not asked about by itself any more
  return await _askTop(context, status, update, _howOn(status, update, api), tapped: true) == _Answer.now;
}

/// the one that's ready, right now and not with the next boot
Future<bool> confirmNext(BuildContext context, UpdateStatus status, NextTop next) async =>
    await _ask(context,
        title: T.update,
        head: next.name,
        body: [status.offroad ? T.updateReadyHow : T.nextRestartOnroadHow],
        yes: T.updateRestart,
        tapped: true) ==
    _Answer.now;

/// [status]'s downloaded one, that isn't one of the updates found: its version doesn't say that it's newer
Future<bool> confirmReady(BuildContext context, UpdateStatus status) async {
  final version = status.readyVersion ?? '';
  return await _ask(
        context,
        title: T.update,
        head: version.isEmpty ? status.readyBranch : 'TOP ${shortVersion(version)}',
        detail: '${status.readyBranch} · ${status.readyCommit}',
        body: [
          T.updateFrom(status.version.isEmpty ? status.branch : 'TOP ${shortVersion(status.version)}'),
          if (!isNewer(version, status.version)) T.updateReadyUnknown,
          T.updateReadyHow,
        ],
        yes: T.updateRestart,
        tapped: true,
      ) ==
      _Answer.now;
}

Future<_Answer?> _askTop(BuildContext context, UpdateStatus status, TopUpdate update, _How how, {bool tapped = false}) {
  final ready = status.isReady(update), can = how != _How.carOff && how != _How.onDevice;
  final again = update.version.isNotEmpty && shortVersion(update.version) == shortVersion(status.version);
  return _ask(
    context,
    title: tapped ? T.update : (again ? T.updateAgain : T.updateFound),
    head: update.name,
    detail: update.detail,
    body: [
      again ? T.updateAgainHow : T.updateFrom(status.version.isEmpty ? status.branch : 'TOP ${shortVersion(status.version)}'),
      switch (how) {
        _How.parked => ready ? T.updateReadyHow : T.updateHow,
        _How.nextBoot => T.updateNextBootHow,
        _How.carOn => T.updateOnroadHow,
        _How.carOff => T.updateWhenOff,
        _How.onDevice => T.updateNeedsDevice,
      },
      if (status.metered && !ready && can && how != _How.nextBoot) T.updateMetered, // that one asks when it comes to it
    ],
    yes: can ? (ready && how != _How.nextBoot ? T.updateRestart : T.updateNow) : null,
    tapped: tapped,
  );
}

Future<_Answer?> _ask(BuildContext context,
    {required String title, String? head, String? detail, required List<String> body, required String? yes, String? no, bool tapped = false}) {
  final open = _open = Completer<void>();
  void gone() {
    if (!open.isCompleted) open.complete();
    if (_open == open) _open = null;
  }

  return showDialog<_Answer>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context).textTheme;
      return _Gone(
        gone,
        child: AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (head != null) Text(head, style: theme.titleMedium),
              if (detail != null && detail.isNotEmpty) Text(detail, style: theme.bodySmall),
              for (final text in body) Padding(padding: const EdgeInsets.only(top: 12), child: Text(text)),
            ],
          ),
          actions: [
            if (tapped)
              TextButton(onPressed: () => Navigator.pop(context, _Answer.later), child: Text(T.cancel))
            else ...[
              if (no == null) TextButton(onPressed: () => Navigator.pop(context, _Answer.skip), child: Text(T.updateSkip)),
              if (yes != null) TextButton(onPressed: () => Navigator.pop(context, _Answer.later), child: Text(no ?? T.updateLater)),
            ],
            if (yes != null)
              FilledButton(onPressed: () => Navigator.pop(context, _Answer.now), child: Text(yes))
            else // nothing to do about it here, only to know
              FilledButton(onPressed: () => Navigator.pop(context, _Answer.later), child: Text(T.ok)),
          ],
        ),
      );
    },
  ).whenComplete(gone);
}

/// a dialog that goes with the whole app has no answer
class _Gone extends StatefulWidget {
  final VoidCallback gone;
  final Widget child;

  const _Gone(this.gone, {required this.child});

  @override
  State<_Gone> createState() => _GoneState();
}

class _GoneState extends State<_Gone> {
  @override
  void dispose() {
    widget.gone();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

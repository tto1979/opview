// asking about an update, by itself (now, later, or skip this one): first a newer TOP for the device, with the car off, then a
// newer topview for this phone, which the phone finds itself. Never both at once: one waits for the other's answer

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/update_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/links.dart';
import 'package:opview/top/services/topview_releases.dart';
import 'package:opview/top/services/update_prompts.dart';
import 'package:opview/top/version.dart';

const _askAgain = Duration(seconds: 2);
const _checks = 45; // times: the device's git gives up after a minute
const _slow = 10; // times: then topview isn't kept waiting any longer

Completer<void>? _open; // the question on the screen, until it's answered or gone

/// one of the questions here is on the screen
bool get updatePromptOpen => _open != null;

Future<void> _turn() async {
  while (_open != null) {
    await _open!.future;
  }
}

enum _Answer { now, later, skip }

/// asks the device, which looks for a newer one if it hasn't for a while, then the driver if there's something to update.
/// [onUpdate]: the driver wants this one. [stillWanted]: no longer when another page is open meanwhile. False when it came to nothing:
/// no answer, or not wanted any more. [onSlow]: the device takes its time
Future<bool> offerUpdate(BuildContext context, DeviceApi api,
    {required void Function(TopUpdate update) onUpdate,
    bool Function()? stillWanted,
    void Function()? onSlow,
    String app = appVersionNumber}) async {
  if (!api.hasUpdateApi) return false;
  bool wanted() => context.mounted && stillWanted?.call() != false;
  UpdateStatus status;
  try {
    status = await api.updateStatus();
    for (var i = 0; i < _checks && status.checking && wanted(); i++) {
      if (i == _slow) onSlow?.call();
      await Future<void>.delayed(_askAgain);
      if (!wanted()) return false;
      status = await api.updateStatus();
    }
  } on ApiException catch (e) {
    if (e.unpaired) await api.forgetCode(); // the device's code changed: not sent every minute it's parked
    return e.status == 404; // a TOP version before it. Else not paired, or gone
  }
  final update = status.offer;
  if (update != null && await UpdatePrompts.instance.wants(update.id)) {
    if (_open != null) {
      await _turn(); // the driver may have left it there for long: the device is asked anew
      if (!context.mounted || !wanted()) return false;
      return offerUpdate(context, api, onUpdate: onUpdate, stillWanted: stillWanted, onSlow: onSlow, app: app);
    }
    if (!context.mounted || !wanted()) return false;
    final answer = await _askTop(context, status, update);
    switch (answer) {
      case _Answer.now:
        onUpdate(update);
      case _Answer.skip:
        await UpdatePrompts.instance.skip(update.id);
      case _Answer.later:
        UpdatePrompts.instance.later(update.id);
      case null: // closed without an answer, or by the car that was started: asked again another time
    }
    return true;
  }
  if (!context.mounted || !wanted()) return false;
  await offerTopview(context, status: status, stillWanted: stillWanted, app: app);
  return true;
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

/// why [version], and not the [app] that's on the phone
String topviewReason(UpdateStatus? status, String version, String app) => status != null && status.topviewIsOurs && status.topviewFor(app) == version
    ? T.topviewWhy(shortVersion(status.version), version, app)
    : T.topviewNewer(version, app);

/// a newer topview for this phone: whatever the device is doing, and without one. [stillWanted] says whether it may be asked now
Future<void> offerTopview(BuildContext context, {UpdateStatus? status, bool Function()? stillWanted, String app = appVersionNumber}) async {
  final releases = TopviewReleases.instance;
  bool wanted() => context.mounted && stillWanted?.call() != false;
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
Future<bool> confirmUpdate(BuildContext context, UpdateStatus status, TopUpdate update) async {
  UpdatePrompts.instance.later(update.id); // seen: not asked about by itself any more
  return await _askTop(context, status, update, tapped: true) == _Answer.now;
}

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

Future<_Answer?> _askTop(BuildContext context, UpdateStatus status, TopUpdate update, {bool tapped = false}) {
  final ready = status.isReady(update);
  final again = update.version.isNotEmpty && shortVersion(update.version) == shortVersion(status.version);
  return _ask(
    context,
    title: tapped ? T.update : (again ? T.updateAgain : T.updateFound),
    head: update.name,
    detail: update.detail,
    body: [
      again ? T.updateAgainHow : T.updateFrom(status.version.isEmpty ? status.branch : 'TOP ${shortVersion(status.version)}'),
      ready ? T.updateReadyHow : T.updateHow,
      if (status.metered && !ready) T.updateMetered,
    ],
    yes: ready ? T.updateRestart : T.updateNow,
    tapped: tapped,
  );
}

Future<_Answer?> _ask(BuildContext context,
    {required String title, String? head, String? detail, required List<String> body, required String yes, bool tapped = false}) {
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
              TextButton(onPressed: () => Navigator.pop(context, _Answer.skip), child: Text(T.updateSkip)),
              TextButton(onPressed: () => Navigator.pop(context, _Answer.later), child: Text(T.updateLater)),
            ],
            FilledButton(onPressed: () => Navigator.pop(context, _Answer.now), child: Text(yes)),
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

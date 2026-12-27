// asking about an update, by itself: a newer TOP is out (now, later, or skip this one), and once the device has it, the topview
// that goes with it. Never both at once, and only with the car off

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/update_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/links.dart';
import 'package:opview/top/services/update_prompts.dart';
import 'package:opview/top/version.dart';

const _askAgain = Duration(seconds: 2);
const _checks = 45; // times: the device's git gives up after a minute

enum _Answer { now, later, skip }

/// asks the device, which looks for a newer one if it hasn't for a while, then the driver if there's something to update.
/// [onUpdate]: the driver wants this one. [stillWanted]: no longer when another page is open meanwhile. False when it came to nothing:
/// no answer, or not wanted any more
Future<bool> offerUpdate(BuildContext context, DeviceApi api,
    {required void Function(TopUpdate update) onUpdate, bool Function()? stillWanted, String app = appVersionNumber}) async {
  if (!api.hasUpdateApi) return false;
  bool wanted() => context.mounted && stillWanted?.call() != false;
  UpdateStatus status;
  try {
    status = await api.updateStatus();
    for (var i = 0; i < _checks && status.checking && wanted(); i++) {
      await Future<void>.delayed(_askAgain);
      if (!wanted()) return false;
      status = await api.updateStatus();
    }
  } on ApiException catch (e) {
    if (e.unpaired) await PairingStore.clear(api.deviceKey); // the device's code changed: not sent every minute it's parked
    return e.status == 404; // a TOP version before it. Else not paired, or gone
  }
  final update = status.offer;
  if (update != null && await UpdatePrompts.instance.wants(update.id)) {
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
  await offerTopview(context, status, app: app);
  return true;
}

/// there's an APK to open, on iOS only the page
bool get _android => defaultTargetPlatform == TargetPlatform.android;

String topviewButton(String version) => _android ? T.topviewGet(version) : T.topviewPage;

/// the topview for the TOP that's on the device, once it can be downloaded
Future<void> offerTopview(BuildContext context, UpdateStatus status, {String app = appVersionNumber}) async {
  final needed = status.topviewFor(app);
  if (needed == null || !status.topviewOut || !status.offroad || status.working) return;
  if (status.topviewDownload(android: _android) == null) return; // nowhere to get it
  final id = 'topview $needed';
  if (!await UpdatePrompts.instance.wants(id) || !context.mounted) return;
  final answer = await _ask(
    context,
    title: T.topviewOld,
    body: [T.topviewWhy(shortVersion(status.version), needed, app), if (_android) T.topviewHow],
    yes: topviewButton(needed),
  );
  switch (answer) {
    case _Answer.now:
      UpdatePrompts.instance.later(id); // not again while it's being installed
      if (context.mounted) await getTopview(context, status);
    case _Answer.skip:
      await UpdatePrompts.instance.skip(id);
    case _Answer.later:
      UpdatePrompts.instance.later(id);
    case null:
  }
}

/// in the phone's browser, or the link copied without one
Future<void> getTopview(BuildContext context, UpdateStatus status) async {
  final link = status.topviewDownload(android: _android);
  if (link == null || await openLink(link)) return;
  await Clipboard.setData(ClipboardData(text: '$link'));
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(T.linkCopied)));
}

/// asked on the update page, where it was tapped: only to be sure
Future<bool> confirmUpdate(BuildContext context, UpdateStatus status, TopUpdate update) async =>
    await _askTop(context, status, update, tapped: true) == _Answer.now;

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
        {required String title, String? head, String? detail, required List<String> body, required String yes, bool tapped = false}) =>
    showDialog<_Answer>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context).textTheme;
        return AlertDialog(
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
        );
      },
    );

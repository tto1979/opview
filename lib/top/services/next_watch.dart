// a TOP that the device gets ready while driving: how it goes, as one line that stays until the next one takes its place, or until it's
// tapped away (update_bar.dart)

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/update_status.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/update_prompts.dart';

const _first = Duration(seconds: 2);
const _again = Duration(seconds: 5);
const _unknown = Duration(minutes: 1);
const _offlineAfter = 3; // looks in a row: it also says "waiting" for a moment between two steps

enum News { getting, preparing, offline, ask, space, ready, restarting, failed }

class UpdateNews {
  final String device; // its deviceKey
  final String id; // the release: branch and commit
  final String name; // "TOP 1.0.0.2"
  final News kind;
  final int? percent;
  final String? why; // failed: what the device said

  const UpdateNews({required this.device, required this.id, required this.name, required this.kind, this.percent, this.why});

  bool get underWay => kind == News.getting || kind == News.preparing || kind == News.offline || kind == News.restarting;

  /// tapped away as this: what follows of the same isn't shown either, however far it is by then
  String get seen => '$id ${underWay ? 'under way' : kind.name}';

  String get text => switch (kind) {
        News.getting => T.newsGetting(name, percent),
        News.preparing => T.newsPreparing(name, percent),
        News.offline => T.newsOffline(name),
        News.ask => T.newsAsk(name),
        News.space => T.newsSpace(name),
        News.ready => T.newsReady(name),
        News.restarting => T.newsRestarting(name),
        News.failed => T.newsFailed(name, why),
      };
}

class NextWatch extends ChangeNotifier {
  /// the device and what it says, null when it can't be asked now: not found, or no pairing code for it (yet)
  final Future<(String device, UpdateStatus status)?> Function() look;

  NextWatch(this.look);

  Timer? _timer;
  int _run = 0;
  int _waiting = 0; // looks in a row
  UpdateNews? _last; // whether it was tapped away or not
  UpdateNews? _news;
  bool _disposed = false;

  /// what's to be shown
  UpdateNews? get news => _news;

  /// anew: it ends by itself when nothing is on its way, or it's ready. What it said stays
  void start() {
    stop();
    final run = _run;
    unawaited(_show(_last)); // it may have been tapped away on another page
    _timer = Timer(_first, () => _look(run));
  }

  void stop() {
    _run++;
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    stop();
    _disposed = true;
    super.dispose();
  }

  /// the driver has just asked for [name], and the device said [status]
  Future<void> asked(String device, UpdateStatus status, String name) async {
    await UpdatePrompts.instance.forgetNews(device);
    _waiting = 0;
    _last = null;
    await _told(device, status, name: name);
    if (!_disposed) start();
  }

  /// it didn't take it
  Future<void> refused(UpdateNews news) async {
    await UpdatePrompts.instance.forgetNews(news.device); // again, after one that was tapped away
    await _show(news);
  }

  /// tapped: gone, until there's something else to say
  void dismiss() {
    final news = _news;
    if (news == null) return;
    _news = null;
    if (!_disposed) notifyListeners();
    unawaited(UpdatePrompts.instance.sawNews(news.device, news.seen));
  }

  Future<void> _show(UpdateNews? news) async {
    _last = news;
    final shown = news != null && await UpdatePrompts.instance.newsSeen(news.device, news.seen) ? null : news;
    if (_disposed || _last != news || shown?.text == _news?.text && shown?.kind == _news?.kind) return;
    _news = shown;
    notifyListeners();
  }

  /// whether there's more to come
  Future<bool> _told(String device, UpdateStatus status, {String? name}) async {
    final next = status.next, last = _last;
    if (next == null) {
      if (last != null && last.kind != News.ready && last.kind != News.restarting && last.kind != News.failed && status.failed.isNotEmpty) {
        await _show(UpdateNews(device: last.device, id: last.id, name: last.name, kind: News.failed, why: T.updateError(status.failed)));
      } else if (last?.kind != News.failed) {
        // installed, or called off: the same one may be got ready again
        await UpdatePrompts.instance.forgetNews(device);
        await _show(null);
      }
      return false;
    }
    final id = '${next.branch} ${next.commit}', same = last?.device == device && last?.id == id ? last : null;
    final waits = !next.ready && !next.busy;
    _waiting = waits ? _waiting + 1 : 0;
    final kind = switch (next) {
      NextTop(state: 'installing') => News.restarting,
      NextTop(ready: true) => News.ready,
      NextTop(ask: true) => News.ask,
      NextTop(error: 'space') => News.space,
      NextTop(state: 'downloading') => News.getting,
      NextTop(state: 'preparing') => News.preparing,
      _ => _waiting >= _offlineAfter ? News.offline : (same != null && same.underWay ? same.kind : News.getting),
    };
    await _show(UpdateNews(
      device: device,
      id: id,
      name: next.version.isEmpty ? name ?? same?.name ?? next.name : next.name, // its version isn't known until it's downloaded
      kind: kind,
      percent: waits && kind == same?.kind ? same?.percent : next.percent,
    ));
    return kind != News.ready;
  }

  Future<void> _look(int run) async {
    Duration? again = _again;
    try {
      final said = await look();
      if (run != _run) return;
      if (said == null) {
        again = _unknown;
      } else if (!await _told(said.$1, said.$2)) {
        again = null;
      }
    } on ApiException catch (e) {
      if (e.status != 0) again = null; // it has no such thing, or doesn't take the code
    } catch (e) {
      debugPrint('[opview] the update on its way: $e'); // the phone's own trouble: tried again
      again = _unknown;
    }
    if (again != null && run == _run) _timer = Timer(again, () => _look(run));
  }
}

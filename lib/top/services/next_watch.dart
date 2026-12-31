// a TOP that the device gets ready while driving: asked how it goes, until it's there and that was said

import 'dart:async';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/update_status.dart';
import 'package:opview/top/services/update_prompts.dart';

const _first = Duration(seconds: 5);
const _again = Duration(seconds: 15);

class NextWatch {
  /// the device, null when it isn't to be asked: no pairing code, or a TOP without updates from the phone
  final Future<UpdateStatus?> Function() look;

  /// says it, if it can be said now, and has it kept once it was (UpdatePrompts.readyTold)
  final Future<void> Function(NextTop next) tell;

  NextWatch(this.look, this.tell);

  Timer? _timer;
  int _run = 0;

  /// anew: it ends by itself when nothing is on its way
  void start() {
    stop();
    final run = _run;
    _timer = Timer(_first, () => _look(run));
  }

  void stop() {
    _run++;
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _look(int run) async {
    final prompts = UpdatePrompts.instance;
    var goOn = true;
    try {
      final status = await look();
      if (run != _run) return;
      final next = status?.next;
      if (next == null) {
        if (status != null) await prompts.forgetReady();
        goOn = false;
      } else if (next.ready) {
        if (await prompts.readyIsNews(next) && run == _run) await tell(next);
        goOn = await prompts.readyIsNews(next);
      }
    } on ApiException catch (e) {
      goOn = e.status == 0; // else it has no such thing, or doesn't take the code
    }
    if (goOn && run == _run) _timer = Timer(_again, () => _look(run));
  }
}

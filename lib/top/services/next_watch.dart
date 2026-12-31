// a TOP that the device gets ready while driving: asked how it goes, until it's there and that was said

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/api/update_status.dart';
import 'package:opview/top/services/update_prompts.dart';

const _first = Duration(seconds: 5);
const _again = Duration(seconds: 15);
const _unknown = Duration(minutes: 1);

class NextWatch {
  /// the device (its deviceKey) and what it says, null when it can't be asked now: not found, or no pairing code for it (yet)
  final Future<(String device, UpdateStatus status)?> Function() look;

  /// says it, if it can be said now, and has it kept once it was (UpdatePrompts.readyTold)
  final Future<void> Function(String device, NextTop next) tell;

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
    Duration? again = _again;
    try {
      final said = await look();
      if (run != _run) return;
      if (said == null) {
        again = _unknown;
      } else {
        final (device, status) = said;
        final next = status.next;
        if (next == null) {
          await prompts.forgetReady(device);
          again = null;
        } else if (next.ready) {
          if (await prompts.readyIsNews(device, next) && run == _run) await tell(device, next);
          if (!await prompts.readyIsNews(device, next)) again = null;
        }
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

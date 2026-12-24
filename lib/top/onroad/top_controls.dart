// taps on the live view, on a TOP device: what the driver can tap on the device's own driving screen, and the other way
// round what's changed there (or with the wheel's buttons) shows here: both are the device's settings
//
// - the experimental mode button (top right): experimental mode on / off
// - the driving personality icon (bottom right): the next one, the distance kept to the car ahead
// - the acceleration personality's gauge (left of it): the next one. Not there with them off; on and off in the settings
// - 高架 / 平面 (over the personality icon), where a viaduct is over the road or an expressway beside its side road
//   (liveMapDataTOP.roadLevel): the GPS can't tell which one the car is on, a tap can. As on the device's map
//
// through the device's opview API, so with its pairing code: asked at the first tap if this phone hasn't it yet

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opview/selfdrive/ui/onroad/alert_renderer.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/top_hud.dart';
import 'package:opview/top/onroad/top_state.dart';
import 'package:opview/top/ui/share_destination.dart' show ensurePaired;

// one of the two boxes, as on the C3 / C3X's map (road_level.py's C3_SIZE): for a finger while driving
const _boxWidth = 230.0;
const _boxHeight = 128.0;
const _margin = 18.0; // the text's
const _inset = 6.0;
const _frame = 4.0;

class TopControls extends StatefulWidget {
  final UIState uiState;

  /// the device the live view is connected to
  final String? Function() host;
  final String language;
  final DeviceApi Function(String host)? makeApi; // tests

  const TopControls({super.key, required this.uiState, required this.host, required this.language, this.makeApi});

  @override
  State<TopControls> createState() => _TopControlsState();
}

class _TopControlsState extends State<TopControls> {
  DeviceApi? _api; // connected and paired
  Future<void> _last = Future<void>.value(); // one after another, as tapped

  TopState get _top => widget.uiState.top;

  @override
  void dispose() {
    _api?.close();
    super.dispose();
  }

  /// the device's API with a pairing code that works, null when the driver gives up
  Future<DeviceApi?> _connected(String host) async {
    if (_api != null && _api!.host == host) return _api;
    _api?.close();
    _api = null;
    final api = widget.makeApi?.call(host) ?? DeviceApi(host, language: widget.language);
    try {
      await api.connect();
      if (mounted && await ensurePaired(context, api)) return _api = api;
    } catch (_) {
      api.close();
      rethrow;
    }
    api.close();
    return null;
  }

  /// [tapped] shows [value] at once, until the device says so too
  void _send<V>(Tapped<V> tapped, V value, Future<void> Function(DeviceApi api) send) {
    HapticFeedback.selectionClick();
    final which = _show(tapped, value);
    _last = _last.then((_) => _deliver(tapped, which, value, send));
  }

  int _show<V>(Tapped<V> tapped, V value) {
    final which = tapped.set(value);
    if (mounted) widget.uiState.notifyNow();
    return which;
  }

  /// the device's own again, and why
  void _undo<V>(Tapped<V> tapped, [String? message]) {
    tapped.clear();
    if (!mounted) return;
    widget.uiState.notifyNow();
    if (message == null) return;
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _deliver<V>(Tapped<V> tapped, int which, V value, Future<void> Function(DeviceApi api) send) async {
    final host = mounted ? widget.host() : null;
    if (host == null) {
      _undo(tapped);
      return;
    }
    try {
      if (!await _sendPaired(host, send)) {
        _undo(tapped);
        return;
      }
      if (tapped.isLast(which)) _show(tapped, value); // the code may have taken a while; not over a newer one
    } on ApiException catch (e) {
      if (e.status == 0) _forget(); // looked for again at the next tap
      _undo(tapped, e.status == 0 ? T.networkError : e.message);
    } catch (_) {
      _undo(tapped, T.networkError);
    }
  }

  /// false when the driver doesn't enter the pairing code
  Future<bool> _sendPaired(String host, Future<void> Function(DeviceApi api) send) async {
    final api = await _connected(host);
    if (api == null) return false;
    try {
      await send(api);
      return true;
    } on ApiException catch (e) {
      if (!e.unpaired) rethrow;
    }
    _forget(); // the device's code changed: asked again
    final again = await _connected(host);
    if (again == null) return false;
    await send(again);
    return true;
  }

  void _forget() {
    _api?.close();
    _api = null;
  }

  void _tapExperimental() {
    final on = !_top.tappedExperimental.show(widget.uiState.experimentalMode);
    _send(_top.tappedExperimental, on, (api) => api.setParam('ExperimentalMode', on));
  }

  void _tapPersonality() {
    // the wheel's distance button's order: relaxed, standard, aggressive
    final next = (_top.tappedPersonality.show(_top.personality) + 2) % 3;
    _top.personalityChangedAt = topNow(); // its name for a moment, as when it changes on the device
    _send(_top.tappedPersonality, next, (api) => api.setParam('LongitudinalPersonality', next));
  }

  void _tapAccel() {
    final shown = _top.shownAccelPersonality();
    if (shown == null) return;
    final next = (shown + 1) % accelPersonalities.length; // the settings' order: sport, normal, eco. Never off
    _send(_top.tappedAccel, next, (api) => api.setParam('AccelPersonality', next));
  }

  void _tapLevel(String level) => _send(_top.tappedLevel, level, (api) => api.setRoadLevel(level));

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final state = widget.uiState;
      if (!state.isConnected || state.feed != Feed.live || !_top.isTop || state.alertSize == 3) return const SizedBox.shrink();
      // as AugmentedRoadView and TopHudLayer: 1080 px tall, the HUD inside the border
      final scale = constraints.maxHeight / 1080;
      final hud = Size(constraints.maxWidth / scale - 2 * uiBorderSize, 1080.0 - 2 * uiBorderSize);
      Widget at(Rect r, Widget child) => Positioned.fromRect(
          rect: Rect.fromLTWH((r.left + uiBorderSize) * scale, (r.top + uiBorderSize) * scale, r.width * scale, r.height * scale),
          child: child);
      Widget button(String label, VoidCallback onTap) => Semantics(
            button: true,
            label: label,
            onTap: onTap,
            child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, excludeFromSemantics: true),
          );
      final level = _top.shownRoadLevel();
      return Stack(children: [
        at(topExpButtonRect(hud), button(T.experimentalMode, _tapExperimental)),
        if (_top.personalityWheel && state.alertSize == 0) at(topPersonalityRect(hud), button(T.drivingPersonality, _tapPersonality)),
        if (_top.personalityWheel && state.alertSize == 0 && _top.shownAccelPersonality() != null)
          at(topAccelRect(hud), button(T.accelPersonality, _tapAccel)),
        // a mid alert reaches up to the navigation card: it isn't covered
        if (level != roadLevelNone && state.alertSize < 2)
          at(
            topRoadLevelRect(hud, alertSize: state.alertSize),
            RoadLevelSwitch(level: level, chosen: _top.shownRoadLevelChosen(), scale: scale, onTap: _tapLevel),
          ),
      ]);
    });
  }
}

/// over the personality icon (over a small alert, which takes its place), under the navigation card
Rect topRoadLevelRect(Size hud, {int alertSize = 0}) {
  final icon = topPersonalityRect(hud);
  final bottom = alertSize == 0 ? icon.top - 24 : alertBoxTop(alertSize, hud.height) - 12;
  return Rect.fromLTRB(icon.right - _boxWidth, bottom - 2 * _boxHeight, icon.right, bottom);
}

/// the two roads as they are, one over the other: the one the map has the car on lit, white (the map's own) or green (the
/// driver's choice). When it doesn't know which, both framed: neither lit, it looked like neither could be tapped
class RoadLevelSwitch extends StatelessWidget {
  final String level;
  final bool chosen;
  final double scale;
  final ValueChanged<String> onTap;

  const RoadLevelSwitch({super.key, required this.level, required this.chosen, required this.scale, required this.onTap});

  static const background = Color(0xFF2A2E34);
  static const taken = Color(0xFFFFFFFF);
  static const chosenColor = TopColors.navArrow;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(23 * scale)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (name, text) in [(roadLevelElevated, T.roadElevated), (roadLevelSurface, T.roadSurface)])
            Expanded(child: _box(name, text, name == level)),
        ],
      ),
    );
  }

  Widget _box(String name, String text, bool lit) => Semantics(
        button: true,
        selected: lit,
        label: text,
        onTap: () => onTap(name),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onTap(name),
          excludeFromSemantics: true,
          child: Container(
            margin: EdgeInsets.all(_inset * scale),
            padding: EdgeInsets.symmetric(horizontal: (_margin - _inset) * scale),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: lit ? (chosen ? chosenColor : taken) : null,
              border: level == roadLevelEither ? Border.all(color: taken, width: _frame * scale) : null,
              borderRadius: BorderRadius.circular(17 * scale),
            ),
            child: ExcludeSemantics(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  text,
                  maxLines: 1,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    fontSize: 64 * scale,
                    height: 1.0,
                    fontWeight: FontWeight.w700,
                    decoration: TextDecoration.none,
                    color: lit
                        ? const Color(0xFF070D12)
                        : level == roadLevelEither
                            ? taken
                            : const Color(0xC8FFFFFF),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

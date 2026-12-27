// TOP's additions to the onroad HUD, drawn over the camera like on the device
// port of TOP's selfdrive/ui/onroad/top_hud.py (comma 3/3X layout) and the border parts of its
// augmented_road_view.py: 1080 px tall reference, scaled to the screen like the rest of the HUD
//
// - road name, brake light tint on the header
// - speed limit sign (round in metric, US style in imperial) with offset bubble, the upcoming limit
//   and the speed limit assist +/- arrows; set speed colors for speed limit assist
// - where the speed cameras are known (Taiwan): the sign with the limit of the one ahead and how far it is, until it's passed, and no
//   sign without one (the device's setting); the average speed in 區間測速; the limit the assist drives at in the set speed's box
// - Smart Cruise Control V-TSC / M-TSC / N-TSC badges, right of the current speed
// - driving personality icon, the acceleration personality's gauge left of it, turn signal / blind spot animation
// - the TOP logo in the experimental mode button's place (the experimental icon in experimental mode)
// - the traffic ahead on the freeway, bottom left (freeway.dart)
// - ALKA border color, blinker / blind spot on the sides of the border

import 'dart:math';
import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/onroad/hud_renderer.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/freeway.dart';
import 'package:opview/top/onroad/freeway_box.dart';
import 'package:opview/top/onroad/top_state.dart';

const _signY = 45.0;
const _signHeight = 204.0;
const _ticketTitleWidth = 206.0; // at most: what is fined for, in its box
const _turnSignalSize = 142.0;
const _turnSignalFrameTime = 0.4; // s per animation frame
const _sccBadgeSize = Size(160, 52);
const _sccBadgeOffsets = [-150.0, -70.0, 10.0]; // y of the badges shown, in turn: V-, M-, N-TSC from the top
const _sccBadgeGap = 24.0; // from the widest current speed
const _personalityTextDuration = 3.0;
const _personalityFadeDuration = 1.0;
const _indicatorWidth = 0.2; // share of the screen width
// navigation card, under the experimental mode button (the device's C3/C3X panel, top_navigation.py, in a card)
const _navCardWidth = 470.0;
const _navCardHeight = 214.0;
const _navCardTop = 242.0;
const _navArrowUnit = 3.0;

class TopColors {
  static const green = Color(0xFF00FF00);
  static const overrideGrey = Color(0xF1919B95);
  static const red = Color(0xFFFF0000);
  static const stretchRed = Color(0xFFFF5C5C); // on a dark box
  static const ticketAmber = Color(0xFFFFC83C); // the box of what else than the speed is fined for
  static const black = Color(0xFF000000);
  static const white = Color(0xFFFFFFFF);
  static const offsetBorder = Color(0xFF4D4D4D);
  static const roadName = Color(0xFFFFD700);
  static const brakeGradientStart = Color(0x72FF7A80);
  static const alkaBorder = Color(0xF16FC0C9);
  static const indicatorBlinker = Color(0xFF00FF00);
  static const indicatorBlindSpot = Color(0xFFFFFF00);
  // hud_renderer.py's, for TOP's set speed
  static const engaged = Color(0xFF80D8A6);
  static const override_ = Color(0xFF919B95);
  static const grey = Color(0xFFA6A6A6);
  static const darkGrey = Color(0xFF727272);
  static const navArrow = Color(0xFF9BE6B9); // the device's navigation accent
}

/// header gradient start color: red tint while braking, null for the stock one
Color? topHeaderGradientStart(UIState s) => s.top.isTop && s.top.brakeLights ? TopColors.brakeGradientStart : null;

/// TOP's MAX label and set speed colors (green with speed limit assist, grey on gas override), null for stock
({Color max, Color speed})? topSetSpeedColors(UIState s) {
  if (!s.top.isTop) return null;
  final top = s.top;
  var maxColor = TopColors.grey;
  var speedColor = TopColors.darkGrey;
  if (s.isCruiseSet) {
    speedColor = TopColors.white;
    if (top.assistActive) {
      speedColor = top.longOverride ? TopColors.overrideGrey : TopColors.green;
      maxColor = top.longOverride ? TopColors.overrideGrey : TopColors.engaged;
    } else if (s.status == UIStatus.disengaged) {
      maxColor = TopColors.white;
    } else if (s.status == UIStatus.override_) {
      maxColor = TopColors.override_;
    } else {
      maxColor = TopColors.engaged;
    }
  }
  return (max: maxColor, speed: speedColor);
}

/// what's in TOP's set speed box, null for stock: while there's no sign for it, the limit the assist drives at, up to the set speed
({String max, String speed})? topSetSpeedTexts(UIState s) {
  final limit = s.top.isTop && s.isCruiseSet ? s.top.assistLimit() : null;
  if (limit == null) return null;
  final setSpeed = s.setSpeed.round();
  return (max: '${T.max} $setSpeed', speed: '${min(limit, setSpeed)}');
}

/// border additions: ALKA color, blinker / blind spot on the left and right fifth of the border
class TopBorder {
  final Color? color;
  final Color? left;
  final Color? right;

  const TopBorder({this.color, this.left, this.right});

  static const width = _indicatorWidth;
}

TopBorder? topBorder(UIState s) {
  if (!s.top.isTop) return null;
  final top = s.top;
  final now = topNow();
  top.leftIndicator.update(top.leftBlinker, top.leftBlindspot, now);
  top.rightIndicator.update(top.rightBlinker, top.rightBlindspot, now);
  Color? side(SideIndicator i) =>
      i.show ? (i.blindSpotColor ? TopColors.indicatorBlindSpot : TopColors.indicatorBlinker) : null;
  return TopBorder(
    color: top.alkaActive && s.status == UIStatus.disengaged ? TopColors.alkaBorder : null,
    left: side(top.leftIndicator),
    right: side(top.rightIndicator),
  );
}

/// a V-TSC / M-TSC / N-TSC badge right of the current speed (the HUD's center), past three digits of it, in the HUD at
/// 1080 px tall. Left of it (center - 260, the device's spot before) they ran into the speed limit sign on a 4:3 screen
Rect topSccBadgeRect(Size hud, double speedWidth, int index) => Rect.fromCenter(
      center: Offset(hud.width / 2 + speedWidth / 2 + _sccBadgeGap + _sccBadgeSize.width / 2, hud.height / 4 + _sccBadgeOffsets[index]),
      width: _sccBadgeSize.width,
      height: _sccBadgeSize.height,
    );

/// the navigation card, under the experimental mode button; on a screen as narrow as 4:3 also under the badges
Rect topNavCardRect(Size hud, double speedWidth) {
  final left = hud.width - 30 - _navCardWidth;
  final badge = topSccBadgeRect(hud, speedWidth, _sccBadgeOffsets.length - 1);
  final top = left < badge.right + 12 ? max(_navCardTop, badge.bottom + 12) : _navCardTop;
  return Rect.fromLTWH(left, top, _navCardWidth, _navCardHeight);
}

// where the HUD's buttons are in it (hud: its size at 1080 px tall), for top_controls.dart's taps too
const _expButtonSize = 192.0;

Rect topExpButtonRect(Size hud) => Rect.fromLTWH(hud.width - 30 - _expButtonSize, 30, _expButtonSize, _expButtonSize);

/// the personality icon: same spot as on the device, bottom right
Rect topPersonalityRect(Size hud) => Rect.fromCenter(center: Offset(hud.width - 77 - 60, hud.height - 30 - 80), width: 188, height: 122);

/// the acceleration personality's gauge: left of the personality icon and on the same bottom line, as on the device
Rect topAccelRect(Size hud) {
  final icon = topPersonalityRect(hud);
  return Rect.fromLTWH(icon.left - 48 - 194, icon.bottom - 128, 194, 128);
}

/// the traffic ahead: the bottom left corner, up to the icons at the right
Rect topFreewayRect(Size hud, int lines) {
  const left = 60.0; // the set speed's
  final height = lines * FreewayBox.height + 12;
  return Rect.fromLTRB(left, hud.height - 30 - height, topAccelRect(hud).left - 30, hud.height - 30);
}

double _clamp01(double v) => v < 0 ? 0 : (v > 1 ? 1 : v);

class TopHudLayer extends StatelessWidget {
  final UIState uiState;
  final double scale;

  const TopHudLayer({super.key, required this.uiState, required this.scale});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      // content size in reference pixels (the HUD area inside the border)
      final w = constraints.maxWidth / scale;
      final h = constraints.maxHeight / scale;
      final top = uiState.top;
      final out = <Widget>[];
      final speedWidth = _widestSpeed(context);
      _roadName(out);
      if (uiState.isCruiseAvailable) {
        _sccBadges(out, Size(w, h), speedWidth);
      }
      final signShown = uiState.isCruiseAvailable || top.cameraSignShown() || top.stretchShown();
      final signBottom = signShown ? _speedLimit(out, context) : null;
      if (top.ticketShown()) _ticket(out, context, signBottom);
      _expButton(out, w);
      if (top.personalityWheel && uiState.alertSize == 0) {
        _personality(out, w, h);
        final accel = top.shownAccelPersonality();
        final gauge = topAccelRect(Size(w, h));
        if (accel != null) {
          out.add(_image(_r(gauge.left, gauge.top, gauge.width, gauge.height), 'accel_${accelPersonalities[accel]}.png'));
        }
      }
      final freeway = uiState.alertSize == 0 ? top.shownFreeway() : const <FreewayLine>[];
      if (freeway.isNotEmpty) {
        final box = topFreewayRect(Size(w, h), freeway.length);
        out.add(Positioned(
          left: box.left * scale,
          top: box.top * scale,
          child: FreewayBox(lines: freeway, scale: scale, maxWidth: box.width),
        ));
      }
      if (top.timSignals && (top.leftBlinker || top.rightBlinker)) _turnSignals(out, w, h);
      if (top.navRouting()) _navCard(out, topNavCardRect(Size(w, h), speedWidth));
      return Stack(children: out);
    });
  }

  // -- helpers --

  Rect _r(double x, double y, double w, double h) => Rect.fromLTWH(x * scale, y * scale, w * scale, h * scale);

  TextStyle _style(double size, Color color, FontWeight weight) =>
      TextStyle(fontSize: size * scale, color: color, fontWeight: weight, height: 1.0);

  /// text centered on x with its top at y (raylib draws text from its top left corner)
  Widget _textAt(String text, double cx, double y, double size, Color color, FontWeight weight) => Positioned(
        left: (cx - 300) * scale,
        width: 600 * scale,
        top: y * scale,
        child: Text(text, textAlign: TextAlign.center, maxLines: 1, softWrap: false, style: _style(size, color, weight)),
      );

  /// text centered in a box (scaled rect), may be wider than it
  Widget _textIn(Rect box, String text, double size, Color color, FontWeight weight) => Positioned.fromRect(
        rect: box,
        // min 0: OverflowBox passes the box's tight size on as the minimum otherwise, the text then fills the
        // whole box and sits in its top left corner
        child: OverflowBox(
          minWidth: 0,
          minHeight: 0,
          maxWidth: double.infinity,
          maxHeight: double.infinity,
          child: Text(text, maxLines: 1, softWrap: false, textAlign: TextAlign.center, style: _style(size, color, weight)),
        ),
      );

  Widget _box(Rect r, {Color? color, double radius = 0, Color? border, double borderWidth = 0}) => Positioned.fromRect(
        rect: r,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(radius * scale),
            border: border == null ? null : Border.all(color: border, width: borderWidth * scale),
          ),
        ),
      );

  Widget _circle(double cx, double cy, double radius, Color color) => Positioned.fromRect(
        rect: _r(cx - radius, cy - radius, radius * 2, radius * 2),
        child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: color)),
      );

  Widget _image(Rect r, String name, {bool flip = false, double opacity = 1}) {
    Widget image = Image.asset('assets/top/$name', fit: BoxFit.fill, gaplessPlayback: true);
    if (flip) image = Transform.flip(flipX: true, child: image);
    if (opacity < 1) image = Opacity(opacity: opacity, child: image);
    return Positioned.fromRect(rect: r, child: image);
  }

  // -- road name --

  void _roadName(List<Widget> out) {
    final name = uiState.top.roadName;
    if (name.isEmpty) return;
    out.add(Positioned(
      top: -4 * scale,
      left: 20 * scale,
      right: 20 * scale,
      height: 60 * scale,
      child: Center(
        child: Container(
          constraints: BoxConstraints(minWidth: 200 * scale),
          padding: EdgeInsets.symmetric(horizontal: 20 * scale),
          decoration: BoxDecoration(color: const Color(0x78000000), borderRadius: BorderRadius.circular(12 * scale)),
          child: Center(
            widthFactor: 1,
            child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: _style(48, TopColors.roadName, FontWeight.w600)),
          ),
        ),
      ),
    ));
  }

  // -- smart cruise control --

  void _sccBadges(List<Widget> out, Size hud, double speedWidth) {
    final top = uiState.top;
    final badges = [
      ('V-TSC', top.sccVisionEnabled, top.sccVisionActive, top.sccVisionSince),
      ('M-TSC', top.sccMapEnabled, top.sccMapActive, top.sccMapSince),
      ('N-TSC', top.sccNavEnabled, top.sccNavActive, top.sccNavSince), // the navigation route's turns
    ];
    var shown = 0;
    for (final (text, enabled, active, since) in badges) {
      if (!enabled) continue;
      // blinking while it slows the car down
      if (!active || topPulse(since)) _sccBadge(out, topSccBadgeRect(hud, speedWidth, shown), text);
      shown++;
    }
  }

  /// width of the widest current speed, three digits, as HudRenderer draws it
  double _widestSpeed(BuildContext context) => _widthOf(context, '000', fontCurrentSpeed, FontWeight.bold);

  double _widthOf(BuildContext context, String text, double size, FontWeight weight) {
    final style = DefaultTextStyle.of(context).style.merge(_style(size, TopColors.white, weight));
    final painter = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr)..layout();
    final width = painter.width / scale;
    painter.dispose();
    return width;
  }

  void _sccBadge(List<Widget> out, Rect badge, String text) {
    final box = _r(badge.left, badge.top, badge.width, badge.height);
    out.add(_box(box, color: uiState.top.longOverride ? TopColors.overrideGrey : TopColors.green, radius: 10));
    out.add(_textIn(box, text, 42, const Color(0xC8000000), FontWeight.w700));
  }

  // -- speed limit --

  Rect get _sign {
    final metric = uiState.isMetric;
    return Rect.fromLTWH(metric ? 280 : 272, _signY, metric ? 200 : 172, _signHeight);
  }

  /// where the sign and the box below it end, null without
  double? _speedLimit(List<Widget> out, BuildContext context) {
    final top = uiState.top;
    final sign = _sign;
    if (top.assistState == 'preActive') {
      _preActiveArrow(out, sign);
      if (topPulse(top.preActiveSince)) _signOf(out, sign, top.speedLimitText, _limitColor(), top.speedLimitOffsetText);
      // what's ahead all the same, and doesn't blink with it
      if (top.cameraSignShown()) {
        return _signBox(out, context, sign, top.cameraTextAndLimit, top.countdownText(top.cameraDistance),
            color: top.cameraOverspeed(uiState.displaySpeed) ? TopColors.stretchRed : null);
      }
      return top.stretchShown() ? _stretch(out, context, sign, ownSign: false) : sign.bottom;
    }
    final overCamera = top.cameraOverspeed(uiState.displaySpeed)
        ? TopColors.red
        : (top.cameraLimitStale ? TopColors.overrideGrey : TopColors.black);
    if (top.cameraSignShown()) {
      _signOf(out, sign, top.cameraLimitText, overCamera, '');
      return _signBox(out, context, sign, top.cameraText, top.countdownText(top.cameraDistance));
    }
    if (top.stretchShown() && !(top.roadSignShown() && uiState.isCruiseAvailable)) {
      _signOf(out, sign, top.cameraLimitText, overCamera, '');
      return _stretch(out, context, sign);
    }
    if (!top.roadSignShown()) return null;
    _signOf(out, sign, top.speedLimitText, _limitColor(), top.speedLimitOffsetText);
    if (top.stretchShown()) return _stretch(out, context, sign, ownSign: false);
    if (top.showSpeedLimitAhead) {
      return _signBox(out, context, sign, T.ahead, '${top.speedLimitAheadDisplay}', note: top.aheadDistanceText);
    }
    return sign.bottom;
  }

  /// what else than the speed is fined for ahead, and how far that is: a box of its own below the sign and its box, or in its place
  void _ticket(List<Widget> out, BuildContext context, double? signBottom) {
    final top = uiState.top;
    _signBox(out, context, _sign, top.ticketText(), top.countdownText(top.ticketDistance),
        color: TopColors.ticketAmber, top: signBottom == null ? _sign.top : signBottom + 10);
  }

  void _signOf(List<Widget> out, Rect sign, String text, Color color, String sub) =>
      uiState.isMetric ? _roundSign(out, sign, text, color, sub) : _usSign(out, sign, text, color, sub);

  Color _limitColor() {
    final top = uiState.top;
    if (top.speedLimitMode >= speedLimitModeWarning && top.overspeed(uiState.displaySpeed)) return TopColors.red;
    if (top.speedLimitStale) return TopColors.overrideGrey;
    return TopColors.black;
  }

  double _subFactor(String sub) => sub.length >= 3 ? 0.475 : (uiState.isMetric ? 0.5 : 0.6);

  /// EU Vienna Convention style round sign
  void _roundSign(List<Widget> out, Rect sign, String text, Color color, String sub) {
    final size = min(sign.width, sign.height);
    final cx = sign.left + sign.width / 2;
    final cy = sign.top + sign.height / 2;
    final radius = size / 2;
    final ring = size * 0.12;
    out.add(_circle(cx, cy, radius, TopColors.red));
    out.add(_circle(cx, cy, radius - ring, TopColors.white));
    final inner = _r(cx - radius + ring, cy - radius + ring, size - 2 * ring, size - 2 * ring);
    out.add(_textIn(inner, text, text.length >= 3 ? 70 : 85, color, FontWeight.w700));

    if (sub.isEmpty) return;
    final off = size * 0.4;
    final overlap = off * 0.25;
    final ox = cx + radius - off / 1.25 + overlap;
    final oy = cy - radius - off / 1.75 + overlap;
    out.add(_circle(ox + off / 2, oy + off / 2, off / 2 + 3, TopColors.offsetBorder));
    out.add(_circle(ox + off / 2, oy + off / 2, off / 2 - 3, TopColors.black));
    out.add(_textIn(_r(ox, oy, off, off), sub, off * _subFactor(sub), TopColors.white, FontWeight.w700));
  }

  /// US / Canada MUTCD style sign
  void _usSign(List<Widget> out, Rect sign, String text, Color color, String sub) {
    out.add(_box(_r(sign.left, sign.top, sign.width, sign.height), color: TopColors.white, radius: 32));
    final inner = Rect.fromLTWH(sign.left + 10, sign.top + 10, sign.width - 20, sign.height - 20);
    out.add(_box(_r(inner.left, inner.top, inner.width, inner.height), radius: 22, border: TopColors.black, borderWidth: 4));
    final cx = inner.left + inner.width / 2;
    out.add(_textAt(T.speedSign, cx, inner.top + 10, 40, TopColors.black, FontWeight.w600));
    out.add(_textAt(T.limitSign, cx, inner.top + 50, 40, TopColors.black, FontWeight.w600));
    out.add(_textAt(text, cx, inner.top + 80, 90, color, FontWeight.w700));

    if (sub.isEmpty) return;
    final box = sign.width * 0.4;
    final overlap = box * 0.25;
    final r = _r(sign.left + sign.width - box / 1.5 + overlap, sign.top - box / 1.25 + overlap, box, box);
    out.add(_box(r, color: TopColors.black, radius: box * 0.2, border: TopColors.offsetBorder, borderWidth: 6));
    out.add(_textIn(r, sub, box * _subFactor(sub), TopColors.white, FontWeight.w700));
  }

  /// a box below the sign (or from top on): a title, and a number with a line below it, or a distance. color: the title's and the
  /// frame's. Its bottom
  double _signBox(List<Widget> out, BuildContext context, Rect sign, String title, String value,
      {String note = '', Color? color, double? top}) {
    final small = note.isEmpty;
    final size = small ? 54.0 : 70.0;
    var titleSize = 40.0;
    while (top != null && titleSize > 26 && _widthOf(context, title, titleSize, FontWeight.w600) > _ticketTitleWidth) {
      titleSize--; // beside the set speed when there's no sign
    }
    final widest = max(_widthOf(context, title, titleSize, FontWeight.w600), _widthOf(context, value, size, FontWeight.w700));
    final w = max(170.0, widest + 32);
    final h = small ? 124.0 : 160.0;
    final x = sign.left + (sign.width - w) / 2;
    final y = top ?? sign.bottom + 10;
    out.add(_box(_r(x, y, w, h), color: const Color(0xB4000000), radius: 16, border: color ?? const Color(0x64FFFFFF), borderWidth: 3));
    final cx = x + w / 2;
    out.add(_textAt(title, cx, y + (small ? 12 : 4) + (40 - titleSize) / 2, titleSize, color ?? const Color(0xFFC8C8C8), FontWeight.w600));
    out.add(_textAt(value, cx, y + (small ? 58 : 38), size, TopColors.white, FontWeight.w700));
    if (!small) out.add(_textAt(note, cx, y + 110, 40, const Color(0xFFB4B4B4), FontWeight.w400));
    return y + h;
  }

  /// 區間測速, below the sign ([ownSign]: its own, that's red when the car is too fast now; else its title is): the average speed since
  /// its start, and what's left of it, counted down to its end
  double _stretch(List<Widget> out, BuildContext context, Rect sign, {bool ownSign = true}) {
    final top = uiState.top;
    final average = top.stretchAverageText(ownSign: ownSign);
    final titleColor = !ownSign && top.cameraOverspeed(uiState.displaySpeed) ? TopColors.stretchRed : const Color(0xFFC8C8C8);
    final left = T.left(top.countdownText(top.stretchLeft));
    final widest = [
      _widthOf(context, T.averageSpeed, 40, FontWeight.w600),
      _widthOf(context, average, 76, FontWeight.w700),
      _widthOf(context, left, 46, FontWeight.w700),
    ].reduce(max);
    final w = max(170.0, widest + 32);
    final y = sign.bottom + 10;
    out.add(_box(_r(sign.center.dx - w / 2, y, w, 184),
        color: const Color(0xB4000000), radius: 16, border: const Color(0x64FFFFFF), borderWidth: 3));
    final cx = sign.center.dx;
    out.add(_textAt(T.averageSpeed, cx, y + 8, 40, titleColor, FontWeight.w600));
    out.add(_textAt(average, cx, y + 50, 76, top.stretchOverspeed ? TopColors.stretchRed : TopColors.white, FontWeight.w700));
    out.add(_textAt(left, cx, y + 128, 46, TopColors.white, FontWeight.w700));
    return y + 184;
  }

  /// speed limit assist waiting for the driver: +/- arrow towards the limit, bouncing
  void _preActiveArrow(List<Widget> out, Rect sign) {
    final top = uiState.top;
    final setSpeed = roundHalfEven(uiState.setSpeed);
    final limit = top.speedLimitFinalLastDisplay;
    if (setSpeed == limit) return;
    final since = top.preActiveSince;
    final t = since == null ? 0.0 : topNow() - since;
    final bounce = 20 * sin(t * 2 * pi);
    final up = setSpeed < limit;
    const size = 105.0;
    final x = sign.left + sign.width + 36;
    final y = sign.top + sign.height / 2 - size / 2 + (up ? bounce : -bounce);
    out.add(_image(_r(x, y, size, size), up ? 'img_plus_arrow_up.png' : 'img_minus_arrow_down.png'));
  }

  // -- experimental mode button: TOP's logo, no dark circle (exp_button.py + TopHudRenderer) --

  void _expButton(List<Widget> out, double w) {
    const iconSize = 144.0;
    final center = topExpButtonRect(Size(w, 0)).center;
    final cx = center.dx;
    final cy = center.dy;
    final experimental = uiState.top.tappedExperimental.show(uiState.experimentalMode);
    final size = experimental ? iconSize : iconSize * 1.4;
    out.add(_image(
      _r(cx - size / 2, cy - size / 2, size, size),
      experimental ? 'experimental.png' : 'button_home.png',
      opacity: uiState.top.engageable ? 1.0 : 180 / 255,
    ));
  }

  // -- personality --

  void _personality(List<Widget> out, double w, double h) {
    final top = uiState.top;
    final elapsed = topNow() - top.personalityChangedAt;
    final personality = top.tappedPersonality.show(top.personality);
    final icon = topPersonalityRect(Size(w, h));
    final x = icon.center.dx;
    final y = icon.center.dy;
    final textOpacity = _clamp01(1.0 - (elapsed - _personalityTextDuration) / _personalityFadeDuration);
    final imageOpacity = _clamp01((elapsed - _personalityTextDuration) / _personalityFadeDuration);
    if (elapsed < _personalityTextDuration && textOpacity > 0) {
      out.add(_textIn(_r(x - 300, y - 40, 600, 80), T.personality(personality), 40,
          Color.fromRGBO(255, 255, 255, textOpacity), FontWeight.w700));
    }
    if (imageOpacity > 0) {
      const names = ['aggressive.png', 'standard.png', 'relaxed.png'];
      out.add(_image(_r(icon.left, icon.top, icon.width, icon.height), names[personality], opacity: imageOpacity));
    }
  }

  // -- navigation: the next turn, its distance and road, time and distance left --

  void _navCard(List<Widget> out, Rect card) {
    final top = uiState.top;
    final x = card.left;
    final y = card.top;
    out.add(_box(_r(x, y, card.width, card.height), color: const Color(0xC8000000), radius: 24));
    out.add(Positioned.fromRect(
      rect: _r(x + 16, y + 16, 120, 120),
      child: CustomPaint(painter: NavArrowPainter(top.navModifier, _navArrowUnit * scale, TopColors.navArrow)),
    ));
    out.add(_textLeft(_r(x + 150, y + 22, _navCardWidth - 170, 80), top.navDistanceText(top.navManeuverDistance), 72,
        TopColors.white, FontWeight.w700,
        whole: true));
    out.add(_textLeft(_r(x + 150, y + 104, _navCardWidth - 170, 46), top.navRoad, 40, TopColors.white, FontWeight.w600));
    out.add(_textLeft(_r(x + 24, y + 160, _navCardWidth - 48, 44), top.navRemainingText, 38, TopColors.grey, FontWeight.w600));
  }

  /// one line from the box's left edge. Too long, it's cut with …, or smaller if it has to be read [whole] (a distance)
  Widget _textLeft(Rect box, String text, double size, Color color, FontWeight weight, {bool whole = false}) {
    final line = Text(text, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: _style(size, color, weight));
    return Positioned.fromRect(
      rect: box,
      child: whole ? FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.topLeft, child: line) : line,
    );
  }

  // -- turn signals --

  void _turnSignals(List<Widget> out, double w, double h) {
    final top = uiState.top;
    final frame = (topNow() / _turnSignalFrameTime).floor() % 2;
    final y = (top.leftBlindspot || top.rightBlindspot) ? (h - _turnSignalSize) / 2 : 350.0;
    final leftX = w / 2 - 50 - 360 * (top.leftBlindspot ? 2 : 0);
    final rightX = w / 2 - 50 + 360 * (top.rightBlindspot ? 2 : 0);
    String name(bool blindSpot) => blindSpot ? 'tim_turn_signal_1_red.png' : 'tim_turn_signal_${frame + 1}.png';
    if (top.leftBlinker) {
      out.add(_image(_r(leftX, y, _turnSignalSize, _turnSignalSize), name(top.leftBlindspot)));
    }
    if (top.rightBlinker) {
      out.add(_image(_r(rightX, y, _turnSignalSize, _turnSignalSize), name(top.rightBlindspot), flip: true));
    }
  }
}

/// the maneuver arrow's polyline around its center, in units (TOP's top_navigation.py arrow_points):
/// straight, or bent left / right
List<Offset> navArrowPoints(String modifier) {
  if (modifier == 'straight' || modifier.isEmpty) {
    return const [Offset(0, 14), Offset(0, -12), Offset(-6, -5), Offset(0, -12), Offset(6, -5)];
  }
  final f = modifier.contains('left') ? -1.0 : 1.0;
  return [
    Offset(-f * 9, 14), Offset(-f * 9, -4), Offset(-f * 2, -9), Offset(f * 9, -9), //
    Offset(f * 3, -15), Offset(f * 9, -9), Offset(f * 3, -3),
  ];
}

class NavArrowPainter extends CustomPainter {
  final String modifier;
  final double unit; // px per unit
  final Color color;

  const NavArrowPainter(this.modifier, this.unit, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final points = [for (final p in navArrowPoints(modifier)) c + p * unit];
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final p in points.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.5 * unit
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(NavArrowPainter oldDelegate) =>
      oldDelegate.modifier != modifier || oldDelegate.unit != unit || oldDelegate.color != color;
}

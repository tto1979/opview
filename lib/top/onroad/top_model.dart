// TOP's lead drawing over the camera, port of TOP's selfdrive/ui/onroad/top_model.py (Qt model.cc)
//
// - lead chevron with a base, distance (m) and lead speed (km/h, green when the lead is pulling away, red when it
//   is closing in) next to the first lead
// - the second lead's chevron only when it is more than 3 m away from the first one
// - "lock-on" boxes around the model's leads (from Ichiro's UI): on the matching radarState lead, or on the model's
//   own lead position while radard has no lead for it
//
// device pixels are on a 1080 px tall screen: [scale] converts them, like the rest of the HUD

import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/top/onroad/top_state.dart';
import 'package:opview/top/theme.dart';

const lockonMax = 2;
const lockonSnapTime = 0.5; // s without a box: the next one starts at its target instead of gliding from the old spot
const radarToCamera = 1.52; // same as selfdrive/controls/radard.py
const _lockonGreen = (23, 241, 66);
const _lockonRed = (245, 0, 0);
const _glowColor = Color.fromARGB(210, 218, 202, 37);
const _chevronRgb = (201, 34, 49);
const _homebaseH = 12.0;

/// a radarState lead is there: 'present' since 0.11.2, 'status' before
bool leadPresent(Map<String, dynamic>? lead) => lead != null && (lead['present'] == true || lead['status'] == true);

/// screen point of a radar lead at [dRel] m ahead, [yRel] m to the left, null when off screen
typedef LeadProjector = Offset? Function(double dRel, double yRel);

double _d(dynamic v) => (v as num?)?.toDouble() ?? 0.0;

Color _rgba((int, int, int) c, double alpha) => Color.fromARGB(alpha.clamp(0.0, 255.0).toInt(), c.$1, c.$2, c.$3);

class _Chevron {
  final List<Offset> glow;
  final List<Offset> chevron;
  final int fillAlpha;
  final double dRel;
  final double vRel;

  _Chevron(this.glow, this.chevron, this.fillAlpha, this.dRel, this.vRel);

  Offset get tip => chevron[0];
}

class TopLeadPainter {
  final UIState state;
  final Rect rect; // the camera's content rect, inside the border
  final double scale;
  final LeadProjector project;

  TopLeadPainter({required this.state, required this.rect, required this.scale, required this.project});

  LeadDrawState get _draw => state.top.leadDraw;

  void paint(Canvas canvas) {
    final radar = [state.leadOne, state.leadTwo];
    final chevrons = <_Chevron?>[null, null];
    // screen position of each lock-on box, null while there is nothing to place it on
    final points = <Offset?>[null, null];
    for (var i = 0; i < 2; i++) {
      final lead = radar[i];
      if (!leadPresent(lead)) continue;
      final dRel = _d(lead!['dRel']), yRel = _d(lead['yRel']), vRel = _d(lead['vRel']);
      final point = project(dRel, yRel);
      if (point == null) continue;
      // the lock-on box follows its radar lead, also when both leads are the same car
      points[i] = point;
      if (i == 1 && (_d(radar[0]?['dRel']) - dRel).abs() <= 3.0) continue;
      chevrons[i] = _chevron(dRel, vRel, point);
    }

    // radard only reports a lead from model prob 0.5, the boxes show from 0.2: below that, or without a radar lead,
    // place the box on the model's lead (same conversion as radard's vision lead)
    final model = state.top.modelLeads;
    final n = min(model.length, lockonMax);
    for (var i = 0; i < n; i++) {
      if (points[i] == null && model[i].hasPosition) points[i] = project(model[i].x - radarToCamera, -model[i].y);
    }

    canvas.saveLayer(null, Paint()..blendMode = BlendMode.plus); // additive, like the device
    for (var i = 0; i < n; i++) {
      final point = points[i];
      if (model[i].prob > 0.2 && model[i].hasPosition && point != null) _lockon(canvas, model[i], point, i);
    }
    canvas.restore();

    for (var i = 0; i < 2; i++) {
      final c = chevrons[i];
      if (c == null) continue;
      canvas.drawPath(ui.Path()..addPolygon(c.glow, true), Paint()..color = _glowColor);
      canvas.drawPath(ui.Path()..addPolygon(c.chevron, true), Paint()..color = _rgba(_chevronRgb, c.fillAlpha.toDouble()));
      if (i == 0) _leadText(canvas, c);
    }
  }

  // -- lead chevron --

  _Chevron _chevron(double dRel, double vRel, Offset point) {
    const speedBuff = 10.0, leadBuff = 40.0;
    var fillAlpha = 0.0;
    if (dRel < leadBuff) {
      fillAlpha = 255 * (1.0 - dRel / leadBuff);
      if (vRel < 0) fillAlpha += 255 * (-vRel / speedBuff);
      fillAlpha = min(fillAlpha, 255.0);
    }

    final sz = ((25 * 30) / (dRel / 3 + 30)).clamp(15.0, 30.0) * 2.35 * scale;
    final x = min(max(point.dx, rect.left), rect.right - sz / 2);
    final y = min(point.dy, rect.bottom - sz * 0.6);
    final gxo = sz / 5, gyo = sz / 10, hb = _homebaseH * scale;

    final glow = [
      Offset(x, y - gyo),
      Offset(x - sz * 1.35 - gxo, y + sz + gyo),
      Offset(x - sz * 1.35 - gxo, y + sz + gyo + hb),
      Offset(x, y + sz + hb + gyo + 10 * scale),
      Offset(x + sz * 1.35 + gxo, y + sz + gyo + hb),
      Offset(x + sz * 1.35 + gxo, y + sz + gyo),
    ];
    final chevron = [
      Offset(x, y),
      Offset(x - sz * 1.25, y + sz),
      Offset(x - sz * 1.25, y + sz + hb),
      Offset(x, y + sz + hb - 7 * scale),
      Offset(x + sz * 1.25, y + sz + hb),
      Offset(x + sz * 1.25, y + sz),
    ];
    return _Chevron(glow, chevron, fillAlpha.clamp(0.0, 255.0).toInt(), dRel, vRel);
  }

  void _leadText(Canvas canvas, _Chevron lead) {
    final size = 44 * scale;
    final dist = '${lead.dRel.toStringAsFixed(0)}m';
    final kmph = '${((lead.vRel + state.vEgo) * 3.6).toStringAsFixed(0)}k';
    final dx = 2 * scale; // keep clear of the chevron tip

    final draw = _draw;
    final Color speedColor;
    if (draw.aRel >= draw.aRelColor) {
      draw.aRelColor = -0.1; // hysteresis
      speedColor = const Color.fromARGB(255, 23, 241, 66);
    } else {
      draw.aRelColor = 0.0;
      speedColor = const Color.fromARGB(255, 245, 0, 0);
    }

    final distText = _text(dist, size, Colors.white);
    final kmphText = _text(kmph, size, speedColor);
    final baseY = lead.tip.dy - distText.height; // bottom aligned to the chevron tip
    final distPos = Offset(lead.tip.dx + dx, baseY);
    final kmphPos = Offset(lead.tip.dx - dx - 2 * scale - kmphText.width, baseY);
    final shadow = Offset(2 * scale, 2 * scale);
    final distShadow = _text(dist, size, const Color.fromARGB(200, 0, 0, 0));
    final kmphShadow = _text(kmph, size, const Color.fromARGB(200, 0, 0, 0));
    distShadow.paint(canvas, distPos + shadow);
    kmphShadow.paint(canvas, kmphPos + shadow);
    distText.paint(canvas, distPos);
    kmphText.paint(canvas, kmphPos);
    for (final t in [distShadow, kmphShadow, distText, kmphText]) {
      t.dispose();
    }
  }

  // -- lock-on box --

  void _lockon(Canvas canvas, ModelLead lead, Offset vd, int num) {
    final left = rect.left, top = rect.top, right = rect.right, bottom = rect.bottom;
    final draw = _draw;

    final dRel = lead.x;
    var aRel = lead.a;
    draw.aRel = aRel;

    final sz = ((25 * 30) / (dRel / 3 + 30)).clamp(15.0, 30.0) * 2.35 * scale;
    var x = min(max(vd.dx, left), right - sz / 2);
    var y = vd.dy;

    final probAlpha = lead.prob.clamp(0.0, 1.0) * 245;
    final green = _rgba(_lockonGreen, probAlpha);
    var ww = 300 * 1.25 * scale, hh = 300 * 1.25 * scale;
    var d = max(dRel, 1.0);

    final lk = draw.lockon[num];
    final now = topNow();
    if (lk.lastDrawn < 0 || now - lk.lastDrawn > lockonSnapTime) {
      lk.x = x;
      lk.y = y;
      lk.d = d;
    }
    lk.lastDrawn = now;
    lk.x += (x - lk.x) / 6;
    lk.y += (y - lk.y) / 6;
    lk.d += (d - lk.d) / 6;
    x = lk.x;
    y = lk.y;
    d = max(lk.d, 1.0);
    lk.a += (aRel - lk.a) / 10;
    aRel = lk.a;

    // narrow road camera
    var dh = 50.0 * scale;
    final dd = max((d - 25) / (75.0 / 2) + 1, 1.0);
    dh /= dd;

    ww = ww * 2 * 5 / d;
    hh = hh * 2 * 5 / d;
    y = min(bottom, y - dh) + dh;
    final r = Rect.fromLTWH(x - ww / 2, y - hh - dh, ww, hh);
    final cx = r.center.dx, cy = r.center.dy;

    final l0 = draw.lockon[0], l1 = draw.lockon[1];
    final y0 = l0.x * l0.d, y1 = l1.x * l1.d;
    final apart = (y0 - y1).abs() > 300 * scale;
    final firstOnRight = l0.x > l1.x - 20 * scale;
    final fontSize = 38 * scale;
    final lineW = 2 * scale;

    if (num == 0) {
      _box(canvas, r, lineW, green);
      if (firstOnRight) {
        lk.lxt += (r.right - lk.lxt) / 20;
        lk.lxf += (right - lk.lxf) / 20;
      } else {
        lk.lxt += (r.left - lk.lxt) / 20;
        lk.lxf += (left - lk.lxf) / 20;
      }
      _text(' ${num + 1}', fontSize, green)
        ..paint(canvas, r.topLeft)
        ..dispose();
      final lxt = min(max(lk.lxt, r.left), r.right);
      _line(canvas, Offset(lxt, r.top), Offset(lk.lxf, top), lineW, green);

      if (ww >= 40 * scale) {
        final wwa = min(min(max(ww * 0.15, 10 * scale), 40 * scale), ww);
        final edge = x + ww / 2;
        final boxTop = y - hh - dh;
        if (aRel > 0) {
          final hha = max(1 - 0.1 / aRel, 0.0) * hh;
          _fill(canvas, [
            Offset(edge - wwa / 2 - wwa / 2 * hha / hh, boxTop + (hh - hha)),
            Offset(edge - wwa / 2, boxTop + hh),
            Offset(edge, boxTop + hh),
            Offset(edge, boxTop + (hh - hha)),
          ], _rgba(_lockonGreen, probAlpha * 0.9));
        } else if (aRel < 0) {
          final hha = max(1 + 0.1 / aRel, 0.0) * hh;
          _fill(canvas, [
            Offset(edge - wwa / 2, boxTop),
            Offset(edge - wwa / 2 - wwa / 2 * hha / hh, boxTop + hha),
            Offset(edge, boxTop + hha),
            Offset(edge, boxTop),
          ], _rgba(_lockonRed, probAlpha));
        }
      }

      lk.lockOk += ((apart ? 0 : 40) - lk.lockOk) / 5;
      var td = lk.lockOk;
      if (td >= 3) {
        final ddd = (max(lk.d, 10.0) - 10) / (90.0 / 2) + 1;
        td = td / ddd * scale;
        final tlw = 8.0 * scale;
        final h = tlw / 2;
        _line(canvas, Offset(cx, r.top - h), Offset(cx, r.top - td), tlw, green);
        _line(canvas, Offset(r.left - h, cy), Offset(r.left - td, cy), tlw, green);
        _line(canvas, Offset(r.right + h, cy), Offset(r.right + td, cy), tlw, green);
        _line(canvas, Offset(cx, r.bottom + h), Offset(cx, r.bottom + td), tlw, green);
      }
    } else {
      final color = apart ? _rgba(_lockonRed, probAlpha) : green;
      if (firstOnRight) {
        lk.lxt += (r.left - lk.lxt) / 20;
        lk.lxf += (left - lk.lxf) / 20;
      } else {
        lk.lxt += (r.right - lk.lxt) / 20;
        lk.lxf += (right - lk.lxf) / 20;
      }
      final lxt = min(max(lk.lxt, r.left), r.right);
      _line(canvas, Offset(lxt, r.top), Offset(lk.lxf, top), lineW, color);
      _box(canvas, r, lineW, color);

      if (ww >= 80 * scale && (dRel < 32 || apart)) {
        final label = _text(' ${num + 1}', fontSize, color);
        label.paint(canvas, Offset(r.left, r.bottom - label.height));
        label.dispose();
      }
    }
  }

  // -- canvas helpers (raylib's) --

  TextPainter _text(String text, double size, Color color) => TextPainter(
        text: TextSpan(
          text: text,
          // the HUD's font: a canvas text has none from the theme
          style: TextStyle(
            fontFamily: topFont,
            fontFamilyFallback: topFontFallback,
            fontSize: size,
            color: color,
            fontWeight: FontWeight.w600,
            height: 1.0,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

  /// draw_rectangle_lines_ex: the lines inside the rect
  void _box(Canvas canvas, Rect r, double width, Color color) => canvas.drawRect(
      r.deflate(width / 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = color);

  void _line(Canvas canvas, Offset a, Offset b, double width, Color color) => canvas.drawLine(
      a,
      b,
      Paint()
        ..strokeWidth = width
        ..color = color);

  void _fill(Canvas canvas, List<Offset> points, Color color) =>
      canvas.drawPath(ui.Path()..addPolygon(points, true), Paint()..color = color);
}

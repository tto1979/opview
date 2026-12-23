// the app's theme, in the device's font: OpFont (assets/fonts, from TOP's openpilot by scripts/update_font.py)

import 'package:flutter/material.dart';

const topFont = 'OpFont';

/// for the rarer hanzi, as in road and place names (碇, 廍): only SemiBold has them. Then the phone's own fonts
const topFontFallback = ['OpFont SemiBold'];

ThemeData topTheme() => ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      scaffoldBackgroundColor: Colors.black,
      fontFamily: topFont,
      fontFamilyFallback: topFontFallback,
    );

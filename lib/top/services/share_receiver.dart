// TOP: text shared with topview from another app (Android's Share; Google Maps sends a place's name and its link),
// from ShareActivity / MainActivity over a method channel: the one topview was opened with, then the ones while it
// runs. Nothing on iOS (it would need a share extension): the channel isn't there.

import 'package:flutter/services.dart';

const shareChannel = MethodChannel('com.ct921.topview/share');

class ShareReceiver {
  final void Function(String text) onShare;
  final MethodChannel channel;

  ShareReceiver(this.onShare, {this.channel = shareChannel});

  Future<void> start() async {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'shared' && call.arguments is String) _deliver(call.arguments as String);
    });
    try {
      final text = await channel.invokeMethod<String>('initialShare');
      if (text != null) _deliver(text);
    } on MissingPluginException {
      // no share channel (iOS)
    } on PlatformException {
      // nothing shared
    }
  }

  void stop() => channel.setMethodCallHandler(null);

  void _deliver(String text) {
    final trimmed = text.trim();
    if (trimmed.isNotEmpty) onShare(trimmed);
  }
}

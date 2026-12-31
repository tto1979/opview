// how the TOP goes that the device gets ready while driving (next_watch.dart): one line at the bottom of the live view and of the pages.
// It stays until something new takes its place. A tap: gone, and the update's page

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/top/onroad/top_hud.dart';
import 'package:opview/top/services/next_watch.dart';

class UpdateBar extends StatelessWidget {
  final UpdateNews news;
  final VoidCallback onTap;
  final double scale; // 1: the pages'

  const UpdateBar({super.key, required this.news, required this.onTap, this.scale = 1});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = switch (news.kind) {
      News.ready => colors.primary,
      News.failed || News.space => colors.error,
      _ => colors.onSurface,
    };
    final icon = switch (news.kind) {
      News.ready => Icons.download_done,
      News.restarting => Icons.restart_alt,
      News.failed || News.space => Icons.error_outline,
      News.ask => Icons.help_outline,
      News.offline => Icons.wifi_off,
      _ => Icons.downloading,
    };
    final percent = news.percent;
    return Material(
      color: const Color(0xF0211F26),
      borderRadius: BorderRadius.circular(12 * scale),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Stack(children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 14 * scale, vertical: 11 * scale),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 22 * scale, color: color),
              SizedBox(width: 10 * scale),
              Flexible(
                child: Text(news.text,
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15 * scale, height: 1.25, color: colors.onSurface)),
              ),
              SizedBox(width: 6 * scale),
              Icon(Icons.chevron_right, size: 20 * scale, color: colors.onSurfaceVariant),
            ]),
          ),
          if (percent != null && news.underWay)
            Positioned(left: 0, right: 0, bottom: 0, child: LinearProgressIndicator(value: percent / 100, minHeight: 3 * scale)),
        ]),
      ),
    );
  }
}

/// over the live view: at the bottom, left of the icons and over what's said of the freeway. Not with an alert of openpilot's, which is there
class HudUpdateBar extends StatelessWidget {
  final UIState uiState;
  final NextWatch watch;
  final VoidCallback onTap;

  const HudUpdateBar({super.key, required this.uiState, required this.watch, required this.onTap});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([uiState, watch]),
        builder: (context, _) {
          final news = watch.news, connected = uiState.isConnected, live = connected && uiState.feed == Feed.live;
          // without the device only what stays true: how far it was isn't
          if (news == null || !connected && news.kind != News.ready || live && uiState.alertSize != 0) return const SizedBox.shrink();
          return LayoutBuilder(builder: (context, box) {
            // as TopHudLayer: 1080 px tall, the HUD inside the border
            final scale = box.maxHeight / 1080;
            final hud = Size(box.maxWidth / scale - 2 * uiBorderSize, 1080.0 - 2 * uiBorderSize);
            final lines = live ? uiState.top.shownFreeway().length : 0;
            final free = topFreewayRect(hud, lines);
            final bottom = lines == 0 ? hud.height - 30 : free.top - 16;
            return Stack(children: [
              Positioned(
                left: (free.left + uiBorderSize) * scale,
                width: free.width * scale,
                bottom: (1080 - uiBorderSize - bottom) * scale,
                child: MediaQuery.withNoTextScaling(child: Center(heightFactor: 1, child: UpdateBar(news: news, onTap: onTap, scale: scale * 2.8))),
              ),
            ]);
          });
        },
      );
}

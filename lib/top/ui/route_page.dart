// one drive: the preview video (qcamera, HLS) and its segments, with downloads
// TOP plays the whole drive as one playlist; dashy plays one segment at a time

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:opview/services/wake_lock_service.dart' as wake_lock;
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/services/downloader.dart';
import 'package:opview/top/ui/orientation.dart';

const _segmentSeconds = 60;
const _fileOrder = ['qcamera.ts', 'fcamera.hevc', 'ecamera.hevc', 'dcamera.hevc', 'qlog.zst', 'qlog', 'rlog.zst', 'rlog'];

/// "downloaded to ...", with a button to the Downloads folder: gone after 3 s if not tapped (Flutter keeps a snack
/// bar with an action until it is tapped, unless persist is false)
SnackBar downloadsSnackBar(String text) => SnackBar(
      content: Text(text),
      duration: const Duration(seconds: 3),
      persist: false,
      action: SnackBarAction(label: T.viewDownloads, onPressed: openDownloads),
    );

class RoutePage extends StatefulWidget {
  final DeviceApi api;
  final RouteInfo route;

  const RoutePage({super.key, required this.api, required this.route});

  @override
  State<RoutePage> createState() => _RoutePageState();
}

class _RoutePageState extends State<RoutePage> {
  VideoPlayerController? _controller;
  String? _playerError;
  Segment? _single; // dashy: the segment being played

  late final List<Segment> _playable = widget.route.segments.where((s) => s.playable).toList();

  // downloads, one at a time (the screen stays on while this page is open)
  final _downloader = FileDownloader();
  final _playerKey = GlobalKey();
  final _sideKey = GlobalKey();
  String? _downloadName; // the file being downloaded, null when none
  double? _downloadProgress; // 0..1, null while the size isn't known
  int _downloadIndex = 0;
  int _downloadCount = 0;

  @override
  void initState() {
    super.initState();
    wake_lock.setKeepScreenOn(this, true);
    _start();
  }

  @override
  void dispose() {
    _downloader.cancel();
    _controller?.removeListener(_onTick);
    _controller?.dispose();
    wake_lock.setKeepScreenOn(this, false);
    super.dispose();
  }

  /// Android's player sends the pairing code with each of the video's files, as a header. iOS's doesn't promise to: it's in their addresses
  final _codeInAddress = defaultTargetPlatform != TargetPlatform.android;

  Uri get _wholeDrive => widget.api.routeManifest(widget.route.route, codeInAddress: _codeInAddress);

  void _start() {
    if (_playable.isEmpty) return;
    if (widget.api.hasRouteApi) {
      _open(_wholeDrive);
    } else {
      _openSegment(_playable.first);
    }
  }

  void _openSegment(Segment s) {
    _single = s;
    _open(widget.api.fileManifest('${s.name}/qcamera.ts', codeInAddress: _codeInAddress));
  }

  Future<void> _open(Uri url, {Duration start = Duration.zero}) async {
    final old = _controller;
    old?.removeListener(_onTick);
    final c = VideoPlayerController.networkUrl(url, formatHint: VideoFormat.hls, httpHeaders: widget.api.codeHeader);
    setState(() {
      _controller = c;
      _playerError = null;
    });
    // the old player is still on screen until the next frame
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
    try {
      await c.initialize();
      if (!mounted || _controller != c) return;
      c.addListener(_onTick);
      if (start > Duration.zero) await c.seekTo(start);
      await c.play();
      if (mounted) setState(() {});
    } catch (e) {
      if (!mounted || _controller != c) return;
      setState(() => _playerError = widget.api.withoutCode('$e'));
      // the player doesn't say why: the device's code may have been reset
      try {
        if (!widget.api.needsPairing || await widget.api.pairingWorks()) return;
        await widget.api.forgetCode();
        if (mounted && _controller == c) setState(() => _playerError = T.downloadReason(401));
      } on ApiException {
        // away
      }
    }
  }

  void _onTick() {
    final c = _controller;
    if (c == null || !mounted) return;
    final v = c.value;
    // dashy: on to the next segment at the end of this one
    final single = _single;
    if (single != null && v.isInitialized && !v.isPlaying && v.duration > Duration.zero && v.position >= v.duration) {
      final next = _playable.indexOf(single) + 1;
      if (next > 0 && next < _playable.length) {
        _openSegment(_playable[next]);
        return;
      }
    }
    setState(() {});
  }

  Segment? get _currentSegment {
    if (_single != null) return _single;
    final c = _controller;
    if (c == null || !c.value.isInitialized || _playable.isEmpty) return null;
    final i = c.value.position.inSeconds ~/ _segmentSeconds;
    return _playable[i.clamp(0, _playable.length - 1).toInt()];
  }

  void _play(Segment s) {
    if (!s.playable) return;
    if (!widget.api.hasRouteApi) {
      _openSegment(s);
      return;
    }
    final c = _controller;
    final start = Duration(seconds: _playable.indexOf(s) * _segmentSeconds);
    if (c != null && c.value.isInitialized) {
      c.seekTo(start);
      c.play();
    } else {
      _open(_wholeDrive, start: start);
    }
  }

  /// [e], and a code that isn't the device's any more isn't kept
  String _why(ApiException e) {
    if (!e.unpaired) return T.loadFailed(e.message);
    unawaited(widget.api.forgetCode());
    return T.downloadReason(401);
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// TOP refuses downloads while driving: say so instead of a failed download
  Future<bool> _offroadOrSay() async {
    if (!FileDownloader.available) {
      _snack(T.downloadAndroid);
      return false;
    }
    if (!widget.api.needsPairing) return true;
    try {
      if (await widget.api.isOffroad()) return true;
      _snack(T.onroadNoDownload);
    } on ApiException catch (e) {
      _snack(_why(e));
    }
    return false;
  }

  void _snackWithDownloads(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(downloadsSnackBar(text));
  }

  /// downloads the files one after the other into Download/topview, then says where they are or why one failed
  Future<void> _startDownloads(List<(Segment, String)> files) async {
    if (!mounted) return; // left while the files were looked up
    if (_downloadName != null) {
      _snack(T.downloadBusy);
      return;
    }
    final saved = <String>[];
    String? failure;
    for (var i = 0; i < files.length; i++) {
      final (s, name) = files[i];
      final fileName = '${s.name}_$name';
      setState(() {
        _downloadName = fileName;
        _downloadProgress = null;
        _downloadIndex = i + 1;
        _downloadCount = files.length;
      });
      try {
        saved.add(await _downloader.fetch(widget.api.downloadUrl('${s.name}/$name'), fileName, headers: widget.api.codeHeader,
            onProgress: (got, total) {
          if (!mounted || total <= 0) return;
          final progress = got / total;
          // redraw at most every percent
          if (_downloadProgress == null || progress - _downloadProgress! >= 0.01 || got == total) {
            setState(() => _downloadProgress = progress);
          }
        }));
      } on DownloadException catch (e) {
        if (!e.cancelled) failure = _downloadError(e);
        if (e.status == 401) await widget.api.forgetCode();
        break;
      }
      if (!mounted) return;
    }
    if (!mounted) return;
    setState(() => _downloadName = null);
    if (failure != null) {
      _snackWithDownloads(files.length == 1 ? T.downloadFailed(failure) : T.downloadsFailed(files.length - saved.length, files.length, failure));
    } else if (saved.length == files.length) {
      final folder = saved.first.contains('/') ? saved.first.substring(0, saved.first.lastIndexOf('/')) : saved.first;
      _snackWithDownloads(saved.length == 1 ? T.downloaded(saved.first) : T.downloadedMany(saved.length, folder));
    }
  }

  static String _downloadError(DownloadException e) {
    if (e.status != null) return T.downloadReason(e.status!);
    if (e.timedOut) return T.downloadTimedOut;
    if (e.tooBig) return T.downloadTooBig;
    if (e.noRoom) return T.downloadNoRoom;
    return e.message;
  }

  Future<void> _downloadRlog(Segment s) async {
    if (!await _offroadOrSay()) return;
    final String? name;
    try {
      name = rlogOf(await widget.api.segmentFiles(s));
    } on ApiException catch (e) {
      _snack(_why(e));
      return;
    }
    if (name == null) {
      _snack(T.noRlog);
      return;
    }
    await _startDownloads([(s, name)]);
  }

  /// every segment's rlog, after showing how many files and how big
  Future<void> _downloadAllRlogs() async {
    if (!await _offroadOrSay()) return;
    final picked = <(Segment, String, int)>[];
    for (final s in widget.route.segments) {
      if (!mounted) return;
      try {
        final files = await widget.api.segmentFiles(s);
        final name = rlogOf(files);
        if (name != null) picked.add((s, name, files[name] ?? 0));
      } on ApiException {
        continue;
      }
    }
    if (picked.isEmpty) {
      _snack(T.noRlog);
      return;
    }
    if (!mounted) return;
    final total = picked.fold<int>(0, (sum, p) => sum + p.$3);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(T.allRlogsTitle),
        content: Text(T.rlogFiles(picked.length, formatBytes(total))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(T.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(T.download)),
        ],
      ),
    );
    if (ok != true) return;
    await _startDownloads([for (final (s, name, _) in picked) (s, name)]);
  }

  Future<void> _downloadSheet(Segment s) async {
    if (!await _offroadOrSay()) return;
    Map<String, int> files;
    try {
      files = await widget.api.segmentFiles(s);
    } on ApiException catch (e) {
      _snack(_why(e));
      return;
    }
    if (!mounted) return;
    final names = files.keys.toList()..sort(_compareFiles);
    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(title: Text('${T.download} · ${T.segment(s.index)}', style: Theme.of(context).textTheme.titleMedium)),
            for (final name in names)
              ListTile(
                leading: const Icon(Icons.download),
                title: Text(T.fileLabel(name)),
                subtitle: Text([name, formatBytes(files[name] ?? 0)].where((t) => t.isNotEmpty).join(' · ')),
                onTap: () => Navigator.pop(context, name),
              ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    await _startDownloads([(s, picked)]);
  }

  static int _compareFiles(String a, String b) {
    final ia = _fileOrder.indexOf(a);
    final ib = _fileOrder.indexOf(b);
    if (ia >= 0 && ib >= 0) return ia.compareTo(ib);
    if (ia >= 0) return -1;
    if (ib >= 0) return 1;
    return a.compareTo(b);
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.route;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 48,
        title: Text(r.start.isEmpty ? r.route : r.start),
        actions: [
          IconButton(icon: const Icon(Icons.folder_open), tooltip: T.viewDownloads, onPressed: openDownloads),
          TextButton.icon(onPressed: _downloadAllRlogs, icon: const Icon(Icons.download), label: Text(T.allRlogs)),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: _body(isPortrait(context)),
      ),
    );
  }

  /// the video beside the segments, or (upright, orientation.dart) above them; the same elements either way (global
  /// keys), so turning the phone keeps the list where it was
  Widget _body(bool portrait) {
    final player = KeyedSubtree(key: _playerKey, child: _player());
    final side = Column(
      key: _sideKey,
      children: [
        if (_downloadName != null) _downloadPanel(),
        Expanded(child: _segmentList()),
      ],
    );
    if (portrait) {
      return Column(
        children: [
          Expanded(flex: 2, child: player),
          const Divider(height: 1),
          Expanded(flex: 3, child: side),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: player),
        const VerticalDivider(width: 1),
        SizedBox(width: 320, child: side),
      ],
    );
  }

  Widget _player() {
    final c = _controller;
    Widget body;
    if (_playable.isEmpty) {
      body = _message(T.notPlayable);
    } else if (_playerError != null) {
      body = _message(T.loadFailed(_playerError!));
    } else if (c == null || !c.value.isInitialized) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      body = Column(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: () => c.value.isPlaying ? c.pause() : c.play(),
              child: Center(
                child: AspectRatio(
                  aspectRatio: c.value.aspectRatio,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      VideoPlayer(c),
                      if (c.value.isBuffering) const Center(child: CircularProgressIndicator()),
                    ],
                  ),
                ),
              ),
            ),
          ),
          VideoProgressIndicator(c, allowScrubbing: true, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6)),
          Row(
            children: [
              IconButton(
                icon: Icon(c.value.isPlaying ? Icons.pause : Icons.play_arrow),
                onPressed: () => c.value.isPlaying ? c.pause() : c.play(),
              ),
              Text('${_clock(c.value.position)} / ${_clock(c.value.duration)}'),
            ],
          ),
        ],
      );
    }
    return ColoredBox(color: Colors.black, child: body);
  }

  Widget _message(String text) => Center(
        child: Padding(padding: const EdgeInsets.all(24), child: Text(text, textAlign: TextAlign.center)),
      );

  /// what's downloading, how far, and a cancel button
  Widget _downloadPanel() {
    final theme = Theme.of(context);
    final percent = _downloadProgress == null ? '' : ' ${(_downloadProgress! * 100).round()}%';
    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${T.downloadingFile}${_downloadCount > 1 ? ' $_downloadIndex/$_downloadCount' : ''}$percent',
                    style: theme.textTheme.labelLarge,
                  ),
                ),
                TextButton(onPressed: _downloader.cancel, child: Text(T.cancel)),
              ],
            ),
            Text(_downloadName ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
            const SizedBox(height: 6),
            LinearProgressIndicator(value: _downloadProgress),
          ],
        ),
      ),
    );
  }

  Widget _segmentList() {
    final current = _currentSegment;
    return ListView.builder(
      itemCount: widget.route.segments.length,
      itemBuilder: (context, i) {
        final s = widget.route.segments[i];
        return ListTile(
          dense: true,
          selected: identical(s, current),
          leading: Icon(s.playable ? Icons.play_arrow : Icons.videocam_off_outlined, size: 20),
          title: Text(T.segment(s.index)),
          subtitle: s.size > 0 ? Text(formatBytes(s.size)) : null,
          onTap: s.playable ? () => _play(s) : null,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // rlog in one tap (TOP knows the files already, dashy lists them on tap)
              if (s.files == null || rlogOf(s.files!) != null)
                Tooltip(
                  message: T.downloadRlog,
                  child: TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: () => _downloadRlog(s),
                    child: const Text('rlog'),
                  ),
                ),
              IconButton(
                icon: const Icon(Icons.download),
                tooltip: T.download,
                onPressed: () => _downloadSheet(s),
              ),
            ],
          ),
        );
      },
    );
  }

  static String _clock(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }
}

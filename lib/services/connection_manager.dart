// connection manager — the orchestrator
// discover → connect → parse → apply to UIState
//
// one class ties it all together:
//   1. discover comma device via mDNS, and by its address on the phone's networks
//   2. connect WebRTC (video + data channel)
//   3. parse incoming telemetry via adapter
//   4. dispatch to UIState
//   5. reconnect on failure

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/discovery.dart';
import 'package:opview/services/transport.dart';
import 'package:opview/services/adapter.dart';
import 'package:opview/services/impl/combined_discovery.dart';
import 'package:opview/services/impl/mdns_discovery.dart';
import 'package:opview/services/impl/subnet_scan_discovery.dart';
import 'package:opview/services/impl/webrtc_transport.dart';
import 'package:opview/services/impl/cereal_adapter.dart';
import 'package:opview/services/wake_lock_service.dart' as wake_lock;
import 'package:opview/system/webrtc/webrtcd_api.dart' show StreamRefused;
import 'package:opview/top/api/device_api.dart' show PairingStore, pairingKey;
import 'package:opview/top/api/device_identity.dart' show isLocalHost;
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/top_live.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

// retry config
const _retryDelay = Duration(seconds: 2);

// delay before re-discovery after all retries exhausted
const _rediscoverDelay = Duration(seconds: 15);

// the screen stays on with something to see, and for this long without: the car off, or no device (it may be starting)
const _screenOnParked = 30; // s
const _screenOnSearching = 180; // s

// behind another app for the reminders, and nothing comes that they are made from: the car off, or the phone taken along
const _backgroundIdle = 180; // s

// TOP's last message to a live view it ends for the pairing code (webrtcd.py's drop_unpaired)
const _pairingEnd = '{"type": "disconnect", "data": "pairing code required"';

// webrtcd's last message to a live view that another one takes the place of (handle_get_stream)
const _replacedEnd = '{"type": "disconnect", "data": "Another device has connected';

// TOP's answer to a camera switch, with the other camera's first picture (opview_api/stream.py's CAMERA_SWITCHED)
const _cameraSwitched = '{"type": "livestreamCamera"';

// for that answer: without it, a new connection with that camera
const _switchTime = Duration(seconds: 3);

// for an interrupted connection to come back by itself (the phone's WiFi gone for a moment): a new one takes as long
const _graceTime = Duration(seconds: 5);

// SharedPreferences key for cached host
const _cachedHostKey = 'last_known_host';

// camera switching thresholds (augmented_road_view.py:29-30)
const wideCamMaxSpeed = 10.0;  // m/s — switch to wide below this
const roadCamMinSpeed = 15.0;  // m/s — switch to road above this

class ConnectionManager {
  final UIState _uiState;
  final Discovery _discovery;
  final Transport _transport;
  final TelemetryAdapter _adapter;
  final TopLive _topLive; // TOP device: TOP's HUD

  dynamic get videoRenderer => _transport.videoRenderer;

  /// the device's address for the drives & settings pages, also while the live view isn't connected
  String? get knownHost => _host ?? _knownHost;

  /// the live view needs the device's pairing code (its OpviewStreamPairing), and there's none here or it isn't the
  /// device's any more. Or it's a device that says it's the one this phone was paired with, and didn't prove it (device_identity.dart):
  /// ask for it, then paired(). Once until the next reconnect(), however often it's tried again
  void Function(String host)? onPairingNeeded;

  /// connected to one that isn't a TOP device (dragonpilot's): it asks for no code, and could be anyone's
  void Function(String host)? onNoPairing;

  /// a TOP device answers, with the car off (host, its TOP's version). Often: with every look at it
  set onParked(void Function(String host, String version)? told) => _topLive.onParked = told;

  /// behind another app (background) with nothing to stay connected for any more
  void Function()? onBackgroundIdle;

  /// address typed in on the drives & settings pages: also used by the live view from now on
  void setManualHost(String host) {
    _knownHost = host;
    _saveCachedHost(host);
  }

  ConnectionManager(
    this._uiState, {
    Discovery? discovery,
    Transport? transport,
    TelemetryAdapter? adapter,
    TopLive? topLive,
    Stream<List<ConnectivityResult>>? connectivity,
  })  : _discovery = discovery ?? CombinedDiscovery([MdnsDiscovery(), SubnetScanDiscovery()]),
        _transport = transport ?? WebRTCTransport(),
        _adapter = adapter ?? CerealAdapter(),
        _topLive = topLive ?? TopLive(_uiState),
        _connectivity = connectivity ?? Connectivity().onConnectivityChanged;

  String? _host;
  String? _knownHost; // last host seen (cached, found or typed in), for the drives & settings pages
  StreamSubscription? _deviceSub;
  StreamSubscription? _dataSub;
  StreamSubscription? _stateSub;
  Timer? _retryTimer;
  final Stream<List<ConnectivityResult>> _connectivity;
  StreamSubscription? _connectivitySub;
  bool _hadWifi = false;
  bool _connecting = false;
  bool _paused = false;
  bool _discovering = false;   // guard against duplicate _startDiscovery() (start() + connectivity race)
  bool _reconnecting = false;  // guard against re-entrant _scheduleReconnect
  int _connectEpoch = 0;       // invalidate stale in-flight connects
  int _retryCount = 0;
  static const _maxRetries = 3;
  bool _pairingAsked = false; // its button is there
  bool _pairingTold = false; // and onPairingNeeded was
  String? _codeless; // the host that's tried again now and then until there's a code for it: any other that has one goes first
  Timer? _watchTimer; // every second while the live view is open
  int _idle = 0; // s without anything to see
  bool _background = false;
  bool _pictured = true; // the device sends its pictures on this connection (_askPicture)
  bool _screenOn = true;
  String _streamType = 'road';
  String? _switchingTo; // the camera asked for on this connection
  Timer? _switchTimer;
  Timer? _graceTimer;

  /// update status line shown on the connecting overlay
  void _setStatus(String msg) {
    final now = DateTime.now();
    final ts = '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}';
    debugPrint('[opview] $msg');
    _uiState.addConnectionStatus('[$ts] $msg');
    if (!_uiState.isConnected) _uiState.notifyNow();
  }

  /// start discovery + auto-connect + network monitoring
  /// tries cached host first for fast reconnect, mDNS in parallel as fallback
  void start() async {
    _startWatch();
    _listenConnectivity();

    final epoch = _connectEpoch;
    final cachedHost = await _loadCachedHost();
    final reachable = cachedHost != null && await _isOnSameSubnet(cachedHost);
    if (_paused || epoch != _connectEpoch) return; // paused or started again meanwhile
    if (reachable) {
      _setStatus('trying cached host $cachedHost');
      _host = cachedHost;
      _knownHost = cachedHost;
      _startDiscovery(); // mDNS in parallel as fallback
      _connect();
    } else {
      if (cachedHost != null) {
        _setStatus('cached host $cachedHost on different subnet, skipping');
      }
      _setStatus('searching for comma device…');
      _startDiscovery();
      _lookAgain();
    }
  }

  /// monitor WiFi state — restart discovery when WiFi connects
  void _listenConnectivity() {
    _connectivitySub?.cancel();
    _connectivitySub = _connectivity.listen((result) {
      final hasWifi = result.contains(ConnectivityResult.wifi);
      if (hasWifi && !_hadWifi) {
        _setStatus('WiFi connected, searching…');
        _hadWifi = true;
        if (_host == null && !_paused) {
          _startDiscovery();
        }
      } else if (!hasWifi && _hadWifi) {
        _hadWifi = false;
      }
    });
  }

  /// not behind another app: the phone may be on another network by then (taken along), where nobody asked for a scan
  Future<void> _startDiscovery() async {
    if (_discovering || _background) return; // already searching — avoid duplicate mDNS sessions
    _discovering = true;
    _deviceSub?.cancel();
    _deviceSub = _discovery.devices.listen(_onDeviceFound);
    await _discovery.start();
  }

  void _stopDiscovery() {
    if (!_discovering) return;
    _discovering = false;
    _discovery.stop();
  }

  /// first device found → connect (or update host if cached attempt is still in-flight)
  void _onDeviceFound(DiscoveredDevice device) {
    if (_background || !isLocalHost(device.host)) return; // found just as the app was left
    if (_codeless != null) {
      if (device.host != _codeless) _insteadOfCodeless(device);
      return;
    }
    _knownHost = device.host;
    if (_uiState.isConnected) return; // already connected via cached host
    _host = device.host;
    _setStatus('found ${device.displayName} at ${device.host}');
    _stopDiscovery();
    if (!_connecting) _connect();
  }

  /// the one connected to has no code here, another was found meanwhile: that one, if it does. The first to answer may be anyone's
  Future<void> _insteadOfCodeless(DiscoveredDevice device) async {
    final epoch = _connectEpoch;
    if (!await _topLive.isPaired(device.host)) return;
    // the one without may just be tried again
    if (_codeless == null || _paused || _background || _connecting || epoch != _connectEpoch) return;
    _codeless = null;
    _host = _knownHost = device.host;
    _setStatus('found ${device.displayName} at ${device.host}');
    _stopDiscovery();
    _connect();
  }

  Future<void> _connect() async {
    final host = _host; // mDNS may find another one meanwhile
    if (_connecting || host == null || _paused || _uiState.watchedElsewhere) return;
    _connecting = true;
    _reconnecting = false;
    _retryTimer?.cancel();
    final epoch = ++_connectEpoch;

    // cancel stale listeners before attempting new connection
    _stateSub?.cancel();
    _stateSub = null;

    try {
      // TOP device: its HUD settings, and the TOP messages in the stream request
      await _topLive.check(host);
      if (epoch != _connectEpoch) return;
      final device = pairingKey(_topLive.dongleId, host);
      if (_uiState.top.isTop) _setStatus('TOP device, TOP HUD');
      // also when it isn't asked for: turned on meanwhile, the device ends the live views that came without it
      final kept = _topLive.kept;
      if (kept.unproven || kept.code == null && _topLive.streamPairing) {
        _needPairing(host);
        return;
      }
      _setStatus('connecting to $host (camera: $_streamType)');
      try {
        await _transport.connect(_topLive.address, camera: _streamType, token: kept.code);
      } on StreamRefused catch (e) {
        // it isn't the device's any more: not sent again and again
        if (e.unpaired && kept.code != null) await PairingStore.clear(device);
        rethrow;
      }
      if (epoch != _connectEpoch) return; // superseded by newer connect
      _retryCount = 0;
      _pairingAsked = _pairingTold = false;
      _codeless = null;
      _pictured = true;
      _listenData();
      _listenState();
      _setConnected(true);
      _topLive.start(host);
      _stopDiscovery(); // connected — stop any parallel mDNS
      _host = _knownHost = host;
      _saveCachedHost(host);
      _setStatus('connected');
      if (!_uiState.top.isTop) onNoPairing?.call(host);
    } catch (e) {
      if (epoch != _connectEpoch) return; // superseded, don't reconnect
      // needing the code came with /api/init: without it (turned on just now) it's tried again as any other failure
      if (e is StreamRefused && _topLive.streamPairing) {
        if (e.unpaired) {
          _needPairing(host);
        } else {
          // the code kept may well be right: not forgotten, and nothing asked for
          _setStatus(T.pairingLocked(e.retryAfter));
          _connectAfter(Duration(seconds: e.retryAfter.clamp(1, 3600)));
        }
        return;
      }
      _setStatus('connection failed: $e');
      _scheduleReconnect();
    } finally {
      if (epoch == _connectEpoch) _connecting = false;
    }
  }

  /// see onPairingNeeded. Tried again now and then: it may be turned off on the device
  void _needPairing(String host) {
    // one that isn't what it says: the real one may be found by the next time, and nothing has to be asked
    final wait = _topLive.kept.unproven && _codeless != host;
    _pairingAsked = true; // before the status: the view is drawn with it
    _codeless = host;
    _setStatus(_topLive.kept.unproven ? T.unprovenDevice : (_topLive.kept.toConfirm != null ? T.confirmLive : T.livePairing));
    _connectAfter(_rediscoverDelay);
    _startDiscovery(); // it needn't be the only one
    if (wait || _pairingTold) return;
    _pairingTold = true;
    onPairingNeeded?.call(host);
  }

  /// waiting for the code since onPairingNeeded: the view has a button for it, not another dialog while driving
  bool get pairingNeeded => _pairingAsked && !_uiState.isConnected;

  /// the device's pairing code was entered (PairingStore has it)
  void paired() {
    if (_paused || _host == null) return;
    _teardown();
    _setConnected(false);
    _retryCount = 0;
    _pairingAsked = _pairingTold = false;
    _codeless = null;
    _connect();
  }

  /// not a failure of the connection: the same device again later
  void _connectAfter(Duration delay) {
    _retryTimer?.cancel();
    _cancelWaits();
    _transport.close();
    _setConnected(false);
    _retryCount = 0;
    _retryTimer = Timer(delay, _connect);
  }

  /// listen to data channel → adapter → UIState
  void _listenData() {
    _dataSub?.cancel();
    _dataSub = _transport.dataStream.listen((chunk) {
      if (chunk.startsWith(_pairingEnd)) {
        // the device ends this one: the code is needed from now on, or is another one. Not waiting for the connection
        // to be seen lost: again, with the code or asking for it
        _connectAfter(const Duration(seconds: 1));
        return;
      }
      if (chunk.startsWith(_replacedEnd)) {
        _standDown();
        return;
      }
      if (chunk.startsWith(_cameraSwitched)) {
        _onCameraSwitched(chunk);
        return;
      }
      _adapter.apply(_uiState, chunk);
      _askPicture(); // connected again behind another app: the data channel's open now
      _switchStreamIfNeeded();
    });
  }

  /// another phone's live view took this one's place. Not taken back: both phones did, from each other, every few seconds.
  /// With reconnect() only (the button for it, or the app opened again)
  void _standDown() {
    _teardown();
    _uiState.watchedElsewhere = true;
    _setConnected(false);
    _setStatus(T.watchedElsewhere);
  }

  /// switch camera based on experimental mode + speed hysteresis
  /// (augmented_road_view.py:122-136)
  void _switchStreamIfNeeded() {
    if (!_uiState.stateReceived || !_pictured) return; // it changes with a picture of the other camera
    String target;
    if (_uiState.experimentalMode) {
      final vEgo = _uiState.vEgo;
      if (vEgo < wideCamMaxSpeed) {
        target = 'wideRoad';
      } else if (vEgo > roadCamMinSpeed) {
        target = 'road';
      } else {
        // hysteresis zone — keep current
        return;
      }
    } else {
      target = 'road';
    }
    if (target == _streamType || _switchingTo != null) return;
    final request = {'type': 'livestreamCameraSwitch', 'data': {'camera': target}};
    if (_topLive.cameraSwitch && _transport.send(jsonEncode(request))) {
      // on this connection: the picture stays, until the other camera's comes with the answer (_onCameraSwitched)
      _switchingTo = target;
      _waitForSwitch();
      return;
    }
    _reconnectFor(target);
  }

  void _waitForSwitch() {
    final target = _switchingTo;
    _switchTimer?.cancel();
    _switchTimer = target == null || !_pictured ? null : Timer(_switchTime, () => _reconnectFor(target));
  }

  /// the pictures are the other camera's from now on, and the lanes are drawn for it
  void _onCameraSwitched(String chunk) {
    Object? camera;
    try {
      final data = (jsonDecode(chunk) as Map<String, dynamic>)['data'];
      camera = data is Map ? data['camera'] : null;
    } on FormatException {
      return;
    }
    if (camera is! String || camera != _switchingTo) return;
    _cancelSwitch();
    _streamType = camera;
    _uiState.streamType = camera;
    _setStatus('camera switch → $camera');
  }

  void _cancelSwitch() {
    _switchTimer?.cancel();
    _switchTimer = null;
    _switchingTo = null;
  }

  /// what's waited for on a connection that ends
  void _cancelWaits() {
    _cancelSwitch();
    _graceTimer?.cancel();
    _graceTimer = null;
  }

  /// the other camera by a new connection: devices that don't change it on this one
  void _reconnectFor(String target) {
    _streamType = target;
    _uiState.streamType = target;
    _setStatus('camera switch → $_streamType, reconnecting');
    // immediate reconnect — no retry counting
    _teardown();
    _retryCount = 0;
    _connect();
  }

  /// listen for connection state → reconnect on failure
  void _listenState() {
    _stateSub?.cancel();
    _stateSub = _transport.stateStream.listen((state) {
      switch (state) {
        case TransportState.connected:
          _graceTimer?.cancel();
          _graceTimer = null;
        case TransportState.disconnected:
          _graceTimer ??= Timer(_graceTime, _connectionLost);
        case TransportState.failed:
          _connectionLost();
        case TransportState.connecting:
          break;
      }
    });
  }

  void _connectionLost() {
    _setStatus('connection lost');
    _scheduleReconnect();
  }

  /// update connection state
  void _setConnected(bool connected) {
    if (connected) _uiState.startFeed();
    if (_uiState.isConnected == connected) return;
    _uiState.isConnected = connected;
    _uiState.notifyNow();
  }

  void _startWatch() {
    _idle = 0;
    _keepScreenOn(true);
    _watchTimer ??= Timer.periodic(const Duration(seconds: 1), (_) => _watch());
  }

  void _stopWatch() {
    _watchTimer?.cancel();
    _watchTimer = null;
    _keepScreenOn(false);
  }

  /// the device's data stopped while connected (nothing comes that would redraw the screen), and the screen wake lock:
  /// with the car off it stayed on until the phone's battery was empty
  void _watch() {
    if (_uiState.isConnected && _uiState.updateFeed()) _uiState.notifyNow();
    final live = _uiState.isConnected && _uiState.feed == Feed.live;
    final parked = _uiState.isConnected && _uiState.feed == Feed.parked;
    _idle = live ? 0 : _idle + 1;
    if (_background) {
      if (_idle >= _backgroundIdle || _uiState.watchedElsewhere) onBackgroundIdle?.call();
      return;
    }
    final on = _idle < (parked ? _screenOnParked : _screenOnSearching);
    if (on != _screenOn) _keepScreenOn(on);
  }

  void _keepScreenOn(bool on) {
    _screenOn = on;
    wake_lock.setKeepScreenOn(this, on);
  }

  /// cancel all timers and subscriptions (but keep _host and _deviceSub)
  void _teardown() {
    _connectEpoch++;  // invalidate any in-flight _transport.connect()
    _retryTimer?.cancel();
    _cancelWaits();
    _topLive.stop();
    _dataSub?.cancel();
    _stateSub?.cancel();
    _stateSub = null;
    _adapter.reset();
    _connecting = false;
    _reconnecting = false;
    _transport.close();  // close current connection immediately
  }

  /// exponential backoff reconnect, fall back to re-discovery after max retries
  void _scheduleReconnect() {
    // prevent re-entrant calls (state listener + catch block firing together)
    if (_reconnecting || _paused) return;
    _reconnecting = true;

    _retryTimer?.cancel();
    _cancelWaits();
    _topLive.stop();
    _dataSub?.cancel();
    _stateSub?.cancel();
    _stateSub = null;
    _adapter.reset();
    _transport.close();  // free server-side session
    _setConnected(false);

    _retryCount++;

    if (_retryCount > _maxRetries) {
      // give up on this host, wait then re-discover
      _setStatus('$_maxRetries retries failed, re-discovering in ${_rediscoverDelay.inSeconds}s');
      _host = null;
      _codeless = null;
      _retryCount = 0;
      _lookAgain();
      return;
    }

    _setStatus('retry $_retryCount/$_maxRetries in ${_retryDelay.inSeconds}s');
    _retryTimer = Timer(_retryDelay, () {
      _reconnecting = false;
      _connect();
    });
  }

  /// no device to connect to: look for it again in a while, and at the last address: a device that took longer to start than
  /// the retries was never found where mDNS doesn't work (a phone's hotspot). Behind another app at the last address only
  void _lookAgain() {
    _retryTimer?.cancel();
    _retryTimer = Timer(_rediscoverDelay, () async {
      _reconnecting = false;
      if (_paused || _host != null) return; // found by mDNS meanwhile
      _startDiscovery();
      final epoch = _connectEpoch;
      final host = _knownHost ?? await _loadCachedHost();
      final reachable = host != null && await _isOnSameSubnet(host);
      if (_paused || _host != null || epoch != _connectEpoch) return;
      if (!reachable) {
        _lookAgain();
        return;
      }
      _host = _knownHost = host;
      _connect();
    });
  }

  /// the app is behind another one and stays connected (for the reminders' sound), without the picture, and with this device
  /// only: no other is looked for. False: it's back
  void setBackground(bool on) {
    if (on == _background) return;
    _background = on;
    _idle = 0;
    if (on) _stopDiscovery();
    _transport.showVideo(!on);
    _askPicture();
    if (!on && _watchTimer != null) _keepScreenOn(true);
  }

  /// the device's pictures only while they're looked at: behind another app, connected for the reminders, it went on encoding
  /// and sending them, about 30 % of one of its cores
  void _askPicture() {
    final wanted = !_background;
    if (wanted == _pictured || !_topLive.livePicture || !_uiState.isConnected) return;
    final ask = {'type': 'livestreamPicture', 'data': {'enabled': wanted}};
    if (!_transport.send(jsonEncode(ask))) return; // with the next message
    _pictured = wanted;
    _waitForSwitch(); // a camera asked for comes with its first picture: when they're back
  }

  /// stop all activity — call when app goes to background
  void pause() {
    if (_paused) return;
    _paused = true;
    _setStatus('paused');
    _teardown();
    setBackground(false); // the picture comes with the next connection
    _stopDiscovery(); // nothing's looked for with nobody there
    _setConnected(false); // what's on the screen is old when it's back
    _stopWatch();
  }

  /// tear down current connection and re-discover
  /// tries cached host first, mDNS in parallel (handles IP changes)
  void reconnect() {
    _paused = false;
    _uiState.watchedElsewhere = false;
    _setStatus('reconnecting…');
    _teardown();
    setBackground(false);
    _setConnected(false);
    _retryCount = 0;
    _pairingAsked = _pairingTold = false;
    _host = null;
    _codeless = null;
    start();
  }

  Future<String?> _loadCachedHost() async {
    final prefs = await SharedPreferences.getInstance();
    final host = prefs.getString(_cachedHostKey);
    return host != null && isLocalHost(host) ? host : null; // typed in before that was looked at
  }

  void _saveCachedHost(String host) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cachedHostKey, host);
  }

  /// check if a host IP is on the same /24 subnet as any local interface
  /// catches network switches (e.g. home wifi → hotspot, even within 192.168.x.x)
  Future<bool> _isOnSameSubnet(String host) async {
    try {
      final hostAddr = InternetAddress.tryParse(host);
      if (hostAddr == null) return true; // hostname, not IP — let it try

      final hostBytes = hostAddr.rawAddress;
      if (hostBytes.length != 4) return true; // IPv6 — skip check

      final interfaces = await NetworkInterface.list();
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (addr.type != InternetAddressType.IPv4) continue;
          final localBytes = addr.rawAddress;
          // /24 match: same first three octets
          if (localBytes[0] == hostBytes[0] &&
              localBytes[1] == hostBytes[1] &&
              localBytes[2] == hostBytes[2]) {
            return true;
          }
        }
      }
      return false;
    } catch (e) {
      debugPrint('[opview] subnet check failed: $e');
      return true; // fail open — let it try
    }
  }

  Future<void> dispose() async {
    _paused = true; // nothing new from what's still under way
    _stopWatch();
    _retryTimer?.cancel();
    _connectivitySub?.cancel();
    _teardown();
    _deviceSub?.cancel();
    _discovery.dispose();
    _topLive.dispose();
    await _transport.dispose();
  }
}

<p align="center">
  <img src="assets/logo.png" width="128" alt="opview">
</p>

# opview

**English** | [繁體中文](README_zh-TW.md)

A clone of [openpilot](https://github.com/commaai/openpilot)'s stock onroad UI, built in Flutter for iOS and Android.
No 3D library needed. All projection is pure 3x3 matrix math in Dart.

<p align="center">
  <a href="https://youtube.com/shorts/r0O_RzXd_0k">
    <img src="https://img.youtube.com/vi/r0O_RzXd_0k/maxresdefault.jpg" width="600" alt="opview demo">
  </a>
</p>

## Usage

1. Connect your phone to the **same WiFi network** as your comma device
2. Install and open opview
3. Once the device is onroad, you'll see the live road camera with the full openpilot HUD overlay

**Requirements:**
- [openpilot](https://github.com/commaai/openpilot) with webrtcd enabled (see below), or [dragonpilot](https://github.com/dragonpilot-community/dragonpilot) 0.10.3+
- Phone and comma device on the same local network
- The comma device's `webrtcd` service must be reachable on port 5001 (default on stock openpilot)

**Enabling webrtcd on stock openpilot:**

In `selfdrive/manager/process_config.py`, find the `webrtcd` and `stream_encoderd` entries and change their condition from `notcar` to `or_(notcar, only_onroad)`:
```python
PythonProcess("webrtcd", "system.webrtc.webrtcd", or_(notcar, only_onroad)),
NativeProcess("stream_encoderd", "system/loggerd", ["./encoderd", "--stream"], or_(notcar, only_onroad)),
```

**Fixing audio device error (ALSA "Device unavailable"):**

If you see a `500` error when connecting with a traceback mentioning `pa_linux_alsa.c` and `OSError: [Errno -9985] Device unavailable`, webrtcd is failing to open an audio input device. To fix this, in `system/webrtc/webrtcd.py`, wrap the audio stream initialization in a try/except:
```python
# around line 144, change:
builder.add_audio_stream(AudioInputStreamTrack() if not debug_mode else AudioStreamTrack())

# to:
try:
    builder.add_audio_stream(AudioInputStreamTrack() if not debug_mode else AudioStreamTrack())
except OSError:
    pass
```

## TOP: drives & settings

TOP's build is the **topview** app (`com.ct921.topview`), it installs next to the original opview.

With [TOP](https://github.com/ct921/openpilot) (main-0.11.1 and later) the app also shows drives, downloads videos and changes settings:

1. Turn on "Enable opview" in the TOP settings (works while parked too)
2. Tap "Drives & settings" at the top right (always shown while not connected, a tap on the screen away while driving)
3. Enter the pairing code once: the 6 digits at the end of the "Enable opview" description (C4: the opview pairing code card)

- **Drives**: in the phone's time zone; the preview video (whole drive), downloads of each segment's videos and logs to the phone's Download/topview, as long as 1 GB stays free on it (not on the iPhone yet). Not while driving.
- **Live view**: TOP devices get TOP's HUD: speed limit sign (offset, upcoming limit, speed limit assist arrows), V-TSC / M-TSC, personality icon, acceleration personality, turn signals and blind spot, brake lights, road name, ALKA border, lead distance and speed, lock-on boxes, with the device's units and display settings. With the car off, or no driving data for 3 s, the view says so instead of staying at the last speed; 30 s after the car is off the phone's screen may turn off again.
- **Pairing code for the live view**: with "Pairing Code for the opview Live View" on (the device's TOP settings, on by default from main-1.0.0.1 on; it can be turned off on the device only) the live view needs it too; a phone that isn't paired yet asks for it, and has a button for it at the top right after that. After too many wrong codes the device takes none for a while, and the app says how long.
- **Your own device only**: once paired, topview keeps the device's key and has it prove that it's the same one before it's sent the pairing code; another device on the network that poses as yours doesn't get it. A device paired before its key was kept here is to be confirmed once (the code is filled in, OK is enough), it isn't sent the code by itself; an older TOP without a key once at each address (the last 4 are kept), and one whose key proves nothing from here (behind a router that changes addresses) whenever topview is opened. "It may not be your device" is expected after the code was reset on the device or an older TOP was installed: enter the code it shows now. Otherwise cancel. Only addresses on the phone's own network are used, never the internet. Nothing is encrypted: use your own Wi-Fi or hotspot. The code and the key are kept on this phone alone: in no backup, nor copied to a new phone (on an iPhone they're in the keychain), which is paired anew. With a device that has no pairing (dragonpilot) the live view says so once.
- **Buttons on the live view** (TOP): the icon at the top right switches experimental mode, the one at the bottom right the driving personality (following distance), the gauge left of it the acceleration personality (sport, normal, eco in turn; not there with it off, "Stock" in the settings), in step with the device and the wheel's buttons. Where a viaduct is over the road, "Elevated / Surface" shows above the latter: the lit one is what the map uses now (white: its own, green: the driver's choice), both are framed when it can't tell; a tap on the other takes that road's limit, until the car leaves it (needs a TOP version with it). The first tap asks for the pairing code.
- **Stop-and-go reminders**: from 3 seconds on, how long the car has been standing, under its speed. While it waits: "Car ahead moved" when it does, "Green light?" when the way ahead opens up (the model stops ending its path there: it would go 18 km/h or more in 6 seconds, or over 30 m), with a sound from the phone's speaker (Android). Not while openpilot drives, with a foot on the gas, or in park or reverse. The car ahead counts when it stands within 8 m; the light is told once at each stop. Only an aid: check the light and the traffic yourself before you go. Turned on and off at the end of the settings, kept on this phone.
- **Behind other apps** (Android, off by default): topview stays connected with another app in front (Google Maps) or the screen off, and the reminders, the freeway's too, are still heard; a notification says so. With topview's notifications turned off on the phone it doesn't run, and the settings say so. Uses more battery. A lost connection is made again with the same device only, nothing is searched for. It ends by itself 3 minutes after the car is off or its data stops, or with "Stop" in the notification, until topview is opened again.
- **Settings**: the device's language (its own; comma 3/3X/4, with the car off, on a TOP that has it), the TOP panel, car model, common openpilot toggles, personalities, speed limit, OSM offline maps (country/state, download, delete; main-0.11.2). Translated to the phone's language; settings that can't be changed right now say why. In the device's order: sorted by what they're for from TOP main-1.0.0.1 on, by the device's panels before.
- **Software update** (from TOP `main-1.0.0.1`): with the car off, a newer TOP is asked about once the device is found: update now, later (asked again when the app is next opened) or skip that one. The device downloads it by itself and restarts with it; a car started meanwhile, or a failed download, leaves the version it has. **Once the device has its new TOP, the topview that goes with it is offered.** "Software update" in the menu and at the end of the settings looks for one at any time. A release built again is asked about too; new commits of a development branch are only listed there
- **Navigation** (TOP versions with it): navigation on/off, the destination from a Google / Apple Maps link or coordinates (searching by name needs a Mapbox token on the device), favorites and recent places, the Mapbox token (without comma prime), the offline map's status; works while driving. With a route, the live view shows the next turn, its distance and road, and the time and distance left at the top right (the route map isn't sent to the phone).
- **Speed cameras in Taiwan** (from TOP `main-1.0.0.1`, with Taiwan's maps picked): the speed limit sign comes with a fixed speed camera ahead, about a minute before it, with its limit and the distance counted down, and goes when it's passed. In an average speed zone (區間測速) the sign stays to the end, with your average so far and what's left of it counted down. In New Taipei and Taichung the places where the police often put a mobile camera too, as "MOBILE CAM": there may be none when you pass ("Mobile Speed Cameras" in the settings turns them off). Where the limit there isn't known, the sign has the road's (`---` without that either). With "Speed Limit Sign" on always, the road's limit is there between the cameras: with one ahead the sign has the camera's till it's passed, and in a zone it stays the road's, the zone's other limit is with the average ("66/70"). While the assist asks to be confirmed the road's sign blinks, and a camera's other limit is in its box ("CAMERA 60"). With TOP `main-1.0.0.1` use a topview of the same time: one built from `main` on 2026-12-25 or 26 may not know the mobile ones yet (they're "CAMERA", with 0 where the limit isn't known); releases up to 0.2.1 show no speed cameras at all. Red light cameras and what else is fined for (tailgating, lane changes, stopping for pedestrians, turns, signs, parking...), from the lists the counties' police publish, have a yellow box of their own with the distance ("Red Lights and Other Fines" in the settings). While there's no sign, the limit the assist drives at is in the MAX box. The device does the talking. Settings: "Speed Limit Sign" (near cameras, or always) and "Speed Camera Voice". Under the latter, on Android: **use this phone's Taiwanese voice**. Google's text-to-speech on the phone speaks each sentence and topview sends them to the device, parked; the device plays them itself from then on (from TOP versions with `camera_voice` in `/api/init`)
- **Traffic ahead on Taiwan's freeways** (from TOP `main-1.0.0.1`, with Taiwan's maps picked): on a freeway, the bottom left of the live view shows the slow and jammed stretches (how far, how fast, how long), accidents, closures and roadworks that block a lane, the same as the device's screen. Turned on in the settings or on the navigation page. The device gets it from the Freeway Bureau (no key), and with your own free TDX key, entered on the navigation page, from the Ministry of Transportation. Shown only
- **Speed drop ahead** (set under the freeway traffic's switch while that's on; on by default): when traffic within 2 km ahead is at least 30 km/h slower than you drive, the middle of the screen says so for 6 seconds, how far and how fast it goes there, with a sound (Android); once more when you are in it and still much faster. The speeds are averages from one interchange to the next: the queue may begin sooner or later. Watch the car ahead yourself
- **Traffic spoken** (Android, in the same place, on by default): jams from 5 km ahead, accidents, debris and disasters from 3 km and 800 m, closures from 10 and 2 km, and roadworks that block a lane, broken-down cars, restrictions and bad weather from 2 km. Each once at each distance, 10 seconds apart at least, and after openpilot's own alert (6 seconds at most). With the phone's text-to-speech, from its own speaker; a drop in speed has a sound instead when the phone can't speak. Try it with "Listen"
- **Destination from Google Maps' Share** (Android): find the place in Google Maps, Share, pick topview, confirm: it becomes the device's navigation destination; a place that isn't the one the shared text names is shown first (the device reads the link, no Mapbox token needed).
- **Upright**: drives & settings (and a drive's video) switch to a portrait layout when the phone is turned upright (the tabs at the bottom, the video above the segments), on Android also with auto-rotate off; the live view stays landscape. The iPad stays landscape.
- The device's IP can be typed in when it isn't found (also used by the live view).
- dragonpilot's dashy (port 5088) works too, without pairing and whole-drive playback; the first time topview warns that it has no pairing.
- Needs Android 7.0+.

API: `top/system/opview_api/README.md` in TOP.

## Architecture

```
├── assets/
│   └── logo.png                           # Source icon (generates all app icons)
├── scripts/
│   ├── build.sh                           # Build script (Android/iOS)
│   ├── release.sh                         # Bump version, tag, push (CI publishes)
│   └── generate_icons.py                  # Icon generator from logo.png
├── lib/
│   ├── main.dart                          # Entry point, landscape lock (drives & settings turn upright), immersive
│   ├── app.dart                           # MaterialApp shell, lifecycle (pause/resume)
│   ├── common/
│   │   └── transformations.dart           # DEVICE_CAMERAS, rotFromEuler, matmul3x3
│   ├── selfdrive/ui/
│   │   ├── ui_state.dart                  # UIState ChangeNotifier, data-driven refresh
│   │   └── onroad/
│   │       ├── augmented_road_view.dart   # Main screen, layer stack, border, calibration
│   │       ├── model_renderer.dart        # Path, lanes, road edges, lead indicators
│   │       ├── hud_renderer.dart          # Speed display, MAX cruise box, header gradient
│   │       └── alert_renderer.dart        # Severity-colored alert banners
│   ├── system/webrtc/
│   │   ├── webrtc_client.dart             # PeerConnection, H264 SDP preference
│   │   └── webrtcd_api.dart               # POST /stream SDP exchange
│   ├── services/
│   │   ├── discovery.dart                 # Abstract discovery interface
│   │   ├── transport.dart                 # Abstract transport interface
│   │   ├── adapter.dart                   # Abstract telemetry adapter interface
│   │   ├── connection_manager.dart        # Discovery → Transport → Adapter → UIState
│   │   ├── wake_lock_service.dart         # Screen wake lock toggle (platform channel)
│   │   └── impl/
│   │       ├── mdns_discovery.dart        # mDNS/NSD auto-discovery (Bonjour)
│   │       ├── subnet_scan_discovery.dart # port 5001 on the phone's own networks (mDNS often fails on a hotspot)
│   │       ├── combined_discovery.dart    # Both at once
│   │       ├── webrtc_transport.dart      # WebRTC video + data channel
│   │       └── cereal_adapter.dart        # }{ split, NaN sanitize, JSON decode
│   └── data/
│       └── models.dart                    # StreamRequest
└── test/
    ├── transformations_test.dart          # Matrix math, camera configs
    ├── telemetry_parser_test.dart         # (stub)
    ├── ui_state_test.dart                 # All apply methods, derived values
    ├── sdp_test.dart                      # H264 SDP rewriting
    └── models_test.dart                   # Data model serialization
```

## Build

Requires Flutter 3.47 or newer (CI's version: `.github/actions/flutter/action.yml`).

```bash
# Quick build
scripts/build.sh           # Android (default)
scripts/build.sh ios       # iOS (requires macOS + Xcode)

# Or manually
flutter build apk --release $(scripts/version_defines.sh)
flutter build ios --release $(scripts/version_defines.sh)
```

## Release

```bash
scripts/release.sh              # bump patch (0.1.0 → 0.1.1)
scripts/release.sh minor        # bump minor (0.1.0 → 0.2.0)
scripts/release.sh major        # bump major (0.1.0 → 1.0.0)
scripts/release.sh 0.3.0        # set explicit version
```

This bumps `pubspec.yaml`, commits, tags, and pushes. GitHub Actions CI then builds the APK and creates a GitHub Release automatically.

## Platform Notes

- **Android phones/tablets** — works out of the box
- **Android headunits** — works, `minSdk 21` covers most aftermarket units
- **iOS** — not yet test built, Bonjour entitlements pre-configured in Info.plist
- **Android Auto / Apple CarPlay** — not supported. Both platforms restrict apps to navigation, media, messaging, or EV charging categories and enforce template-based UIs with no custom rendering surfaces

## Branches

| Branch | Description |
|--------|-------------|
| `main` | The only branch that is worked on: every change goes straight here, and the tests and builds run here |
| `release` | `main` as it was when it was released, nothing is changed there |

## Ported From

| Source | What |
|--------|------|
| `openpilot/selfdrive/ui/` | UIState, augmented_road_view, model_renderer, hud_renderer, alert_renderer |
| `openpilot/common/transformations/` | Camera intrinsics, rotFromEuler, view_frame_from_device_frame |
| `openpilot/system/webrtc/webrtcd.py` | POST /stream API, data channel format |
| `dashy` | Video-scale-aware calibration, H264 SDP rewriting, NaN handling, }{ splitting, NSD discovery |
| `sunnypilot`, `FrogPilot`, [herizon1054/opview](https://github.com/herizon1054/opview) | The stop-and-go reminders' idea and limits; what works on phones for staying connected in the background and for the sound; the ideas of the drop in speed and of the spoken traffic (opview) |

## License

See [LICENSE](LICENSE).

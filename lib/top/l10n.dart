// strings for the drives & settings pages: Chinese (Traditional) or English, by the phone's language
// (setting names and descriptions come translated from the device)

import 'dart:ui' show PlatformDispatcher;

class T {
  static bool zh = PlatformDispatcher.instance.locale.languageCode == 'zh';

  /// the connected device's model, "C3X", '' while it isn't known (DeviceApi). It's what the driver calls it by
  static String device = '';

  static final _afterWord = RegExp('(?<=[\u4e00-\u9fff])車機'), _beforeWord = RegExp('車機(?=[\u4e00-\u9fff])');

  /// 車機 in a text, and with it "the device" in the English one, is that device: its model is shown, 裝置 without one. A text about any
  /// device, or one that isn't known to be the driver's yet, says 裝置 itself
  static String _t(String zhText, String enText) {
    if (!zhText.contains('車機')) return zh ? zhText : enText;
    if (!zh) return device.isEmpty ? enText : enText.replaceAll('the device', 'the $device').replaceAll('The device', 'The $device');
    if (device.isEmpty) return zhText.replaceAll('車機', '裝置');
    return zhText.replaceAll(_afterWord, ' 車機').replaceAll(_beforeWord, '車機 ').replaceAll('車機', device);
  }

  static String get menu => _t('行程與設定', 'Drives & settings');
  static String get drives => _t('行程', 'Drives');
  static String get settings => _t('設定', 'Settings');
  static String get back => _t('即時畫面', 'Live view');
  static String get connecting => _t('連線到裝置…', 'Connecting to the device…');
  static String get noDevice => _t(
      '還沒找到裝置。手機要和裝置在同一個 Wi-Fi（例如裝置連著手機熱點），或直接輸入裝置的 IP。',
      'No device found yet. The phone has to be on the same Wi-Fi as the device (e.g. the phone\'s hotspot), '
          'or enter the device\'s IP.');
  static String get deviceIp => _t('裝置 IP', 'Device IP');
  static String get connect => _t('連線', 'Connect');
  static String get changeIp => _t('變更 IP', 'Change IP');
  static String get retry => _t('重試', 'Retry');
  static String get noApi => _t(
      '裝置沒有回應。TOP：在 TOP 設定打開 opview（C3／C3X：「啟用 opview」；C4：「opview phone display」）。',
      'The device didn\'t answer. TOP: turn on opview in the TOP settings (C3/C3X: "Enable opview"; '
          'C4: "opview phone display").');
  static String get probeUnreachable => _t(
      '手機連不到這個 IP。確認 IP 正確、手機和裝置在同一個網路；有些路由器會隔離連線的裝置（訪客網路、AP 隔離），可以改用手機熱點。',
      'The phone can\'t reach this IP. Check the IP and that both are on the same network; some routers isolate '
          'their clients (guest networks, AP isolation), the phone\'s hotspot avoids that.');
  static String get probeRefused => _t(
      '裝置有回應，但 opview 服務沒在執行。請在裝置的 TOP 設定打開 opview（C3／C3X：「啟用 opview」；'
          'C4：「opview phone display」），約 10 秒後再重試；並確認這個 IP 是裝置的。',
      'The device answers, but the opview service isn\'t running. Turn on opview in the device\'s TOP settings '
          '(C3/C3X: "Enable opview"; C4: "opview phone display"), wait about 10 seconds and retry, and check that '
          'this IP is the device\'s.');
  static String get probeNotFound => _t(
      '車機上的 TOP 版本沒有 opview API，請把 TOP 更新到最新版。',
      'The TOP version on the device has no opview API: update TOP to the latest version.');
  static String get networkError => _t('連不到車機', 'Can\'t reach the device');
  static String get badAnswer => _t('車機的回應看不懂，請更新 TOP 或 topview 後再試', 'The device\'s answer makes no sense here: update TOP or topview and try again');
  static String get notLocal => _t('只能連同一個網路裡的裝置（內容沒有加密，不經過網際網路）。請輸入裝置在 Wi-Fi 或熱點上的 IP。',
      'Only a device on the same network can be used: nothing is encrypted, so not over the internet. Enter its IP on the Wi-Fi or the hotspot.');
  static String get pairingTitle => _t('輸入配對碼', 'Enter the pairing code');
  static String get pairingHint => _t(
      'C3／C3X：TOP 設定「啟用 opview」說明最後一行的 6 位數字；C4：「opview pairing code」卡片上的數字。',
      'C3/C3X: the 6 digits at the end of "Enable opview" in the TOP settings; '
          'C4: the number on the "opview pairing code" card.');
  static String get pairingWho => _t('確定是你的裝置再輸入。不確定時，跟車上「裝置」頁的 Dongle ID 比對。',
      'Only for your own device. If in doubt, compare the Dongle ID with the one on its Device page.');
  static String get unprovenDevice => _t('無法確認是你的裝置', 'It may not be your device');
  static String get unprovenWhy => _t('它說自己是你配對過的裝置，但沒有通過驗證，所以沒有把配對碼給它。剛在車上重設過配對碼，或裝回較舊的 TOP，才會這樣：請輸入車上現在的配對碼。都沒有的話請按取消，可能是別的裝置冒充。',
      'It says it\'s the device you paired with, but couldn\'t prove it, so it wasn\'t sent the pairing code. That\'s expected if the code was '
          'reset or an older TOP was installed: enter the code the device shows now. Otherwise cancel: another device may be posing as it.');
  static String get confirmDevice => _t('以前配對時沒有留下這台裝置的驗證資料，這次請確認是你的裝置，再按確定。TOP 有驗證功能的話，之後就不用再確認。',
      'Nothing was kept of this device to know it by when it was paired. Make sure it\'s yours this time, then OK. With a TOP that can '
          'prove it, you won\'t be asked again.');
  static String get confirmLive => _t('即時畫面要先確認是你的裝置', 'The live view: confirm first that it\'s your device');
  static String noPairing(String host) => _t(
      '$host 沒有配對保護（可能是 dragonpilot）：同一個網路的人都看得到畫面，也無法確認它是不是你的裝置。',
      '$host has no pairing (it may be dragonpilot): anyone on the network can see its live view, and there\'s no telling whether it\'s yours.');
  static String get dashyTitle => _t('這台裝置沒有配對保護', 'This device has no pairing');
  static String dashyWhy(String host) => _t(
      '$host 是 dragonpilot 的 dashy，不用配對碼：同一個網路的人都能看行程、改設定，也無法確認它是不是你的裝置。\n\n如果你的裝置裝的是 TOP，請按取消，確認 IP 和 TOP 設定裡的 opview 有打開。',
      '$host is dragonpilot\'s dashy, which asks for no pairing code: anyone on the network can see its drives and change its settings, and there\'s '
          'no telling whether it\'s your device.\n\nIf yours runs TOP, cancel, and check the IP and that opview is on in its TOP settings.');
  static String get dashyGo => _t('繼續', 'Go on');
  static String get onlyOnDevice => _t('為了安全，只能在車機上關閉。', 'For security, this can only be turned off on the device.');
  static String get pairingWrong => _t('配對碼不對', 'Wrong pairing code');
  static String get pairAgain => _t('重新配對', 'Pair again');
  static String pairingLocked(int seconds) {
    final minutes = (seconds / 60).ceil();
    return _t('配對碼猜錯太多次，請 $minutes 分鐘後再試', 'Too many wrong pairing codes: try again in $minutes min');
  }

  // the device has one live view at a time
  static String get watchedElsewhere => _t('另一支手機正在看即時畫面', 'Another phone has the live view');
  static String get watchHere => _t('改在這支手機看', 'Watch on this phone');
  static String get livePairing => _t('即時畫面需要配對碼', 'The live view needs the pairing code');
  static String get deviceTop => _t('車機上的 TOP', 'TOP on the device');

  // software updates (update_prompt.dart, update_page.dart)
  static String get update => _t('軟體更新', 'Software update');
  static String get updateTab => _t('更新', 'Update');
  static String get updateFound => _t('有新版 TOP', 'A new TOP is out');
  static String updateFrom(String version) => _t('車機目前是 $version', 'The device has $version');
  static String get updateAgain => _t('這版 TOP 有更新', 'This TOP was updated');
  static String get updateAgainHow => _t('版本號和車機目前的一樣，內容比較新。', 'The same version as the device has, with newer contents.');
  static String get updateHow => _t('車機會下載新版，完成後自己重開機換上，通常要幾分鐘。期間請不要發動車子。',
      'The device downloads it and restarts by itself, usually within minutes. Leave the car off meanwhile.');
  static String get updateReadyHow => _t('車機已經下載好，重開機就會換上。', 'The device has downloaded it: it only has to restart.');
  static String get updateOnroadHow => _t(
      '車子發動中：請先停好、排入 P 檔。車機會切到離線模式（openpilot 停止運作），下載新版後自己重開機換上，通常要幾分鐘。換好之前請不要開車。',
      'The car is on: park it in P first. The device goes offline (openpilot stops), downloads the new one and restarts by itself, usually within '
          'minutes. Don\'t drive until it\'s done.');
  static String get updateNextBootHow => _t('車機會在背景下載新版，並於下載完成後的下一次重新開機進行系統更新。',
      'The device downloads it in the background, and updates with its next restart after that.');
  // one line below the live view and the pages, as long as it's so
  static String _at(int? percent) => percent == null ? '' : _t('（$percent%）', ' ($percent%)');
  static String newsGetting(String top, int? percent) =>
      _t('車機正在背景下載 $top${_at(percent)}，可以照常開車。', 'The device is getting $top${_at(percent)}. Drive as ever.');
  static String newsPreparing(String top, int? percent) =>
      _t('車機正在準備 $top${_at(percent)}，可以照常開車。', 'The device is getting $top ready${_at(percent)}. Drive as ever.');
  static String newsOffline(String top) => _t('$top 等待網路，連上後會自動繼續下載。', '$top waits for the internet, and goes on by itself then.');
  static String newsAsk(String top) => _t('$top 也要更新系統，請點這裡確認要不要用現在的網路下載。', '$top takes another system too: tap to say which connection to use.');
  static String newsSpace(String top) => _t('車機空間不足，$top 還不能下載。', 'Not enough space on the device for $top.');
  static String newsReady(String top) => _t('$top 下載完成，車機將於下次啟動時進行系統更新。', '$top is downloaded: the device updates with its next start.');
  static String newsRestarting(String top) => _t('車機即將重開機，更新到 $top。', 'The device is about to restart, with $top.');
  static String newsFailed(String top, String? why) => why == null ? _t('$top 更新失敗，請到「更新」頁再試一次。', '$top: the update failed, try again on its page.') : '$top：$why';
  static String nextTitle(String version) => _t('正在更新到 $version', 'Updating to $version');
  static String nextState(String state, int? percent) {
    final done = percent == null ? '' : ' $percent%';
    return switch (state) {
      'downloading' => _t('下載中$done', 'Downloading$done'),
      'preparing' => _t('準備中$done', 'Getting it ready$done'),
      'installing' => _t('車機即將重開機…', 'The device is about to restart…'),
      _ => _t('等待網路。連上網路後會自動繼續。', 'Waiting for the internet: it goes on by itself then.'),
    };
  }

  static String get nextNoSpace => _t('車機空間不足，要留 2 GB。請刪除一些行程，空出來就會自動繼續。',
      'Not enough space on the device: 2 GB have to stay free. Delete some drives, it goes on by itself then.');
  static String get nextGoesOn => _t('可以離開這一頁，也可以照常開車。', 'You can leave this page, and drive as ever.');
  static String get nextReady => _t('下載完成，車機將於下次啟動時進行系統更新。', 'Downloaded: the device updates with its next start.');
  static String nextAsk(int bytes) {
    final size = '${(bytes / 1e9).toStringAsFixed(1)} GB';
    return _t('這一版也要更新車機的系統（AGNOS），還要下載約 $size。現在用的是手機熱點或行動網路，要用它下載嗎？不要的話，會等到連上 Wi-Fi。',
        'This one takes another system (AGNOS) too: about $size more to download. The device is on a hotspot or a mobile connection: use that? '
            'Otherwise it waits for a Wi-Fi.');
  }

  static String get nextUseThis => _t('用現在的網路下載', 'Use this connection');
  static String get nextWait => _t('等 Wi-Fi', 'Wait for a Wi-Fi');
  static String get nextRestartOnroadHow => _t('車子發動中：請先停好、排入 P 檔。車機會切到離線模式（openpilot 停止運作），重開機後就是新版，約 1 分鐘。',
      'The car is on: park it in P first. The device goes offline (openpilot stops) and restarts with the new one, in about a minute.');
  static String get updateWhenOff => _t('要熄火後才能更新。熄火後連上車機，會再提示一次。', 'It takes the car to be off. You\'ll be asked again then, once connected.');
  static String get updatePreparing => _t('車機準備中…', 'The device is getting ready…');
  static String get updateStay => _t('請留在這一頁，直到車機開始下載。', 'Stay on this page until the device downloads.');
  static String get updateStayParked => _t('請停在 P 檔，並留在這一頁，直到車機開始下載。', 'Stay in P, and on this page, until the device downloads.');
  static String get updateKeepParked => _t('請停在 P 檔，不要開車。離開這一頁沒關係，車機會自己做完。',
      'Stay in P. You can leave this page: the device goes on by itself.');
  static String get updateStillOffline =>
      _t('車機還在離線模式，openpilot 不會運作。請到設定頁按「切回在線」。', 'The device is still offline, without openpilot. Go back online on the settings page.');
  static String get updateDeviceCheckFailed => _t('車機查不到這一版（沒有網路？），沒有更新。', 'The device couldn\'t look for it (no internet?), nothing was updated.');
  static String get updateNotThere => _t('車機找不到這一版：它可能是從另一個來源安裝的。', 'The device doesn\'t find that one: it may have been installed from another place.');
  static String get updateMetered =>
      _t('車機正在用計量網路（行動網路或手機熱點），下載可能超過 1 GB。', 'The device is on a metered connection, and the download can be over 1 GB.');
  static String get updateNow => _t('現在更新', 'Update now');
  static String get updateLater => _t('稍後', 'Later');
  static String get updateSkip => _t('略過這一版', 'Skip this one');
  static String get updateCheck => _t('檢查更新', 'Check for updates');
  static String get updateChecking => _t('正在檢查有沒有新版…', 'Looking for a newer version…');
  static String get updateNone => _t('已經是最新版', 'Up to date');
  static String updateChecked(int seconds) {
    if (seconds < 90) return _t('剛剛檢查過', 'Checked just now');
    final minutes = (seconds / 60).round();
    return minutes < 90 ? _t('$minutes 分鐘前檢查', 'Checked $minutes min ago') : _t('${(minutes / 60).round()} 小時前檢查', 'Checked ${(minutes / 60).round()} h ago');
  }

  static String get updateCheckFailed => _t('查不到有沒有新版（沒有網路？）', 'Couldn\'t look for a newer version (no internet?)');
  static String get updateOnroad => _t('行駛中不能更新，請停車熄火後再試。', 'Not while driving: turn the car off first.');
  static String get updateParked => _t('車子發動中：更新前請停好、排入 P 檔。', 'The car is on: park it in P before an update.');
  static String get updateDisabled => _t('這台車機關閉了更新（DisableUpdates）。', 'Updates are turned off on this device (DisableUpdates).');
  static String get updateNeedsDevice => _t('車機上這版 TOP 還不能從手機更新。請在車機的「設定 → 軟體」更新一次，之後就可以在這裡更新。',
      'The TOP on the device can\'t be updated from the phone yet. Update it once on the device (Settings, Software), from then on here.');
  static String get updateRestart => _t('重開機換上', 'Restart and install');
  static String updateDownloaded(String version) => _t('已下載 $version', '$version is downloaded');
  static String get updateReadyUnknown => _t('它的版本號沒有比較新，看不出新舊，請確認是你要的那一版。',
      'By its version it isn\'t newer, and may be older: make sure it\'s the one you want.');
  static String get updateOlder => _t('比車機現在的版本舊，這裡不換。要換的話，請在車機的「設定 → 軟體」操作。',
      'Older than what the device has: not from here. To go back to it, use Settings, Software on the device.');
  static String updateState(String state) => switch (state) {
        'starting' => _t('準備下載…', 'Getting ready…'),
        'downloading' => _t('車機下載中…', 'The device is downloading…'),
        'finalizing' => _t('下載好了，整理中…', 'Downloaded, getting it ready…'),
        'parking' => _t('等車子停好、排入 P 檔，車機就會重開機換上。', 'The device restarts with it once the car is in P.'),
        'restarting' => _t('車機即將重開機…', 'The device is about to restart…'),
        _ => state,
      };
  static String get updateKeepOff => _t('請不要發動車子。離開這一頁沒關係，車機會自己做完。',
      'Leave the car off. You can leave this page: the device goes on by itself.');
  static String get updateAway => _t('車機重新開機中…', 'The device is restarting…');
  static String get updateAwayHint => _t('通常 2 分鐘內回來。車機系統（AGNOS）也要更新、或用開發分支時會更久。',
      'Usually back within 2 minutes. Longer when its system (AGNOS) is updated too, or with a development branch.');
  static String updateDone(String version) => _t('已更新到 $version', 'Updated to $version');
  static String get updateSame => _t('車機回來了，但還是原本的版本，沒有換成新版。請再試一次。', 'The device is back with the version it had. Try again.');
  static String updateFailed(String code, String error, {bool withNextBoot = false}) => switch (code) {
        'update_onroad' when withNextBoot =>
          _t('車子發動了，所以沒有重開機。這一版已經下載好，車機下次開機時會換上。', 'The car was started, so it didn\'t restart. That version is downloaded: it\'s installed when the device starts next time.'),
        'update_onroad' => _t('車子發動了，更新停止。目前的版本不受影響，熄火後可以再試。', 'Stopped: the car was started. The version on it stays, try again with the car off.'),
        'update_no_answer' => _t('車機的更新程式沒有回應。請確認車機有網路，重開機後再試。', 'The device\'s updater doesn\'t answer. Check its internet connection, restart it and try again.'),
        'update_changed' => _t('下載期間又有新版，車機下載到的不是剛才確認的那一版，所以沒有重開機。請看下面的版本，再確認一次。',
            'A newer one came out during the download: what the device has isn\'t the one you confirmed, so it didn\'t restart. See below and confirm again.'),
        'update_gone' => _t('這一版已經不是最新的，沒有更新。請再檢查一次。', 'That one isn\'t the newest any more, nothing was updated. Check again.'),
        'update_disabled' => _t('更新停止，沒有重開機。目前的版本不受影響。', 'Stopped, without a restart. The version on it stays.'),
        _ => _t('更新失敗，目前的版本不受影響。', 'The update failed. The version on it stays.') + (error.isEmpty ? '' : '\n$error'),
      };

  /// a refusal of the device's, by its code (/api/update)
  static String? updateError(String? code) => switch (code) {
        'onroad' => updateOnroad,
        'update_disabled' => updateDisabled,
        'update_busy' => _t('車機已經在更新了。', 'The device is updating already.'),
        'update_gone' => _t('這一版已經不是最新的，請再檢查一次。', 'That one isn\'t the newest any more, check again.'),
        'engaged' => offroadEngaged,
        'steering_unknown' => offroadUnknown,
        _ => null,
      };
  static String get topviewPhone => _t('topview（這支手機）', 'topview (this phone)');
  static String get topviewOld => _t('請更新 topview', 'Update topview');
  static String topviewWhy(String top, String needed, String app) => _t('車機已經是 TOP $top，搭配的 topview 是 $needed，這支手機是 $app。',
      'The device has TOP $top now, which goes with topview $needed. This phone has $app.');
  static String get topviewHow => _t('下載後點開安裝就好，設定和配對碼都會留著。', 'Open the download to install it. Settings and the pairing code stay.');
  static String get topviewFits => _t('和車機的 TOP 相符', 'Goes with the TOP on the device');
  static String topviewNotOut(String version) => _t('車機搭配的 topview $version 還沒發布', 'topview $version for this TOP isn\'t out yet');
  static String topviewNewer(String version, String app) =>
      _t('topview $version 已經發布，這支手機是 $app。', 'topview $version is out. This phone has $app.');
  static String topviewNeeds(String version) => _t('車機搭配的是 topview $version', 'This TOP goes with topview $version');
  static String topviewAfterTop(String version) => _t('有新版 topview $version，請先更新車機的 TOP', 'topview $version is out: update TOP on the device first');
  static String get topviewNewest => _t('topview 已經是最新版', 'topview is up to date');
  static String get topviewCheck => _t('檢查 topview', 'Check topview');
  static String get topviewCheckFailed => _t('手機查不到 topview 有沒有新版（沒有網路？）', 'The phone couldn\'t look for a newer topview (no internet?)');
  static String topviewGet(String version) => _t('下載 topview $version', 'Get topview $version');
  static String get topviewPage => _t('看發布頁', 'See the releases');
  static String get linkCopied => _t('打不開瀏覽器，已複製連結', 'Couldn\'t open a browser, the link is copied');
  static String get localBuild => _t('自行編譯的版本', 'local build');
  static String get versionsCopied => _t('已複製版本資訊', 'Versions copied');
  static String get cancel => _t('取消', 'Cancel');
  static String get ok => _t('確定', 'OK');
  static String get search => _t('搜尋', 'Search');
  static String get noDrives => _t('沒有行程', 'No drives');
  static String get download => _t('下載', 'Download');
  static String get onroadNoDownload => _t('行駛中無法下載', 'Not available while driving');
  static String get notPlayable => _t('沒有可播放的影片', 'No playable video');

  // the live view connected, without anything to show
  static String get carOff => _t('車輛已熄火', 'The car is off');
  static String get noDrivingData => _t('沒有收到行車資料', 'No driving data from the device');

  // stop-and-go reminders (stop_go_view.dart; the settings' section for them)
  static String get standing => _t('停等', 'Stopped');
  static String get leadMoved => _t('前車已起步', 'Car ahead moved');
  static String get greenLight => _t('可能綠燈了', 'Green light?');
  static String get reminders => _t('提醒（這支手機）', 'Reminders (this phone)');
  static String get remindersWhat => _t('起步提醒、停等計時、提醒音、背景執行', 'Stop-and-go reminders, time stopped, sound, behind other apps');
  static String get remindersShown => _t('起步提醒', 'Stop-and-go reminders');
  static String get remindersShownHint => _t(
      '停等時前車開走，或前方淨空（多半是轉綠燈）時，在即時畫面上提醒。openpilot 控制中不提醒。只是輔助，起步前請自己確認號誌和路況。',
      'On the live view while you wait: when the car ahead moves off, or the way ahead opens up (a green light, most '
          'likely). Not while openpilot drives. Only an aid: check the light and the traffic yourself before you go.');
  static String get reminderTimer => _t('停等計時', 'Time stopped');
  static String get reminderTimerHint =>
      _t('停下 3 秒後，在車速下面顯示停了多久。', 'How long the car has been standing, under its speed, after 3 seconds.');
  static String get reminderSound => _t('提醒音', 'Sound');
  static String get reminderSoundHint => _t(
      '固定從手機喇叭播放，不走車用藍牙（藍牙剛醒來時會吃掉開頭）。用的是手機喇叭的媒體音量，請先試聽。',
      'From the phone\'s own speaker, not the car\'s Bluetooth (it swallows the start while it wakes up), at the '
          'speaker\'s media volume: try it first.');
  static String get reminderBackground => _t('背景執行', 'Behind other apps');
  static String get reminderBackgroundHint => _t(
      '切到其他 App（例如 Google 地圖）或關螢幕時不中斷連線，提醒音和路況語音照常播放。比較耗電。熄火或收不到資料 3 分鐘後自動停止，也可以在通知列按「停止」。',
      'Stays connected with another app in front (Google Maps) or the screen off, and the reminders are still heard. Uses more '
          'battery. Stops by itself 3 minutes after the car is off or its data stops, or with the notification\'s "Stop".');
  static String get reminderBackgroundOff => _t(
      '沒有執行：手機關閉了 topview 的通知。背景執行時一定要有通知，才看得到它在執行、也才能停止。',
      'Not running: topview\'s notifications are off on this phone. Running behind other apps needs its notification, to be seen and stopped.');
  static String get notificationSettings => _t('打開通知設定', 'Notification settings');
  static String get backgroundChannel => _t('背景執行', 'Behind other apps');
  static String get backgroundTitle => _t('topview 背景執行中', 'topview is running');
  static String get backgroundText => _t('提醒音和語音會照常播放', 'The reminders are still heard');
  static String get backgroundStop => _t('停止', 'Stop');

  // onroad HUD (same words as the device's TOP HUD)
  static String get near => _t('接近', 'Near');
  static String get km => _t('公里', 'km');
  static String get meter => _t('公尺', 'm');
  static String get mile => _t('英里', 'mi');
  static String get foot => _t('英尺', 'ft');
  static String get ahead => _t('前方', 'AHEAD');
  static String get speedCamera => _t('測速照相', 'CAMERA');
  static String get averageCamera => _t('區間測速', 'AVG CAMERA');
  static String get mobileCamera => _t('移動測速', 'MOBILE CAM');

  /// what a place's cameras fine for (liveMapDataTOP.enforcement), null for one this app doesn't know yet
  static String? ticket(String kind) => switch (kind) {
        'redLight' => _t('闖紅燈', 'RED LIGHT'),
        'distance' => _t('車距', 'TAILGATING'),
        'laneChange' => _t('變換車道', 'LANE CHANGE'),
        'pedestrian' => _t('禮讓行人', 'CROSSWALK'),
        'turn' => _t('違規轉彎', 'TURNS'),
        'signs' => _t('標誌標線', 'ROAD SIGNS'),
        'junction' => _t('路口淨空', 'KEEP CLEAR'),
        'parking' => _t('違規停車', 'NO PARKING'),
        'banned' => _t('禁行車種', 'NO ENTRY'),
        'seatbelt' => _t('安全帶', 'SEAT BELT'),
        'tooSlow' => _t('車速過慢', 'TOO SLOW'),
        'other' => _t('科技執法', 'ENFORCEMENT'),
        _ => null,
      };
  static String get averageSpeed => _t('平均車速', 'AVG SPEED');
  static String left(String distance) => _t('剩 $distance', '$distance left');
  static String get speedSign => _t('時速', 'SPEED');
  static String get limitSign => _t('速限', 'LIMIT');
  static String get max => _t('最大', 'MAX');
  static String personality(int i) => const [['積極', 'Aggressive'], ['標準', 'Standard'], ['從容', 'Relaxed']][i][zh ? 0 : 1];

  // taps on the live view (top_controls.dart)
  static String get roadElevated => _t('高架', 'Elevated');
  static String get roadSurface => _t('平面', 'Surface');
  static String get experimentalMode => _t('實驗模式', 'Experimental mode');
  static String get accelPersonality => _t('個性化加速模式', 'Acceleration personality');
  static String get drivingPersonality => _t('駕駛風格（跟車距離）', 'Driving personality (following distance)');

  static String get downloadRlog => _t('下載 rlog', 'Download rlog');
  static String get allRlogs => _t('全部 rlog', 'All rlogs');
  static String get allRlogsTitle => _t('下載整趟行程的 rlog', 'Download the drive\'s rlogs');
  static String get noRlog => _t('沒有 rlog', 'No rlog');
  static String rlogFiles(int n, String size) => _t('$n 個檔案${size.isEmpty ? '' : '，共 $size'}', '$n files${size.isEmpty ? '' : ', $size'}');

  static String segments(int n) => _t('$n 段', '$n segments');
  static String minutes(int n) => _t('$n 分鐘', '$n min');
  static String segment(int i) => _t('第 ${i + 1} 段', 'Segment ${i + 1}');
  static String downloading(String where) => _t('開始下載，存到 $where', 'Downloading to $where');
  static String downloaded(String path) => _t('已下載：$path', 'Downloaded: $path');
  static String downloadedMany(int n, String folder) => _t('$n 個檔案已下載到 $folder', '$n files downloaded to $folder');
  static String downloadsFailed(int failed, int all, String reason) =>
      _t('$failed / $all 個下載失敗：$reason', '$failed of $all downloads failed: $reason');
  static String get viewDownloads => _t('查看', 'View');
  static String get downloadingFile => _t('下載中', 'Downloading');
  static String get downloadBusy => _t('已有下載進行中', 'A download is already running');
  static String get downloadTimedOut => _t('連線逾時', 'the connection timed out');

  /// why the device refused a download (its HTTP status)
  static String downloadReason(int reason) => switch (reason) {
        401 => _t('配對碼失效，請重新配對', 'the pairing code is no longer valid, pair again'),
        404 => _t('車機上找不到這個檔案', 'the file isn\'t on the device'),
        409 => _t('行駛中無法下載', 'not available while driving'),
        429 => _t('配對碼猜錯太多次，請稍後再試', 'too many wrong pairing codes, try again later'),
        503 => _t('車機正在傳其他檔案，請稍後再試', 'the device is busy sending other files, try again later'),
        _ => 'HTTP $reason',
      };
  static String get downloadAndroid => _t('iPhone 版還不能下載，請用 Android 手機或電腦', 'Downloads aren\'t there on the iPhone yet: use an Android phone or a computer');
  static String get downloadNoRoom => _t('手機空間不夠（會留 1 GB 給手機自己用）', 'not enough room on the phone (1 GB is left for the phone itself)');
  static String get downloadTooBig => _t('檔案太大（超過 2 GB）', 'the file is too big (over 2 GB)');
  static String downloadFailed(String e) => _t('下載失敗：$e', 'Download failed: $e');

  // navigation (TOP: /api/nav), same words as the device's /nav page
  static String get nav => _t('導航', 'Navigation');
  static String get navEnabled => _t('在車機上導航', 'Navigation on the device');
  static String get navEnabledHint => _t(
      '在行駛畫面顯示轉彎指示和路線地圖。只做顯示，openpilot 不會依導航轉向或煞車。',
      'Turn-by-turn directions and a route map on the driving screen. Display only: openpilot doesn\'t steer or '
          'brake by it.');
  static String get navDestination => _t('目的地', 'Destination');
  static String get navNoDestination => _t('還沒有目的地', 'No destination');
  static String get navClear => _t('取消目的地', 'Clear the destination');
  static String get navSearchHint => _t('地址、地點、Google Maps 連結或座標', 'Address, place, Google Maps link or coordinates');
  static String get navPaste => _t('貼上', 'Paste');
  static String get navNoResults => _t('找不到', 'Nothing found');
  static String navDestinationSet(String name) => _t('已設定目的地：$name', 'Destination set: $name');
  static String get navFavorites => _t('最愛', 'Favorites');
  static String get navRecent => _t('最近', 'Recent');
  static String get navAddFavorite => _t('加入最愛', 'Add to favorites');
  static String get navRemoveFavorite => _t('從最愛移除', 'Remove from favorites');
  static String get navToken => _t('Mapbox 金鑰（沒有 comma prime 時）', 'Mapbox token (without comma prime)');
  static String get navTokenHint => _t(
      'comma 的地圖和路線需要 comma prime。沒有的話，填入免費 Mapbox 帳號的預設公開金鑰（pk. 開頭，mapbox.com → Tokens），'
          '就能算路線、顯示地圖、用名稱搜尋。',
      'comma\'s maps and routes need comma prime. Without it, a free Mapbox account\'s default public token (pk.…, '
          'mapbox.com → Tokens) routes, maps and searches by name.');
  static String get navNoToken => _t('沒有金鑰', 'No token');
  static String get navSetToken => _t('設定', 'Set');
  static String get navRemoveToken => _t('移除金鑰', 'Remove token');
  static String get navSave => _t('儲存', 'Save');
  static String get navTokenSaved => _t('金鑰已儲存', 'Token saved');
  static String get navTokenUnverified =>
      _t('金鑰已儲存，但車機沒有網路，還沒向 Mapbox 確認', 'Token saved; the device has no internet to check it with Mapbox yet');
  static String get navTokenRemoved => _t('金鑰已移除', 'Token removed');
  static String get navOfflineMap => _t('離線地圖', 'Offline map');
  static String navOfflinePresent(String size) => _t('車機上已有（$size），會優先使用', 'On the device ($size), used first');
  static String get navOfflineMapd => _t('使用 mapd 的離線地圖（TOP 設定「離線地圖」選的國家），完全不用連網',
      'Using mapd\'s offline maps (the country picked under Offline maps in the TOP settings), without any network');
  static String get navOfflineMissing => _t(
      '沒有：可以在 TOP 設定「離線地圖」選國家下載（mapd），或把 Protomaps 地圖檔放到 /data/navigation/offline.pmtiles。',
      'None: pick a country under Offline maps in the TOP settings (mapd), or copy a Protomaps file to '
          '/data/navigation/offline.pmtiles.');
  static String get navNeedsUpdate =>
      _t('車機上的 TOP 版本沒有導航，請把 TOP 更新到最新版。', 'The TOP version on the device has no navigation: update TOP.');

  /// why the device refused (its error code), null for others
  static String? navError(String? code) => switch (code) {
        'bad_coordinates' => _t('不是地圖上的位置。', 'Not a place on the map.'),
        'query_required' => _t('請輸入要找的地點。', 'Type something to search for.'),
        'link_away' => _t('只接受 Google Maps 和 Apple Maps 的連結。', 'Only Google Maps and Apple Maps links.'),
        'link_failed' => _t('打不開連結（車機沒有網路？）。', 'Couldn\'t open the link (no internet on the device?).'),
        'link_no_map' => _t('這個連結沒有指向地圖。', 'The link doesn\'t lead to a map.'),
        'link_no_place' => _t('連結裡沒有地點。', 'No place in the link.'),
        'needs_token' => _t('用名稱搜尋需要在下方填入 Mapbox 金鑰。貼 Google Maps 連結或座標則不需要。',
            'Searching by name needs a Mapbox token below. A Google Maps link or coordinates work without one.'),
        'token_refused' => _t('Mapbox 拒絕了這個金鑰。', 'Mapbox refused the token.'),
        'search_failed' => _t('搜尋失敗（車機沒有網路？）。', 'The search didn\'t work (no internet on the device?).'),
        'token_format' => _t('這不是 Mapbox 公開金鑰（pk. 開頭）。', 'That isn\'t a Mapbox public token (pk.…).'),
        'token_invalid' => _t('Mapbox 說這個金鑰無效。', 'Mapbox says the token isn\'t valid.'),
        'favorites_full' => _t('最愛已滿。', 'Favorites are full.'),
        'tdx_format' => _t('Client Id 和 Client Secret 都要填，中間不能有空格。', 'Both the Client Id and the Client Secret, with no spaces in them.'),
        'tdx_invalid' => _t('TDX 找不到這個 Client Id，或金鑰還沒生效：請到 TDX 會員中心填完「資料加值應用說明」，按「儲存」。也請確認兩個沒有填反。',
            'TDX doesn\'t know this Client Id, or the key isn\'t active yet: in TDX\'s Member Center, fill in what you use the data for and '
                'press Save. Also check that the two aren\'t swapped.'),
        'tdx_secret' => _t('TDX 說 Client Secret 不對，請到 TDX 會員中心重新複製。',
            'TDX says the Client Secret is wrong. Copy it from TDX\'s Member Center again.'),
        'tdx_refused' => _t('TDX 拒絕了這次連線，不一定是金鑰錯，請晚一點再試。',
            'TDX refused the connection, not necessarily because of the key. Try again later.'),
        _ => null,
      };

  // a place shared from Google Maps (share_destination.dart)
  static String get navShareLooking => _t('正在讀取分享的地點…', 'Reading the shared place…');
  static String get navShareTitle => _t('導航到這裡？', 'Navigate here?');
  static String get navShareAsk => _t('把分享的地點設為目的地？', 'Navigate to the shared place?');
  static String get navShareGo => _t('導航', 'Navigate');
  static String get navShareChoose => _t('選擇目的地', 'Pick the destination');
  static String get navShareTooLong => _t('分享的文字太長，請只分享地點', 'Too much text: share only the place');
  static String get navShareNoDevice =>
      _t('連不到裝置：先在 topview 連上裝置，再分享一次', 'Can\'t reach the device: connect topview to it, then share again');

  // the live view's navigation card (navInstruction)
  static String navRemaining(int minutes, String distance) => _t('$minutes 分鐘 · $distance', '$minutes min · $distance');

  // the traffic ahead on Taiwan's freeways (freeway.dart, nav_view.dart): the same words as the device's
  static String get freewayTraffic => _t('國道即時路況', 'Freeway traffic (Taiwan)');
  static String get freewayEnabled => _t('顯示國道前方路況', 'Show the traffic ahead on freeways');
  static String get freewayHint => _t('在國道上，車機和這裡的即時畫面會顯示前方的車多、壅塞、事故和施工。高速公路局的資料不用金鑰。',
      'On a freeway in Taiwan, the device and the live view here show the slow stretches, accidents and roadworks ahead. The Freeway '
          'Bureau\'s data needs no key.');
  static String get tdxTitle => _t('TDX 金鑰（可不填）', 'TDX key (optional)');
  static String get tdxSet => _t('已設定 TDX 金鑰', 'TDX key set');
  static String get tdxNone => _t('沒有 TDX 金鑰（可不填）', 'No TDX key (optional)');
  static String get tdxHint => _t(
      '免費加入交通部 TDX 會員（tdx.transportdata.tw → 會員中心 → 資料服務 → API 金鑰）就有。填了之後，事故和施工會顯示占用哪個車道；'
          '高速公路局沒有回應時，也會改用 TDX 的車速。',
      'Free with a membership of the Ministry of Transportation\'s TDX (tdx.transportdata.tw → Member Center → API keys). With it, '
          'accidents and roadworks say which lanes are blocked, and TDX stands in when the Freeway Bureau doesn\'t answer.');
  static String get tdxUnverified =>
      _t('金鑰已儲存，但車機沒有網路，還沒向 TDX 確認', 'Key saved; the device has no internet to check it with TDX yet');

  /// null for one this version doesn't know
  static String? freewayKind(String kind) => switch (kind) {
        'closed' => _t('封閉', 'Closed'),
        'accident' => _t('事故', 'Accident'),
        'disaster' => _t('災變', 'Disaster'),
        'jam' => _t('壅塞', 'Jam'),
        'slow' => _t('車多', 'Slow'),
        'obstacle' => _t('散落物', 'Debris'),
        'breakdown' => _t('故障車', 'Breakdown'),
        'control' => _t('管制', 'Restrictions'),
        'roadwork' => _t('施工', 'Roadworks'),
        'exitJam' => _t('出口壅塞', 'Exit jam'),
        'weather' => _t('天候不良', 'Bad weather'),
        'other' => _t('異常狀況', 'Incident'),
        _ => null,
      };
  static String freewayInsideLanes(int n) => n == 1 ? _t('內側車道', 'inside lane') : _t('內側$n車道', 'inside $n lanes');
  static String freewayLanes(List<int> lanes) => _t('第${lanes.join(',')}車道', '${lanes.length == 1 ? 'lane' : 'lanes'} ${lanes.join(',')}');
  static String get freewayShoulder => _t('路肩', 'shoulder');
  static String freewayMore(String distance) => _t('還有$distance', '$distance more');
  static String freewayLong(String distance) => _t('長$distance', '$distance long');

  // told once (freeway_notices.dart): on the screen, and spoken
  static String get freewayDrop => _t('前方車速驟降', 'Speed drops ahead');
  static String freewayDropTo(String distance, String speed) => _t('$distance　$speed', '$distance  $speed');
  static String freewayEntered(String kind) =>
      kind == 'jam' ? _t('已進入壅塞路段', 'In a traffic jam') : _t('已進入車多路段', 'In slow traffic');
  static String freewayAverage(String speed) => _t('平均 $speed', '$speed on average');

  static String spokenDistance(double m, {required bool metric}) {
    String tenths(double x) => x.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '');
    if (metric) {
      final rounded = (m / 100).round() * 100;
      if (rounded < 1000) return _t('$rounded公尺', '$rounded meters');
      final km = tenths(m / 1000);
      return _t('$km公里', '$km ${km == '1' ? 'kilometer' : 'kilometers'}');
    }
    final miles = tenths(m * 0.000621371);
    if (miles == '0') return _t('${(m * 3.28084 / 100).round() * 100}英尺', '${(m * 3.28084 / 100).round() * 100} feet');
    return _t('$miles英里', '$miles ${miles == '1' ? 'mile' : 'miles'}');
  }

  static String spokenSpeed(int speed, {required bool metric}) =>
      metric ? _t('時速$speed公里', '$speed kilometers per hour') : _t('時速$speed英里', '$speed miles per hour');
  static String spokenDrop(String distance, String speed) =>
      _t('注意，前方$distance車速驟降到$speed，請提早減速', 'Caution: in $distance, traffic slows to $speed. Slow down early.');
  static String spokenEntered(String kind, String speed) => _t('已進入${kind == 'jam' ? '壅塞' : '車多'}路段，平均$speed，請注意前車',
      'You are in ${kind == 'jam' ? 'a traffic jam' : 'slow traffic'}, $speed on average. Watch the car ahead.');
  static String spokenAhead(String kind, String distance, {String speed = '', String length = '', String lanes = ''}) {
    final what = switch (kind) {
      'closed' => _t('封閉，請留意改道', 'the road is closed. Look out for a detour'),
      'accident' => _t('有事故', 'there is an accident'),
      'disaster' => _t('有災變', 'there is a disaster on the road'),
      'obstacle' => _t('有散落物', 'there is debris on the road'),
      'breakdown' => _t('有故障車', 'there is a broken-down car'),
      'roadwork' => _t('施工', 'there are roadworks'),
      'control' => _t('交通管制', 'there are traffic restrictions'),
      'weather' => _t('天候不良', 'the weather is bad'),
      _ => _t('開始壅塞', 'there is a traffic jam'),
    };
    final said = [
      _t('前方$distance$what', 'In $distance, $what'),
      if (length.isNotEmpty) _t('長約$length', 'about $length long'),
      if (speed.isNotEmpty) _t('平均$speed', '$speed on average'),
      if (lanes.isNotEmpty) _t('占用${lanes.replaceAll(',', '、')}', '${lanes.replaceAll(',', ' and ')} blocked'),
    ];
    return said.join(_t('，', ', '));
  }

  // their settings, on this phone (freeway_reminders.dart)
  static String get dropReminder => _t('前方車速驟降提醒（這支手機）', 'Speed drop ahead (this phone)');
  static String get dropReminderHint => _t(
      '前方 2 公里內的平均車速比你現在低 30 km/h 以上時，在即時畫面上提醒並發出提示音；已經開進去、車速還是快很多時再提醒一次。車速是整個路段的平均，實際車尾可能更遠或更近，請自己看前車。',
      'On the live view and with a sound, when traffic within 2 km ahead is at least 30 km/h slower than you drive, and '
          'once more when you are in it and still much faster. The speeds are averages of a whole stretch: the queue may '
          'begin sooner or later than it says. Watch the car ahead yourself.');
  static String get dropReminderHintSilent => _t(
      '前方 2 公里內的平均車速比你現在低 30 km/h 以上時，在即時畫面上提醒；已經開進去、車速還是快很多時再提醒一次。車速是整個路段的平均，實際車尾可能更遠或更近，請自己看前車。',
      'On the live view, when traffic within 2 km ahead is at least 30 km/h slower than you drive, and once more when you are '
          'in it and still much faster. The speeds are averages of a whole stretch: the queue may begin sooner or later than '
          'it says. Watch the car ahead yourself.');
  static String get freewayVoice => _t('路況語音播報（這支手機）', 'Traffic spoken (this phone)');
  static String get freewayVoiceHint => _t(
      '唸出前方的壅塞（5 公里前）、事故和散落物（3 公里和 800 公尺前）、封閉（10 公里和 2 公里前），以及占用車道的施工、故障車、管制（2 公里前）。車速驟降也改用語音。用手機的文字轉語音，從手機喇叭播放。',
      'Says what is ahead: jams (from 5 km), accidents and debris (from 3 km and 800 m), closures (from 10 and 2 km), and '
          'roadworks that block a lane, broken-down cars and restrictions (from 2 km). A drop in speed is spoken too. With '
          'the phone\'s text-to-speech, from its own speaker.');
  static String get freewayVoiceOnline => _t('沒有離線語音時上網合成', 'Voice from the internet');
  static String get freewayVoiceOnlineHint => _t(
      '由手機的語音服務上網合成，要唸的文字（哪個路段、前方有什麼）會傳給它。關閉時只用手機裡的離線語音，沒有的話，車速驟降改用提示音，其他路況不唸。離線語音可以在手機設定的「文字轉語音」下載，請選「中文（台灣）」。',
      'Without an offline voice on the phone, its speech service makes it online, and is sent the words (the stretch of road and what is there). '
          'With this off only an offline voice is used; without one a drop in speed has a sound instead, and the rest isn\'t said. Get an offline '
          'voice in the phone\'s text-to-speech settings.');
  static String get voiceOnlyOnline => _t('這支手機沒有離線的台灣中文語音，路況沒有唸出來。請到手機設定的「文字轉語音」下載，或在國道即時路況的設定打開「沒有離線語音時上網合成」。',
      'This phone has no offline English voice, the traffic isn\'t spoken. Get one in its text-to-speech settings, or turn on "Voice from the internet" under the '
          'freeway traffic\'s settings.');
  static String get voiceOnlineFailed => _t('這支手機沒有離線的台灣中文語音，上網合成也沒有成功，路況沒有唸出來。請確認手機能上網，或到手機設定的「文字轉語音」下載離線語音。',
      'This phone has no offline English voice, and one from the internet didn\'t work: the traffic isn\'t spoken. Check that the phone is online, or '
          'get an offline voice in its text-to-speech settings.');
  static String get tryIt => _t('試聽', 'Listen');

  // the speed camera's words on the device in this phone's voice (camera_voice_page.dart)
  static String get cameraVoice => _t('測速點語音', 'Speed camera voice');
  static String get cameraVoiceChange => _t('換成手機的台灣語音', 'Use this phone\'s Taiwanese voice');
  static String get cameraVoiceNow => _t('車機現在的聲音', 'The device\'s voice now');
  static String get cameraVoiceBuiltIn => _t('內建的聲音', 'TOP\'s own');
  static String get cameraVoiceReset => _t('改回內建', 'Use TOP\'s own');
  static String get cameraVoiceIncomplete => _t('TOP 更新後多了新的句子，請再傳一次；傳好之前先用內建的聲音。',
      'This TOP version says more than before: send your phone\'s voice again. TOP\'s own is used until then.');
  static String cameraVoiceMissing(List<String> sentences) {
    final names = [for (final s in sentences) '「${s.replaceAll(RegExp('[，。]'), '')}」'];
    if (names.length == 1 && names.first == '「常有移動測速」') {
      return _t('TOP 更新後多了${names.first}，這個聲音還沒有，先用「測速照相」代替。再傳一次就有。',
          'TOP says ${names.first} since: send this voice again to have it. It says 測速照相 until then.');
    }
    final some = names.take(3).join();
    final more = names.length > 3;
    return _t('TOP 更新後多了$some${more ? '等 ${names.length} 句' : ''}，這個聲音還沒有，那些先用內建的聲音說。再傳一次就有。',
        'TOP says $some${more ? ' and ${names.length - 3} more' : ''} since: send this voice again to have them. Its own voice says them until then.');
  }

  static String get cameraVoiceDone => _t('換好了，下次發動就用這個聲音。', 'Done. The device speaks with it from the next drive on.');
  static String get cameraVoiceOff => _t('車機的「測速點語音」沒有打開，或車機的語言不是中文，所以現在不會唸出來。',
      'The device doesn\'t say anything now: its "Speed Camera Voice" is off, or its language isn\'t Chinese.');
  static String get cameraVoiceOnroad => _t('行駛中不能換，請停車熄火後再試。', 'Not while driving: park and turn the car off first.');
  static String get cameraVoiceUse => _t('換成這個聲音', 'Use this voice');
  static String cameraVoiceHint(int sentences) => _t('手機會唸好 $sentences 句傳進車機，大約一兩分鐘。之後車機自己播放，不用連著手機。手機沒有離線的台灣語音時，會由手機的語音服務上網合成，傳出去的只有這些固定的句子，不含位置。',
      'The phone speaks $sentences sentences and sends them to the device, a minute or two. The device plays them itself then, without the phone. '
          'Without an offline Taiwanese voice on the phone, its speech service makes them online: it\'s sent these fixed sentences, not where the car is.');
  static String cameraVoiceSending(int sent, int all) => _t('傳送中：$sent／$all 句', 'Sending: $sent of $all sentences');
  static String get cameraVoiceStay => _t('請留在這一頁，全部傳完才會換上。', 'Stay on this page: it\'s used only once all of them are there.');
  static String? cameraVoiceError(String? code) => switch (code) {
        'onroad' => cameraVoiceOnroad,
        'voice_silent' || 'voice_clip' => phoneVoiceFailed,
        'voice_missing' => _t('傳送中斷了，請再傳一次。車機還是用原來的聲音。', 'It was interrupted: send it again. The device keeps the voice it had.'),
        _ => null,
      };
  static String get phoneVoices => _t('這支手機的台灣語音', 'This phone\'s Taiwanese voices');
  static String phoneVoice(int number) => _t('手機語音 $number', 'Phone voice $number');
  static String get phoneVoiceDefault => _t('預設的台灣語音', 'The default Taiwanese voice');
  static String get phoneVoiceOnly => _t('手機的台灣語音', 'The phone\'s Taiwanese voice');
  static String get phoneVoiceAndroid => _t('目前只有 Android 手機可以把聲音傳進車機。', 'Only Android phones can send their voice to the device for now.');
  static String get phoneVoiceMissing => _t('這支手機還沒有台灣中文語音。按「下載語音」，選「中文（台灣）」下載，再回來按重試。',
      'This phone has no Taiwanese Chinese voice yet. Tap "Get voices", download "Chinese (Taiwan)", then come back and retry.');
  static String get phoneVoiceGet => _t('下載語音', 'Get voices');
  static String get phoneVoiceGetHow => _t('打不開下載畫面。請先到 Play 商店安裝「Google 語音服務」，再回來按重試。',
      'It couldn\'t be opened. Install "Speech Services by Google" from the Play Store, then come back and retry.');
  static String get phoneVoiceFailed => _t('手機唸不出來，請再試一次或換一個聲音。車機還是用原來的聲音。',
      'The phone couldn\'t speak it: try again, or another voice. The device keeps the voice it had.');
  static String get voiceMissing => _t('這支手機現在不能唸中文：車速驟降改用提示音，其他路況不唸。請到手機設定的「文字轉語音」安裝或選用有中文語音的引擎。',
      'This phone can\'t speak English now: a drop in speed has a sound instead, the rest isn\'t said. Install a voice for it in the phone\'s text-to-speech settings.');
  // the first page (home_view.dart)
  static String get comma => _t('、', ', ');
  static String get on => _t('開', 'On');
  static String get off => _t('關', 'Off');
  static String get delete => _t('刪除', 'Delete');
  static String get close => _t('關閉', 'Close');
  static String get copied => _t('已複製', 'Copied');
  static String get carAuto => _t('自動辨識', 'Found by itself');
  static String get carUnknown => _t('還沒辨識車型', 'No car found yet');
  static String get onlineParked => _t('在線 · 停車中', 'Online · parked');
  static String get onlineDriving => _t('在線 · 行駛中', 'Online · driving');
  static String get offroadModeOn => _t('離線模式', 'Kept offline');
  static String get deviceAway => _t('沒有連線', 'Not connected');
  static String get goOffline => _t('切為離線', 'Go offline');
  static String get goOnline => _t('切回在線', 'Go online');
  static String get goOfflineWhat => _t('openpilot 會停止運作，車子發動著也不會啟動，直到你切回在線，或車機重新開機。',
      'openpilot stops, and doesn\'t start with the car on either, until you go back online or the device restarts.');
  static String get goOnlineWhat => _t('車子發動著的話，openpilot 會馬上啟動，所以要在 P 檔才能切換。',
      'With the car on, openpilot starts right away: the car has to be in P for it.');
  static String get offroadEngaged => _t('openpilot 正在控制方向，請先解除再切換。', 'openpilot is steering: disengage it first.');
  static String get offroadUnknown => _t('車機沒有回報 openpilot 有沒有在控制方向（可能正在啟動），所以沒有切換。請稍候再試，或在車機上操作。',
      'The device doesn\'t say whether openpilot is steering (it may be starting), so nothing was changed. Try again in a moment, or do it on the device.');
  static String get offroadNotParked => _t('切回在線後 openpilot 會馬上啟動，但沒有確認到車子在 P 檔，所以沒有切換。請停好車、排入 P 檔再試，或在車機上操作。',
      'openpilot would start right away, and the car isn\'t known to be in P, so nothing was changed. Park it in P and try again, or do it on the device.');
  static String get homeNeedsTop => _t('車機的 TOP 還沒有這個功能，請先更新 TOP。', 'The TOP on the device doesn\'t have this yet: update it first.');
  static String get notWhileDriving => _t('行駛中不能操作，請停車熄火後再試。', 'Not while driving: turn the car off first.');
  static String get carPhoto => _t('換成自己的照片', 'Use a photo of yours');
  static String get carPhotoOther => _t('換一張照片', 'Another photo');
  static String get carPhotoNone => _t('改回插圖', 'The illustration again');
  static String get carPhotoFailed => _t('這張照片讀不出來，或是太大，請換一張。', 'That photo can\'t be read, or is too big: try another one.');
  static String get anotherDevice => _t('這個 IP 現在是別的裝置', 'Another device has this IP now');
  static String get settingBusy => _t('上一個動作還沒完成，請稍候', 'The one before isn\'t done yet: wait a moment');
  static String get sectionGone => _t('這一類現在沒有可以改的設定', 'There\'s nothing to change here now');

  // the terminal and the files: this phone's key on the device (ssh_gate.dart)
  static String get sshFirst => _t('第一次使用，要在車機上允許這支手機', 'The first time, this phone has to be allowed on the device');
  static String get sshFirstWhat => _t(
      '這支手機會用自己的金鑰連線，不用密碼。私鑰只留在手機，送到車機的是公鑰。\n\n允許之後，這支手機的 topview 可以操作車機上的所有檔案和指令，請只允許自己的手機。',
      'The phone connects with a key of its own, without a password. The private half stays on the phone, the device gets the public one.\n\n'
          'Once allowed, topview on this phone can reach all of the device\'s files and run any command there: only allow your own phone.');
  static String get sshAsk => _t('請車機允許', 'Ask the device');
  static String get sshAllow => _t('請到車機上按「允許」', 'Allow it on the device');
  static String get sshAllowHow => _t(
      '先把車子熄火，確認車機顯示的代碼跟上面一樣：\n\n• C3／C3X：設定 → T.O.P，最上面的「手機 SSH」，按「允許」\n• C4：TOP 設定最前面的「允許 SSH」，點進去滑動\n\n代碼不一樣就不要允許。10 分鐘內有效。',
      'With the car off, check that the device shows the code above:\n\n• C3/C3X: Settings, T.O.P, "SSH from the Phone" at the top, ALLOW\n'
          '• C4: "allow SSH", the first of the TOP settings, then slide\n\nDon\'t allow it when the code is another one. Good for 10 minutes.');
  static String get sshConnecting => _t('SSH 連線中…', 'Connecting over SSH…');
  static String get sshOnroad => _t('行駛中不能允許新的手機，請停車熄火後再試。', 'A phone can\'t be allowed while driving: turn the car off first.');
  static String get sshBusy => _t('車機正在等另一支手機的允許。先在車機上處理，或等 10 分鐘後再試。',
      'The device is asking about another phone: answer that one there first, or try again in 10 minutes.');
  static String get sshWait => _t('10 分鐘內沒有人在車機上允許。請等 1 分鐘後再試。', 'Nobody allowed it on the device within 10 minutes: try again in a minute.');
  static String get sshOff => _t('車機的 SSH 關著。請在車機的「設定 → 開發人員」打開 SSH。', 'SSH is off on the device: turn it on there under Settings, Developer.');
  static String get sshStarting => _t('車機的 SSH 還沒準備好，請稍等幾秒再試。', 'SSH on the device isn\'t ready yet: try again in a few seconds.');
  static String get sshNoAnswer => _t('連不到車機的 SSH。請確認手機和車機在同一個網路，車機的 SSH 有打開。',
      'The device\'s SSH doesn\'t answer. Check that both are on the same network, and that SSH is on.');
  static String get sshRefused => _t('車機不接受這支手機的金鑰。請重試，並在車機上再允許一次。', 'The device doesn\'t take this phone\'s key: try again, and allow it there once more.');
  static String get sshUnproven => _t('無法確認這是你配對過的裝置，所以沒有連線。請到首頁右上角選單「重新配對」後再試。',
      'This couldn\'t be proved to be the device you paired with, so it wasn\'t connected to. Pair again (the menu at the top of the first page) and retry.');
  static String get sshLost => _t('SSH 連線結束了', 'The SSH connection has ended');
  static String get sshForget => _t('撤銷這支手機的 SSH', 'Take back this phone\'s SSH');
  static String get sshForgetWhat => _t('車機不再接受這支手機的金鑰，金鑰也會從手機刪除。下次用 SSH 或檔案時，會產生新的金鑰，要在車機上重新允許。',
      'The device no longer takes this phone\'s key, and the phone deletes it. The next time SSH or the files are used, a new one is made and has '
          'to be allowed on the device again.');
  static String get sshForgotten => _t('已撤銷', 'Taken back');
  static String get sshForgetKept => _t('車機已經不接受這支手機的金鑰，但手機上的金鑰沒有刪成功。請再撤銷一次。',
      'The device no longer takes this phone\'s key, but the phone couldn\'t delete it: take it back once more.');
  static String get sshKeyUnread => _t('讀不到手機上的金鑰，所以沒有撤銷。請再試一次，或在車機上移除。',
      'This phone\'s key couldn\'t be read, so nothing was taken back. Try again, or remove it on the device.');
  static String get terminalDriving => _t('沒有確認到車子已經停車熄火。\n\n終端機的指令會直接作用在正在控制車子的車機上，可能讓 openpilot 中斷。請停車熄火後再用；駕駛人行駛中請不要操作。',
      'It isn\'t certain that the car is off.\n\nWhat\'s typed here runs on the device that may be driving the car, and can stop openpilot. Turn the car '
          'off first, and don\'t use it while you drive.');
  static String get terminalAnyway => _t('我是乘客，仍要使用', 'I\'m a passenger, go on');
  static String get goBack => _t('返回', 'Back');
  static String get paste => _t('貼上', 'Paste');
  static String pasteLines(int lines) => _t('貼上 $lines 行？', 'Paste $lines lines?');
  static String get pasteLinesWhat => _t('多行內容貼上後，可能每一行都會直接執行。請先看過：', 'Each line may run as soon as it\'s pasted. Look at them first:');
  static String get terminalCopyHow => _t('先長按並拖曳選取文字，再按複製', 'Long-press and drag over the text first, then copy');

  // the device's files (files_page.dart)
  static String get files => _t('檔案', 'Files');
  static String get places => _t('常用位置', 'Places');
  static String get folderEmpty => _t('這個資料夾是空的', 'This folder is empty');
  static String get isLink => _t('連結', 'link');
  static String get upload => _t('上傳', 'Upload');
  static String get overwrite => _t('覆蓋', 'Overwrite');
  static String uploadTo(String path) => _t('上傳到 $path', 'To $path');
  static String uploadSize(String size, String? room) =>
      _t('大小 $size${room == null ? '' : '，車機剩下 $room'}', '$size${room == null ? '' : ', $room free on the device'}');
  static String get uploadDrives => _t('車機空間不多了，上傳後會自動刪除最舊的行程來騰出空間。', 'The device is short of space: it deletes its oldest drives to make room.');
  static String deviceNoRoom(String size, String room) =>
      _t('車機空間不夠：檔案 $size，剩下 $room（要留 1 GB）', 'Not enough room on the device: $size, and $room are free (1 GB has to stay free)');
  static String get stoppedDriving => _t('車子發動了，已停止。', 'Stopped: the car was started.');
  static String get stoppedUnknown => _t('問不到車子是否還停著，已停止。', 'Stopped: the device doesn\'t say any more whether the car is off.');
  static String get uploadOver => _t('那裡已經有同名的檔案，會被蓋掉。', 'There\'s a file of that name already: it\'s replaced.');
  static String uploading(String name) => _t('上傳 $name', 'Uploading $name');
  static String uploaded(String path) => _t('已上傳到 $path', 'Uploaded to $path');
  static String get counting => _t('計算大小…', 'Counting…');
  static String deleting(String name) => _t('刪除 $name', 'Deleting $name');
  static String deleteWhat(String name) => _t('刪除「$name」？', 'Delete "$name"?');
  static String folderHas(int files, String size) => _t('裡面有 $files 個檔案${size.isEmpty ? '' : '，共 $size'}', '$files files in it${size.isEmpty ? '' : ', $size'}');
  static String get deleteForGood => _t('刪除後無法復原。', 'It can\'t be undone.');
  static String get partOfTop => _t('這是 TOP 的程式或設定檔，改壞了 openpilot 可能無法啟動。', 'This belongs to TOP itself: openpilot may not start without it.');
  static String cannotDelete(String path) => _t('$path 是車機運作需要的，不能從手機刪除。', 'The device needs $path: it can\'t be deleted from here.');
  static String get filesDenied => _t('沒有權限', 'Not permitted');
  static String get filesGone => _t('找不到，可能已經被刪除', 'Not there any more');
  static String filesFailed(String why) => _t('車機沒有完成：$why', 'The device couldn\'t: $why');
  static String get fileNotRead => _t('讀不到選擇的檔案', 'The picked file can\'t be read');

  // the settings kept on this phone (backup_page.dart)
  static String get backup => _t('備份／還原', 'Backup');
  static String get backupWhat => _t(
      '把車機上的設定存到這支手機，重灌 TOP 或換裝置後可以還原。不包含 Wi-Fi、配對碼、金鑰、自己輸入的文字、離線地圖和行程。存最近 10 份；移除 topview 會一起刪掉，要留久一點請「存成檔案」。',
      'Keeps the device\'s settings on this phone, to put them back after TOP was installed anew or on another device. Without Wi-Fi, pairing codes, '
          'keys, texts you typed in, offline maps and drives. The last 10 are kept, and are gone with topview: save one as a file to keep it longer.');
  static String get backupNow => _t('備份現在的設定', 'Back up now');
  static String get backupFromFile => _t('從檔案還原', 'From a file');
  static String get backupToFile => _t('存成檔案', 'Save as a file');
  static String get backupNone => _t('還沒有備份', 'No backups yet');
  static String backupDone(int count) => _t('已備份 $count 項設定', '$count settings backed up');
  static String backupCount(int count) => _t('$count 項設定', '$count settings');
  static String get backupDelete => _t('刪除這份備份？', 'Delete this backup?');
  static String get backupNotOne => _t('這不是 topview 的設定備份', 'That isn\'t a backup of topview\'s');
  static String get backupNotRead => _t('讀不到這個檔案', 'That file can\'t be read');
  static String get backupLocked => _t('現在不能改', 'It can\'t be changed now');
  static String get backupNoSuchValue => _t('這版 TOP 沒有這個選項', 'This TOP doesn\'t have that choice');
  static String get backupTurnedBack => _t('車機沒有接受', 'The device didn\'t take it');
  static String get restore => _t('還原', 'Restore');
  static String restoreWhat(String when) => _t('跟 $when 的備份不一樣的設定：現在 → 還原後。不想還原的請取消勾選。',
      'What isn\'t as in the backup of $when: now → then. Untick what should stay.');
  static String get restoreFromFile => _t('這份備份來自檔案，會影響駕駛的項目預設不勾選，請確認後再勾。',
      'This backup comes from a file: what changes how the car drives isn\'t ticked. Tick it when you\'re sure.');
  static String get restoreDriving => _t('會影響駕駛', 'Changes how the car drives');
  static String get restoreNotShown => _t('車機現在沒有顯示的（上層設定打開後才會還原；這版 TOP 沒有的會略過）',
      'Not shown on the device now (put back once the setting they\'re under is on; left out when this TOP doesn\'t have them)');
  static String get restoreNothing => _t('車機現在的設定跟這份備份一樣', 'The settings are as in this backup already');
  static String get restoreCannot => _t('不能還原的', 'Can\'t be restored');
  static String restoreCount(int count) => _t('還原 $count 項', 'Restore $count');
  static String restoring(int count) => _t('還原中，已完成 $count 項…', 'Restoring, $count done…');
  static String restored(int count) => _t('已還原 $count 項設定', '$count settings restored');

  static String loadFailed(String e) => _t('讀取失敗：$e', 'Couldn\'t load: $e');

  static String fileLabel(String name) {
    const zhLabels = {
      'qcamera.ts': '預覽影片',
      'fcamera.hevc': '前鏡頭原始畫質',
      'ecamera.hevc': '廣角鏡頭',
      'dcamera.hevc': '車內鏡頭',
      'qlog.zst': '精簡紀錄',
      'qlog': '精簡紀錄',
      'rlog.zst': '完整紀錄',
      'rlog': '完整紀錄',
    };
    const enLabels = {
      'qcamera.ts': 'Preview video',
      'fcamera.hevc': 'Road camera, full quality',
      'ecamera.hevc': 'Wide camera',
      'dcamera.hevc': 'Driver camera',
      'qlog.zst': 'Small log',
      'qlog': 'Small log',
      'rlog.zst': 'Full log',
      'rlog': 'Full log',
    };
    return (zh ? zhLabels : enLabels)[name] ?? name;
  }
}

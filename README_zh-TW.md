<p align="center">
  <img src="assets/logo.png" width="128" alt="opview">
</p>

# opview

[English](README.md) | **繁體中文**

複製 [openpilot](https://github.com/commaai/openpilot) 原廠行車介面，以 Flutter 建構，支援 iOS 與 Android。
不需要 3D 函式庫，所有投影皆為純 Dart 3x3 矩陣運算。

<p align="center">
  <a href="https://youtube.com/shorts/r0O_RzXd_0k">
    <img src="https://img.youtube.com/vi/r0O_RzXd_0k/maxresdefault.jpg" width="600" alt="opview 示範">
  </a>
</p>

## 使用方式

1. 將手機連接到與 comma 裝置**相同的 WiFi 網路**
2. 安裝並開啟 opview
3. 當裝置進入行車狀態後，即可看到即時道路畫面與完整的 openpilot HUD 覆蓋

**需求：**
- 已啟用 webrtcd 的 [openpilot](https://github.com/commaai/openpilot)（見下方說明），或 [dragonpilot](https://github.com/dragonpilot-community/dragonpilot) 0.10.3+
- 手機與 comma 裝置在同一個區域網路
- comma 裝置的 `webrtcd` 服務需可透過 port 5001 存取（原廠 openpilot 預設值）

**在原廠 openpilot 啟用 webrtcd：**

在 `selfdrive/manager/process_config.py` 中找到 `webrtcd` 和 `stream_encoderd`，將條件從 `notcar` 改為 `or_(notcar, only_onroad)`：
```python
PythonProcess("webrtcd", "system.webrtc.webrtcd", or_(notcar, only_onroad)),
NativeProcess("stream_encoderd", "system/loggerd", ["./encoderd", "--stream"], or_(notcar, only_onroad)),
```

**修復音訊裝置錯誤（ALSA「Device unavailable」）：**

如果連線時出現 `500` 錯誤，且錯誤訊息包含 `pa_linux_alsa.c` 和 `OSError: [Errno -9985] Device unavailable`，表示 webrtcd 無法開啟音訊輸入裝置。修復方式為在 `system/webrtc/webrtcd.py` 中將音訊串流初始化包裹在 try/except 中：
```python
# 約第 144 行，將：
builder.add_audio_stream(AudioInputStreamTrack() if not debug_mode else AudioStreamTrack())

# 改為：
try:
    builder.add_audio_stream(AudioInputStreamTrack() if not debug_mode else AudioStreamTrack())
except OSError:
    pass
```

## TOP 版：行程與設定

TOP 版的 App 名稱是 **topview**（套件 `com.ct921.topview`），可以和原版 opview 同時安裝。

搭配 [TOP](https://github.com/ct921/openpilot)（main-0.11.1 起）可以在手機上看行程、下載影片、直接改設定：

1. TOP 設定頁打開「啟用 opview」，停車時也能用
2. App 右上角「行程與設定」（未連線時一直顯示，行駛中點一下畫面就會出現）
3. 第一次會要求配對碼：「啟用 opview」說明最後一行的 6 位數字（C4：opview pairing code 卡片）

- **首頁（設定）**：最上面是車型（點一下換車，停車時才能改）和狀態：在線（停車中／行駛中）、離線模式、沒有連線。下面是車子的圖：預設是那款車的插圖（openpilot 認得的 253 個車型代號都有，同一款車的不同代號可能共用一張）；沒有插圖的車只顯示一個車子圖示；右下角的按鈕可以換成自己的照片（Android，只存在這支手機）。再來是四個快捷鍵，然後是照 TOP 分類的設定，一類一頁。最下面切換設定、導航、行程、更新。
- **切為離線**（TOP 要有首頁的 API，`main-1.0.0.2` 起）：跟車機的「離線模式」一樣，車子發動著也不啟動 openpilot，直到切回在線或車機重新開機。openpilot 正在控制方向、或車機沒回報有沒有在控制時不能切；車子發動著要切回在線，得在 P 檔。
- **SSH 和檔案**（TOP 同上）：終端機，以及瀏覽、下載、上傳、刪除車機的檔案（下載到「下載/topview」；下載和上傳只有 Android）。第一次用時，手機替這台車機產生一組金鑰（每台車機不同），私鑰只留在手機、不進備份，只把公鑰送給車機；要有人在車機上（熄火時，TOP 設定頁的「手機 SSH」）確認兩邊的代碼一樣，按「允許」才能用。配對碼不能開 SSH。連線前先驗證車機的 SSH 金鑰，不是配對過的那台就不連。檔案傳輸和刪除在行駛中不能用，進行到一半車子發動就會停下（每 5 秒確認一次）。上傳前會先問，並顯示大小和車機剩餘空間，要留 1 GB。檔案頁不會刪除 `/data/openpilot`、`/data/params`、行程資料夾這些車機需要的資料夾本身；裡面的檔案可以刪除或蓋掉，屬於 TOP 的會先警告（經由捷徑連結進去的也一樣）。終端機沒有這些限制，能做 SSH 能做的任何事：車機在行駛中不會關掉 SSH，所以打開時若車子沒有停車熄火會先警告；一次貼上多行會先給你看過。右上角選單可以撤銷這支手機的 SSH，在車機的同一頁也可以移除手機。
- **備份／還原**：把車機的設定存在手機（最近 10 份，也可以存成檔案，放在 `Download/topview/backup`；從檔案還原時，Android 8 起直接開在那個資料夾，Android 10 起只能選 .json），還原前先列出會改變的項目（車機現在沒有顯示的另外列出），不想改的可以取消勾選；車型、實驗模式這類會影響駕駛的會標明，從檔案還原時預設不勾選。不包含 Wi-Fi、配對碼、金鑰、自己輸入的文字、離線地圖和行程。停車時才能還原，還原前和每一項之前都會向車機確認。
- **行程**：時間是手機的時區。播放預覽影片（整趟連續播），每段可下載預覽影片、原始畫質影片、紀錄檔，存到手機的「下載/topview」，會替手機留 1 GB 空間（iPhone 版還不能下載）。行駛中不能下載。
- **即時畫面**：TOP 裝置會畫 TOP 的行車畫面元素：速限標誌（含偏移、前方速限、速限輔助箭頭）、V-TSC/M-TSC、駕駛風格圖示、個性化加速模式、方向燈與盲點、煞車燈、道路名稱、ALKA 邊框、前車距離與車速、鎖定框，公制/英制與顯示開關照裝置設定。熄火或 3 秒沒收到行車資料時，畫面會蓋上「車輛已熄火」或「沒有收到行車資料」，不會停在最後的車速；熄火 30 秒後手機螢幕恢復自動關閉。
- **即時畫面的配對碼**：裝置打開「opview 即時畫面需要配對碼」後（TOP 設定；main-1.0.0.1 起預設開啟，之前預設關閉；只能在裝置上關，手機只能打開），即時畫面也要配對；手機還沒配對過就會跳出輸入配對碼，取消後可按畫面右上角的「輸入配對碼」再輸入。猜錯太多次時裝置會鎖一段時間，App 會顯示還要等多久。
- **確認是你的裝置**：配對後，topview 會記住這台裝置的金鑰，之後連線先請它證明自己是同一台，才送出配對碼；同一個網路上別的裝置冒充時拿不到。以前配對過、但沒有留下金鑰的裝置，更新後第一次連線會請你確認一次（配對碼已填好，按確定就好），不會自己把配對碼送出去；沒有這個功能的舊版 TOP 每個位址確認一次（記得最近 4 個）。金鑰在這裡驗證不了的（例如經過轉換位址的路由器），每次重開 App 確認一次。首頁開著時每 5 秒更新一次狀態，每次都先請裝置證明，通過才送配對碼；不能證明的裝置（舊版 TOP）只看它公開的行駛狀態，你按了什麼才會送。出現「無法確認是你的裝置」時：剛在車上重設過配對碼、或裝回較舊的 TOP，就輸入車上現在的配對碼；都沒有的話請按取消。只向同一個網路裡的位址連線（手動輸入時也可以是 Tailscale 的位址）；即時畫面也只嘗試這些位址，裝置另外給的外部位址會略過。沒有檢查的是手機播放器：行程影片的檔案清單由裝置提供，清單指到別處時播放器會照著去。播放器抓每個影片檔都會帶配對碼（Android 放在標頭，清單指到哪裡就送到哪裡；iPhone 放在網址）。連線沒有加密，請用自己的 Wi-Fi 或熱點。配對碼和金鑰只存在這支手機：不進雲端備份，也不會跟著轉移到新手機（iPhone 放在鑰匙圈），換手機要重新配對。連到沒有配對功能的裝置（dragonpilot）時，即時畫面會提醒一次。
- **即時畫面的連線**：手機 Wi-Fi 短暫中斷時先等 5 秒讓它自己恢復，不會馬上重連。裝置一次只給一支手機看：另一支手機連上後，這支會顯示「另一支手機正在看即時畫面」並停下來，按「改在這支手機看」再接回來。實驗模式低速換成廣角鏡頭時不用重新連線（main-1.0.0.1 起；其他版本照舊重連）。
- **即時畫面上的按鈕**（TOP）：點右上角圖示切換實驗模式，點右下角圖示切換駕駛風格（跟車距離），點它左邊的油門錶切換個性化加速模式（依序為運動、普通、節能；設定裡選「預設」是關閉，不會顯示），跟裝置和方向盤上的切換同步。高架與平面重疊的路段會在右下角圖示上方出現「高架／平面」：亮的是地圖目前用的（白色是地圖自己判斷，綠色是駕駛選的），兩格都有外框時是地圖分不出在哪一條；點另一格就改用那條路的速限，離開該路段自動解除（裝置要有這個功能的 TOP 版本）。第一次點會要配對碼。
- **停等與起步提醒**：停下 3 秒後在車速下面顯示停了多久；停等時前車開走顯示「前車已起步」，前方原本受阻、後來淨空（模型預測 6 秒後會開到時速 18 公里以上，或想走的路徑超過 30 公尺，多半是轉綠燈）顯示「可能綠燈了」，並從手機喇叭響一聲（Android）。openpilot 控制中、踩著油門、P／R 檔不提醒。前車要停在 8 公尺內才算；綠燈每次停等只提醒一次。只是輔助，起步前請自己確認號誌和路況。開關在「設定 → 提醒」，存在這支手機。
- **背景執行**（Android，預設關閉）：打開後，切到其他 App（例如 Google 地圖）或關螢幕時不中斷連線，起步提醒音、路況語音和提示音照常播放，通知列會顯示「topview 背景執行中」；手機關閉 topview 的通知時不會在背景執行，設定頁會說明。比較耗電。斷線時只重連原本那台裝置，不搜尋網路。熄火或收不到資料 3 分鐘後自動停止，也可以在通知列按「停止」；停止後要再開 topview 才會繼續。
- **設定**：裝置語言（車機自己的語言，C3／C3X／C4，停車時才能改；TOP 要支援）、TOP 設定頁全部、車型、openpilot 常用開關、駕駛風格、速限設定、離線地圖（國家／州、下載、刪除；main-0.11.2）。名稱與說明依手機語言翻譯；行駛中不能改的項目會註明原因。順序由裝置決定：TOP `main-1.0.0.1` 起依用途分組（裝置、加減速與跟車、車輛、轉向與變換車道、彎道減速、速限、測速與取締、導航與路況、地圖資料、警示音量、手機連線），更早的 TOP 照裝置的分頁。一類一頁
- **軟體更新**（TOP `main-1.0.0.1` 起）：連上車機，有新版 TOP 就跳出提示，選「現在更新」「稍後」（下次開 App 再問）或「略過這一版」。手機自己查 TOP（查 APK 編譯來源那個帳號的 openpilot），車子發動中也查得到。**TOP `1.0.0.2` 起，裝置在開車時下載並準備好，下次開機就是新版**：不需要 comma power，隨時斷電都沒關係，下次開車接著做。進度以一行訊息留在 HUD 和各頁的下方，從下載中到「下載完成，將於下次啟動時進行系統更新」：有新的狀態就換掉舊的，點一下會清掉並跳到「更新」頁；openpilot 有警示時先讓給警示。新版要換系統（AGNOS）時多下載約 1 GB，用手機熱點時會先問。更早的 TOP 在車子發動中更新會先切到離線模式（請停好排入 P 檔），或要等熄火。更新時車機自己下載，完成後重開機換上；發動車子或下載失敗都不影響目前的版本。**topview 有沒有新版由手機自己查**，查的是這個 APK 編譯來源的 repo（tto1979 編的查 tto1979 的發布）：開 App 時和之後每小時查一次。除了行程以外，在哪一頁都會跳出提示。即時畫面（HUD）在熄火或停在 P 檔時才跳，不會在行駛中蓋住畫面：離開 P 檔就自動收起，下次停好再問。在 HUD 選「現在更新」會留在 HUD，裝置在背景下載。TOP 有新版時先提示 TOP，更新完再提示對應的 topview。「更新」分頁隨時可以檢查兩者。同一版重新發布也會提示；開發分支的新 commit 只列在這一頁，不跳提示
- **導航**（TOP 有導航的版本）：開關導航、貼 Google／Apple 地圖連結或輸入座標設定目的地（用地名搜尋要在裝置設定 Mapbox 金鑰）、最愛和最近的地點、Mapbox 金鑰（沒有 comma prime 時）、離線地圖狀態；行駛中也能用。即時畫面在有路線時，右上方顯示下一個轉彎、距離、路名、剩餘時間和距離（路線地圖不會傳到手機）。
- **測速點提示**（TOP `main-1.0.0.1` 起，選了台灣地圖）：固定測速點前約一分鐘出現速限牌，顯示它的速限並倒數距離，通過就消失；區間測速裡，牌子留到終點，並顯示平均車速和倒數的距離。新北市和臺中市警察常擺移動式測速的地點也會提示，標成「移動測速」，經過時不一定有人在測（設定裡的「移動測速提示」可以關）；不知道那裡的速限時，牌子是道路的速限（也不知道才是 `---`）。「速限牌」選「一直顯示」時，平常留著道路的速限，前方有測速點的那段路改顯示測速點的速限，通過後換回來；區間測速裡照樣是道路的速限，區間的速限不同就寫在平均車速後面（「66/70」）。跟車輔助等確認時，道路速限的牌子在閃，測速點的速限不同就寫在方框裡（「測速照相 60」）。車機用 TOP `main-1.0.0.1` 的話請用同時期的 topview：2026-12-25、26 自己從 `main` 編的版本還不認得移動測速，會寫成「測速照相」，不知道速限時顯示 0；正式版 0.2.1 以前沒有測速點提示，不受影響。闖紅燈照相，以及各縣市警察局公布的其他取締（車距、變換車道、禮讓行人、違規轉彎、標誌標線、違規停車等），另外用黃色方框顯示種類和距離（設定裡的「闖紅燈與科技執法提示」可以關）。沒有牌子時，速限輔助正在用的速限在「最大」框裡。語音由車機播放。設定裡有「速限牌」（測速點前／一直顯示）和「測速點語音」。Android 手機可以在「測速點語音」下面點**換成手機的台灣語音**：用手機的 Google 文字轉語音念好每一句，停車時傳進車機，之後車機自己播放（車機的 TOP 要支援）
- **國道即時路況**（TOP `main-1.0.0.1` 起，選了台灣地圖）：在國道上，即時畫面左下角顯示前方的車多、壅塞（多遠、時速、長度）、事故、封閉和占用車道的施工，和車機畫面相同。在設定或導航頁打開；資料由車機向高速公路局抓（不用金鑰），也可以在導航頁填自己的交通部 TDX 免費金鑰。只做顯示
- **前方車速驟降提醒**（國道即時路況打開後，在它下面設定，預設開）：前方 2 公里內的平均車速比你現在低 30 km/h 以上時，畫面中間顯示「前方車速驟降」和距離、時速 6 秒，並發出提示音（Android）；已經開進壅塞路段、車速還是快很多時再提醒一次。車速是交流道到交流道的平均，實際車尾可能更遠或更近，請自己看前車
- **路況語音播報**（Android，同上，預設開）：唸出前方的壅塞（5 公里前）、事故、散落物和災變（3 公里和 800 公尺前）、封閉（10 公里和 2 公里前）、占用車道的施工、故障車、管制和天候（2 公里前），每處每個距離只唸一次，兩句至少隔 10 秒；openpilot 有警示時先等它 6 秒。用手機的文字轉語音，從手機喇叭播放；手機不能唸中文時，車速驟降改用提示音。只用手機裡的離線語音（語音引擎有台灣中文時，只用台灣口音的）；沒有的話，可以打開「沒有離線語音時上網合成」，由手機的語音服務上網合成，播報的文字（路段和路況）會傳給它。先按「試聽」確認
- **從 Google 地圖分享目的地**（Android）：在 Google 地圖找到地點，按「分享」選 topview，確認後（可以看到分享的全部文字）就設成裝置的導航目的地；找到的地點跟分享的文字對不上時，會先給你看再設定（由裝置解析連結，不需要 Mapbox 金鑰）。
- **直立畫面**：行程與設定（含行程影片）把手機轉成直立就切換成直立版面（分頁移到下方、影片在分段上方），Android 關閉自動旋轉時也會跟著轉；回到即時畫面仍是橫向。iPad 維持橫向。
- 找裝置：先試上次的 IP，同時用 mDNS 找；3 秒內沒找到，就掃描手機所在的 Wi-Fi 或熱點網段（只試 port 5001），所以用手機熱點、裝置換了 IP 也找得到。還是找不到時可以直接輸入 IP，即時畫面也會用這個 IP。
- dragonpilot 的 dashy（port 5088）也能用，但沒有配對與整趟播放；第一次連線會先提醒沒有配對保護。
- 需要 Android 7.0 以上。

API 規格：TOP 的 `top/system/opview_api/README.md`。

## 架構

```
├── assets/
│   ├── logo.png                           # 來源圖示（產生所有 app icon）
│   ├── cars/                              # 車款插圖（scripts/update_car_pictures.py）
│   └── fonts/                             # 車機的字型（scripts/update_font.py）
├── scripts/
│   ├── build.sh                           # 建置腳本（Android/iOS）
│   ├── release.sh                         # 版本升級、標籤、推送（CI 自動發布）
│   ├── version_defines.sh                 # App 顯示的版本與 commit，給 flutter build
│   ├── update_font.py                     # 從 TOP 的 openpilot 取字型檔
│   ├── update_car_pictures.py             # 從插圖壓縮檔產生 assets/cars 和車款對照
│   ├── screenshots.sh                     # 產生比對用的截圖
│   ├── test_kotlin.sh                     # 不依賴 Android 的 Kotlin 測試
│   ├── check_apk.sh                       # CI 簽章前檢查 APK 是不是這個 commit 的
│   └── generate_icons.py                  # 從 logo.png 產生圖示
├── lib/
│   ├── main.dart                          # 進入點、橫向鎖定（行程與設定可直立）、沉浸模式
│   ├── app.dart                           # MaterialApp 外殼、生命週期（暫停/恢復）、自動跳出的提示
│   ├── common/
│   │   └── transformations.dart           # DEVICE_CAMERAS、rotFromEuler、matmul3x3
│   ├── selfdrive/ui/
│   │   ├── ui_state.dart                  # UIState ChangeNotifier，資料驅動更新
│   │   └── onroad/
│   │       ├── augmented_road_view.dart   # 主畫面、圖層堆疊、邊框、校準
│   │       ├── model_renderer.dart        # 路徑、車道線、道路邊緣、前車指示
│   │       ├── hud_renderer.dart          # 速度顯示、MAX 巡航框、頂部漸層
│   │       └── alert_renderer.dart        # 依嚴重程度著色的警示橫幅
│   ├── system/webrtc/
│   │   ├── webrtc_client.dart             # PeerConnection、H264 SDP 偏好、只收區網位址
│   │   └── webrtcd_api.dart               # POST /stream SDP 交換
│   ├── services/
│   │   ├── discovery.dart                 # 抽象裝置探索介面
│   │   ├── transport.dart                 # 抽象傳輸介面
│   │   ├── adapter.dart                   # 抽象遙測轉接介面
│   │   ├── connection_manager.dart        # 探索 → 傳輸 → 轉接 → UIState
│   │   ├── wake_lock_service.dart         # 螢幕常亮切換（platform channel）
│   │   └── impl/
│   │       ├── mdns_discovery.dart        # mDNS/NSD 自動探索（Bonjour）
│   │       ├── subnet_scan_discovery.dart # 掃描手機所在網段的 port 5001（熱點上 mDNS 常找不到）
│   │       ├── combined_discovery.dart    # 兩種探索同時進行
│   │       ├── webrtc_transport.dart      # WebRTC 影像 + 資料通道
│   │       └── cereal_adapter.dart        # }{ 分割、NaN 清理、JSON 解碼
│   ├── data/
│   │   └── models.dart                    # StreamRequest
│   └── top/                               # TOP 版加的部分
│       ├── l10n.dart                      # 中文與英文的文字
│       ├── theme.dart                     # 配色與車機字型
│       ├── version.dart                   # App 的版本與 commit
│       ├── api/
│       │   ├── device_api.dart            # TOP 的 opview API 與 dashy：行程、設定、導航；保存配對碼
│       │   ├── device_identity.dart       # 是不是配對過的那台、在不在同一個網路
│       │   ├── home_status.dart           # 車型、離線模式；車名和車身種類
│       │   ├── ssh_status.dart            # 這支手機的金鑰在車機上允許了沒
│       │   ├── update_status.dart         # TOP 的軟體更新，與搭配的 topview
│       │   ├── camera_voice_status.dart   # 車機上的測速點語音
│       │   └── answers.dart               # 檢查網路來的資料
│       ├── onroad/
│       │   ├── top_live.dart              # 連線前先問是不是 TOP，取得 HUD 設定
│       │   ├── top_state.dart             # TOP 的訊息
│       │   ├── top_hud.dart               # TOP 的 HUD：速限牌、測速點、轉彎、方向燈
│       │   ├── top_model.dart             # 前車與鎖定框
│       │   ├── top_controls.dart          # 即時畫面上的按鈕
│       │   ├── stop_go.dart               # 停等與起步：何時提醒
│       │   ├── stop_go_view.dart          # 停等與起步的畫面
│       │   ├── freeway.dart               # 國道前方路況
│       │   ├── freeway_box.dart           # 國道路況的方框
│       │   └── freeway_notices.dart       # 路況提醒，每處一次
│       ├── services/
│       │   ├── secrets.dart               # 配對碼與金鑰，不進備份
│       │   ├── reminders.dart             # 提醒的設定與聲音
│       │   ├── phone_voice.dart           # 把手機的台灣語音交給車機
│       │   ├── share_receiver.dart        # Android 的「分享」
│       │   ├── downloader.dart            # 下載檔案到手機
│       │   ├── phone_files.dart           # 從手機選照片或檔案、車子的照片
│       │   ├── phone_key.dart             # 這支手機的 SSH 金鑰
│       │   ├── device_ssh.dart            # SSH 連線到配對過的車機
│       │   ├── device_files.dart          # 車機的檔案（SFTP）
│       │   ├── settings_backup.dart       # 設定的備份與還原
│       │   ├── links.dart                 # 用手機瀏覽器開網頁
│       │   ├── github.dart                # GitHub 上的分支和標籤
│       │   ├── top_releases.dart          # 手機自己查 TOP 的新版
│       │   ├── topview_releases.dart      # 手機自己查 topview 的新版
│       │   ├── next_watch.dart            # 開車時準備的 TOP 進行到哪裡
│       │   └── update_prompts.dart        # 稍後或略過的更新
│       └── ui/
│           ├── device_page.dart           # 找裝置、分頁
│           ├── device_state.dart          # 各頁共用的設定和車機狀態
│           ├── home_view.dart             # 首頁：車型、車圖、快捷鍵、設定分類
│           ├── car_picture.dart           # 車子的插圖與照片
│           ├── car_pictures.dart          # 哪款車用哪張插圖（自動產生）
│           ├── routes_view.dart           # 行程清單
│           ├── route_page.dart            # 一趟行程：影片與下載
│           ├── section_page.dart          # 一類設定
│           ├── reminder_settings.dart     # 提醒的設定
│           ├── backup_page.dart           # 設定的備份與還原
│           ├── ssh_gate.dart              # 在車機上允許這支手機，再連線
│           ├── terminal_page.dart         # 終端機
│           ├── files_page.dart            # 檔案管理
│           ├── nav_view.dart              # 導航
│           ├── update_bar.dart            # 上面那個，一行訊息，在 HUD 和各頁下方
│           ├── update_page.dart           # 軟體更新
│           ├── update_prompt.dart         # 提示新版 TOP 或新版 topview
│           ├── pairing.dart               # 輸入配對碼
│           ├── share_destination.dart     # 把分享的地點設成目的地
│           ├── camera_voice_page.dart     # 換成手機的台灣語音
│           ├── freeway_reminders.dart     # 國道提醒的設定
│           └── orientation.dart           # 哪些頁面可以直立
└── test/                                  # *_test.dart：上面各部分的測試；golden/：截圖
```

## 建置

需要 Flutter 3.47 以上（CI 用的版本：`.github/actions/flutter/action.yml`）。

```bash
# 快速建置
scripts/build.sh           # Android（預設）
scripts/build.sh ios       # iOS（需要 macOS + Xcode）

# 或手動
flutter build apk --release $(scripts/version_defines.sh)
flutter build ios --release $(scripts/version_defines.sh)
```

## 發布

```bash
scripts/release.sh              # 升級修訂號（0.1.0 → 0.1.1）
scripts/release.sh minor        # 升級次版號（0.1.0 → 0.2.0）
scripts/release.sh major        # 升級主版號（0.1.0 → 1.0.0）
scripts/release.sh 0.3.0        # 指定版本號
```

此腳本會更新 `pubspec.yaml`、提交、建立標籤並推送。GitHub Actions CI 會自動建置 APK 並建立 GitHub Release。

## 平台說明

- **Android 手機/平板** — 直接可用
- **Android 車機** — Android 7.0 以上可用（`minSdk 24`）
- **iOS** — 每次推到 `main`，CI 都會編譯（不簽章），但沒有發布版：要用自己的 Xcode 編譯、簽章、安裝。要發布還缺隱私權資訊清單（`PrivacyInfo.xcprivacy`）和固定的 pod 版本（`Podfile.lock`）。目前還不能下載、沒有提醒音和語音、不能接收「分享」、不能背景執行
- **Android Auto / Apple CarPlay** — 不支援。兩個平台皆限制 app 為導航、媒體、訊息或電動車充電類別，並強制使用範本式 UI，無法自訂繪製畫面

## 分支

| 分支 | 說明 |
|------|------|
| `main` | 唯一的開發分支，所有修改都直接進這裡，測試和編譯也在這裡跑 |
| `release` | 發布當時的 `main`，不在這裡改東西 |

## 移植來源

| 來源 | 內容 |
|------|------|
| `openpilot/selfdrive/ui/` | UIState、augmented_road_view、model_renderer、hud_renderer、alert_renderer |
| `openpilot/common/transformations/` | 相機內參、rotFromEuler、view_frame_from_device_frame |
| `openpilot/system/webrtc/webrtcd.py` | POST /stream API、資料通道格式 |
| `dashy` | 影像縮放感知校準、H264 SDP 重寫、NaN 處理、}{ 分割、NSD 探索 |
| `sunnypilot`、`FrogPilot`、[herizon1054/opview](https://github.com/herizon1054/opview) | 起步提醒的構想與門檻、背景執行與提醒音在實機上的經驗；車速驟降提醒與路況語音播報的構想（opview） |

## 授權條款

請參閱 [LICENSE](LICENSE)。

`assets/cars` 的車款插圖由 Muse 繪製。車名與廠徽屬於各車廠，只用來表示是哪一款車。

# 系統限制與類似產品

2026-12-24 查證。「實測」是在測試用的 Mac 上跑過，「文件」是官方資料的說法，其他另外註明。

## 通話聲音

- **iOS 不提供其他 App 的通話聲音**，包括一般電話和 LINE；Apple 工程師在論壇明確回答不行。[Apple 論壇](https://developer.apple.com/forums/thread/841340)
- **macOS 14.2 以上可以擷取其他 App 的輸出聲音**（Core Audio tap），使用者自己的聲音另外從麥克風收。第一次使用時，系統會要求授權。[Apple 文件](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps)
- **LINE 桌面版 9.10.1 有獨立的通話程式** `jp.naver.line.mac.LineCall`，系統會公開它有沒有在用麥克風（實測）。目前只看過沒通話時的狀態是「未使用」，還沒看過通話時的變化。
- **LINE 還有 CallCue 沒在看的聲音程式**（2026-12-31 實測，9.10.1，沒有通話）：`LINE.MediaService` 在約兩分鐘內每次取樣都回報輸出執行中，`LINE.AudioService` 也在清單裡，但沒有在用。兩個的 bundle ID 都不是 `jp.naver.line.mac` 開頭，所以 CallCue 不看也不收它們的聲音；同時間 `jp.naver.line.mac` 和 `jp.naver.line.mac.LineCall` 都沒有在用。先不把 `LINE.MediaService` 加進來，否則會一直判斷成還在通話。通話時由哪個程式播放對方的聲音，還沒實測。
- **擷取其他 App 的聲音並即時轉文字可行**（實測）：用 `afplay` 播放合成語音，CallCue 收到聲音並轉成台灣國語，約定的日期、時間、地點都正確，只漏了開頭的「喂」。
- **沒有系統錄音權限時不會報錯，只會收到無聲**（實測）。
- **重新打包後，系統錄音的權限沒有再問**（2026-12-31 實測六次，自我測試每次都馬上收到聲音）。

## 語音辨識和本地模型

- 測試用的 Mac（Mac mini M4、24 GB、macOS 27.0.1，測試當時是 Xcode 26.2）已裝好台灣國語 `zh_TW` 的語音辨識模型，也能用 Apple 的本地模型（實測）。
- 判斷準確度見[實驗結果](../../experiments/plan-detection/)。

## 動態島

- 畫面要放在 iPhone App 的 Widget extension。[Apple 文件](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities)
- 動態島上可以放按鈕，不用打開 App 就能執行。[Apple 文件](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities)
- 一次最多顯示 8 小時；縮小時要長按才會展開。
- iOS 17.2 起可以由推播啟動。[Apple 文件](https://developer.apple.com/documentation/activitykit/starting-and-updating-live-activities-with-activitykit-push-notifications)
- App 在背景時直接啟動，有開發者回報會失敗；由捷徑在背景叫醒 App 再開啟的做法，還沒實測。

## 行事曆

- 只有新增權限時，App 讀不到任何行程，包括自己加的，也看不到使用者有哪些行事曆。[Apple 文件](https://developer.apple.com/documentation/eventkit/accessing-the-event-store)

## 類似產品

| 產品 | 做法 | 跟 CallCue 的差別 |
|---|---|---|
| [ixi-O](https://news.lguplus.com/22049)（韓國 LG U+） | 偵測通話中的日期，跳出建議，確認後加入行事曆 | [限特定韓國電信用戶](https://www.moket.kr/tools/ixi-o)，要設成預設通話 App |
| [Pixel Call Notes](https://blog.google/products-and-platforms/devices/pixel/calling-updates-pixel-10/) | 掛斷後建議行程，一鍵加入 | [支援地區](https://support.google.com/phoneapp/answer/15257579?hl=en)沒看到台灣 |
| [iPhone Call Context](https://support.apple.com/en-us/127797)（iOS 27） | 打給店家時，依對方號碼顯示相關資料 | 不是根據談話內容 |
| iPhone 內建通話錄音 | 錄音並轉成逐字稿，[支援台灣國語](https://www.apple.com/ios/feature-availability/) | 只適用一般電話 |

## 還沒實測

- 能不能乾淨地收到 LINE 桌面版裡對方的聲音，以及聲音由哪個程式播放
- 通話開始和掛斷時，`LineCall` 的麥克風狀態會不會跟著變
- 通話中插拔或切換真的耳機後，雙方能不能自動接回來
- 真實通話的準確度，包括雜音、搶話和中英夾雜
- 麥克風和行事曆的權限：還沒問過，所以也不知道重新打包後會不會重問
- [ADR-0006](../adr/0006-dynamic-island-via-shortcuts.md) 列出的動態島項目

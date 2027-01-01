# Mac／iPhone 開發守則

寫或審查 CallCue 的程式前先讀，不管改哪裡；還要讀哪一份，看 [CLAUDE.md](../CLAUDE.md#改什麼就讀什麼) 的表。每條都附來源；標「經驗談」的來自開發者文章，不是 Apple 的保證。2026-12-24 整理。

## 動手前

- **先對 SDK，再對文件。** 線上文件和安裝的 Xcode 版本可能不同。用 `xcrun --show-sdk-path` 找到 SDK，搜尋 `.swiftinterface` 或標頭檔確認。
- **只要最少的權限**，並在 Info.plist 用白話寫清楚用途。

## 架構

- **邏輯和硬體分開。** 狀態、日期、文字處理放在 `CallCueCore`，不碰麥克風、LINE 或畫面，才能用一般測試驗證。收音和畫面只做薄薄一層。資料夾和依賴方向見 [architecture.md](architecture.md)。
- **停止聽之後，最後幾個字還會晚一點到。** 要用整通文字的，例如摘要和建議，先用 `ListeningSession.finishedParts()` 等辨識收尾，最多等 10 秒。（用虛構通話實測）
- **不引入第三方套件**，除非 Apple 框架做不到。要加時先說明理由。
- **腳本用什麼寫：** 讀資料或等待的用 Python，只用標準函式庫，要能用 Xcode 附的 Python 3.9 跑；照順序跑幾個指令的用 zsh；要跑 App 自己的程式的用 Swift。

## Swift 並行

- 用 Swift 6 語言模式，資料競爭在編譯時就擋下。
- 畫面和狀態用 `@MainActor` 明確標在主執行緒上，真的要並行的才用 `@concurrent` 或 actor 移出去。[Swift 6.2](https://swift.org/blog/swift-6.2-released/)
- **不要把專案的預設隔離改成 MainActor。** 音訊回呼會跟著被當成主執行緒的程式，在音訊執行緒執行時就會當掉。
- **一組工作裡有一個失敗就要馬上處理時，用 `for try await _ in group {}`。** `waitForAll()` 會等全部做完才丟出錯誤，通話中就看不到辨識失敗。（用小程式實測）
- `@unchecked Sendable` 和 `nonisolated(unsafe)` 是最後手段，旁邊要註明為什麼安全。

## 存檔

- **同時只能開一個 CallCue，用檔案鎖擋住第二個。** 兩個一起存會互相蓋掉，已加入的建議可能又跑回來。測試模式只用記憶體，不碰使用者的清單。（實測）
- **讀不到和看不懂要分開處理。** 讀不到就保留檔案、也不再寫入；看不懂就刪掉並告訴使用者，因為裡面可能有原句。（實測）
- **等權限視窗的時候，清單可能已經變了。** 回來後要再確認那則建議還在，才寫行事曆。（實測）

## 權限和簽章

- 系統錄音要在 Info.plist 放 `NSAudioCaptureUsageDescription`，麥克風放 `NSMicrophoneUsageDescription`。
- **用固定的開發憑證簽章。** 系統用簽章認 App；沒簽或每次不同，權限視窗可能不出現，或一直重問。（[經驗談](https://dgrlabs.co/blog/2026-04-25-capturing-system-audio-on-macos-in-2026.html)）
- **憑證在，簽章仍可能失敗**（`errSecInternalComponent`）：鑰匙圈還沒允許使用私鑰。在終端機執行一次打包腳本，輸入密碼後用滑鼠按「永遠允許」，之後就不再問（實測）。「允許」只算一次；輸入密碼後按 Enter 看起來等於「允許」（從系統 log 推測，還沒實測）。
- **簽章失敗不一定是私鑰的問題。** 打包在簽章途中被中斷，會留下 `CallCue.cstemp`，下一次簽章就出現 `invalid or unsupported format for signature`。打包腳本會先刪掉上次的產物。（實測）
- **從 Finder 或 `open` 啟動 App。** 直接在終端機執行裡面的程式，權限可能算到終端機頭上。
- 權限視窗一律由人來按，AI agent 不代按。

## 畫面

- **背景工作從 App 啟動時開始，不要綁在視窗的 `.task`。** 視窗可能沒被建立，工作就完全不會跑。（實測）
- **要叫出已經在執行的 CallCue，就用 `NSWorkspace` 再打開它一次。** 關掉的視窗會重新出現；`activate()` 只會把 App 帶到前面。（再打開一次是實測，`activate()` 沒有測）
- **要讓視窗到別的 App 前面又不搶鍵盤，沒開就先 `openWindow`，再一律 `orderFrontRegardless()`，不要 `activate()`。** 被別的 App 完全蓋住的視窗，`isVisible` 仍是 true，所以不能只看它。視窗沒建立過、關掉、縮到 Dock、被蓋住或 App 被隱藏時都有效。（實測；被蓋住的情況，是在螢幕沒鎖時看系統回報的視窗順序確認的。LINE 全螢幕時還沒實測）
- **會換行的文字放進 `NavigationSplitView` 時，要給那一欄最小寬度。** 否則系統用很窄的寬度算高度，內容會比視窗高，上面的按鈕被切掉。（實測）

## 隱私

- 用系統的 `Logger`，內容只放固定文字和數字。逐字稿、對方名稱、原句和裝置名稱（常有人名）都不進 log。錯誤只記步驟和代碼。通話後還要查的用 `notice` 或 `error`；`info` 幾分鐘後就不見了。看紀錄：`/usr/bin/log show --last 1h --predicate 'subsystem == "CallCue" && process == "CallCue"'`，沒寫 `process` 就會混進模擬通話的紀錄（舊版的 [experiments/call-flow](../experiments/call-flow/) 還會寫）。[Apple](https://developer.apple.com/documentation/os/generating-log-messages-from-your-code)

- **複製到剪貼簿時，用 `prepareForNewContents(with: .currentHostOnly)`**，否則文字會傳到使用者的其他裝置。這個限制沒有公開的方法可以讀回來，但系統會記下 `MakeGenerationLocalOnly`，用 `/usr/bin/log show --info` 看得到。（實測；沒有用第二台裝置試）
- **在 zsh 腳本或 `zsh -c` 裡看紀錄，要寫 `/usr/bin/log`。** 只寫 `log` 會變成 zsh 自己的指令，只得到 `too many arguments`。一般的終端機視窗沒有這個問題。（實測）

## 測試

`Packages/CallCueCore/Tests/` 裡已有的留著。維護者決定開始寫新的時，再照下面做：

- 新測試用 Swift Testing（`@Test`、`#expect`），同一規則的多種情況用參數化測試。[Apple](https://developer.apple.com/documentation/testing/parameterizedtesting)
- 日期測試固定「今天」和時區，結果不能隨執行日期改變。
- 收音無法只靠單元測試：先用合成語音跑通整條路，再打真實電話驗收。

## GitHub 上的檢查

設定在 `.github/workflows/ci.yml`。

- **紅燈但一個步驟都沒跑，是排不到機器，不是程式有錯。** 等 15 分鐘後會出現「The job was not acquired by Runner of type hosted」（實測）。`scripts/wait-for-check.py` 會自己重跑，最多三次。不要換成要付費的 `xcode-27-xlarge`。（[已知問題](https://github.com/actions/runner-images/issues/15616)）
- **Xcode 版本要指定。** 機器預設是 27.1，所以用 `DEVELOPER_DIR` 選 27.3。
- **最低系統版本先維持 27.0。** 機器是 macOS 27.0.1，設得比它高時，[測試會載入失敗](https://github.com/actions/runner-images/issues/15597)。

## 完成前

- 改到收音或權限時，也試拒絕權限和沒有裝置的情況。
- 有畫面時，確認深色模式、只用鍵盤、VoiceOver 都能操作。[Apple](https://developer.apple.com/documentation/accessibility/performing-accessibility-testing-for-your-app)

App Store 上架、公證和隱私清單目前用不到；要給別人使用時再補。

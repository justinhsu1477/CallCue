# Mac／iPhone 開發守則

寫或審查 CallCue 的 Swift 程式前先讀。每條都附來源；標「經驗談」的來自開發者文章，不是 Apple 的保證。2026-12-24 整理。

## 動手前

- **先對 SDK，再對文件。** 線上文件和安裝的 Xcode 版本可能不同。用 `xcrun --show-sdk-path` 找到 SDK，搜尋 `.swiftinterface` 或標頭檔確認。
- **`AnalyzerInputConverter` 在 Xcode 27.3 的 SDK 裡已經有了**（macOS 27 以上），可以把聲音轉成辨識要的格式。目前還是用自己寫的 `SpeechFormatConverter`，還沒換、也還沒實測。
- **只要最少的權限**，並在 Info.plist 用白話寫清楚用途。

## 架構

- **邏輯和硬體分開。** 狀態、日期、文字處理放在 `CallCueCore`，不碰麥克風、LINE 或畫面，才能用一般測試驗證。收音和畫面只做薄薄一層。資料夾和依賴方向見 [architecture.md](architecture.md)。
- **不引入第三方套件**，除非 Apple 框架做不到。要加時先說明理由。

## Swift 並行

- 用 Swift 6 語言模式，資料競爭在編譯時就擋下。
- 畫面和狀態用 `@MainActor` 明確標在主執行緒上，真的要並行的才用 `@concurrent` 或 actor 移出去。[Swift 6.2](https://swift.org/blog/swift-6.2-released/)
- **不要把專案的預設隔離改成 MainActor。** 音訊回呼會跟著被當成主執行緒的程式，在音訊執行緒執行時就會當掉。
- **一組工作裡有一個失敗就要馬上處理時，用 `for try await _ in group {}`。** `waitForAll()` 會等全部做完才丟出錯誤，通話中就看不到辨識失敗。（用小程式實測）
- `@unchecked Sendable` 和 `nonisolated(unsafe)` 是最後手段，旁邊要註明為什麼安全。

## 即時收音

- **音訊回呼裡只複製資料並交出去。** 轉格式、辨識、更新畫面都在別處做，回呼慢了就會掉音。
- **「成功」不代表有聲音。** 沒有系統錄音權限時不會報錯，只會收到無聲。所以要量音量，一直無聲就提示使用者檢查權限。（經驗談：[1](https://github.com/jluster96/vibescribe/issues/25)、[2](https://dgrlabs.co/blog/2026-04-25-capturing-system-audio-on-macos-in-2026.html)）
- **聚合裝置要有真正的輸出裝置當主裝置**，只放 tap 會收到無聲。（[經驗談](https://dgrlabs.co/blog/2026-04-25-capturing-system-audio-on-macos-in-2026.html)）
- **一直無聲也可能只是對方還沒講話。** 系統只回報輸出有沒有在執行，不會說裡面是不是無聲，所以提示只說「如果對方已經在講話」才檢查權限。LINE 通話中的輸出狀態還沒實測。
- **讀不到狀態不等於沒在通話，但也不能一直聽下去。** 只有認得的 LINE 程式讀取失敗才算「不知道」；已經從系統清單消失的，和從沒認出是 LINE 的，都跳過。超過 30 秒沒看到通話還在，就關掉收音、保留文字，等這通結束才會再自動聽；手動開始的不受限。（規則用假裝置測過；程式結束後立刻從清單消失是實測）
- **自己建的聚合裝置也會被列成輸入裝置。** 沒接麥克風時，系統會把它當成預設麥克風，`AVAudioEngine` 接著直接當掉。開麥克風前先排除它。沒裝過 tap 時，收尾也不要碰 `inputNode`。（實測當掉的是開麥克風；收尾是照同樣原因預防）
- **交給音訊框架的回呼，要在 `@MainActor` 以外的地方建立**，否則在音訊執行緒執行時會當掉。
- **macOS 27 起 `installTap` 已淘汰**，改用 `installAudioTap`。它會丟出錯誤，回呼收到的是唯讀的緩衝區。（只用記憶體裡的資料確認過複製結果相同，還沒用真的麥克風實測）
- **格式用讀的，不要寫死。** 取樣率和聲道會隨耳機改變。
- **tap 自己說的取樣率可能是錯的。** 接藍牙耳機時它說 48000 Hz，聲音其實以 16000 或 24000 Hz 送來，文字就變成亂碼或完全沒有。（[別人的回報](https://github.com/silverstein/minutes/issues/1165)）所以改讀聚合裝置最後一個輸入串流的格式，再用 `RateCheck` 數每秒真的收到多少，不合就用數出來的。開頭約 1 秒會先等確認再送去辨識，最多等 3 秒，不會漏。（用標錯取樣率的合成語音測過，真的耳機還沒實測）
- **掉了幾塊聲音，看起來也像取樣率變低。** 44100 只比 48000 少 8%，每秒掉一塊 4096 個取樣就會看錯。真的變了，每一小段都會變長；掉聲音只有幾段變長。所以平均和中位數都符合才算。（用模擬的掉失、空檔和時間誤差測過）
- **多聲道要自己混成一個聲道。** `AVAudioConverter` 把兩個聲道轉成一個時只留左邊，三個以上會變成無聲。混音後的音量跟最大聲的聲道一樣，不能取平均，否則只有一個聲道有聲音時會太小聲。（實測）
- **有聲音不代表聽得懂。** `SignalWatch` 看到大約 20 秒像說話的聲音卻沒有任何文字，就提示使用者。（用合成的雜音實測）
- **`mach_absolute_time` 在 Mac 睡眠時會停。** 它適合對齊聲音，但要算「隔了多久」就用 `ContinuousClock`。
- **收尾要成對**：停止、移除回呼、銷毀聚合裝置、銷毀 tap，中途失敗也一樣要收。[Apple](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps)
- **換裝置時收音會停，但不會報錯。** `AVAudioEngine` 在取樣率或聲道改變時會自己停下（標頭檔寫明），聚合裝置則綁著開始時的輸出裝置。所以每半秒檢查一次預設裝置，也看聲音有沒有持續送來；變了就關掉重開，間隔逐次拉長到 4 秒，避免一直快速重開。（規則用假裝置測過，真的耳機還沒實測）
- **`kAudioAggregateDeviceTapAutoStartKey` 設成 false。** 設成 true 時，要等 App 發出第一個聲音才開始送資料（標頭檔寫明），分不出是對方安靜還是裝置壞了。（設成 false 後用合成語音確認收得到聲音）
- 要處理的情況：沒有麥克風、中途換耳機、LINE 中途關閉、使用者拒絕權限。

## 語音辨識

- 先用 `AssetInventory` 確認台灣國語模型已安裝，再打開麥克風。模型裝好時約 0.2 秒（實測）。語言不支援就不重試，下載失敗才重試。
- 一個 `SpeechAnalyzer` 一次只能處理一路聲音，所以雙方各用一個。[Apple](https://developer.apple.com/documentation/speech/speechanalyzer)
- **每句的時間看第一個字，不看整段結果。** 結果的 `range` 會把前面的安靜也算進去，6.5 秒才講的話標成 1.6 秒，雙方的順序就會錯。改用 `audioTimeRange` 後誤差在 0.1 秒內。（用合成語音實測）
- **一段結果可能包含好幾句，字和字之間卻看不到空檔。** 停頓會算進標點或下一個字，例如「那」長達 1.4 秒。`PauseSplit` 用多出來的時間推算停頓，估計有 0.7 秒才切開；合成語音裡逗號最長 0.66 秒，所以不能再低。
  - 停頓只是估計。用三種合成聲音各念 4 組句子，停 1.5 秒以上時，插進來的「好」都排對；停 0.8 到 1 秒時約六成排對。真人說話還沒實測。
  - 「禮拜…五」和「12 月…25 號」中間沒有句號就不切。辨識自己加了句號時會切成兩行；日期計算本來就讀不懂中間有句號的日期，所以結果一樣。
  - 兩個數字中間沒有標點時分不出是不是同一個，例如「3 點…5 個人」，所以不切。
  - 英文每個字母最多算 0.15 秒（實測慢速約 0.14 秒）。逐字母念的「KTV」比較久，可能算出太長的停頓。
- **雙方共用裝置蓋在聲音上的時間（host time）。** 中間有缺漏時，用 `bufferStartTime` 告訴辨識真正的開始時間。前後重疊的聲音不能送進去。[Apple](https://developer.apple.com/documentation/speech/analyzerinput/init(buffer:bufferstarttime:))
- 結束時要呼叫 finish，否則結果串流不會停，最後一句也可能收不到。

- **清除文字後要重新開始辨識。** 句子還沒講完時，辨識器每次都送出整句，剛清掉的字會再出現。每個字的時間只是估計，不能靠它過濾。（用合成語音實測）

## 存檔

- **同時只能開一個 CallCue，用檔案鎖擋住第二個。** 兩個一起存會互相蓋掉，已加入的建議可能又跑回來。測試模式只用記憶體，不碰使用者的清單。（實測）
- **讀不到和看不懂要分開處理。** 讀不到就保留檔案、也不再寫入；看不懂就刪掉並告訴使用者，因為裡面可能有原句。（實測）
- **等權限視窗的時候，清單可能已經變了。** 回來後要再確認那則建議還在，才寫行事曆。（實測）

## 判斷約定

- **模型只回報「哪幾句在講這個約定」，日期和時間由程式從這幾句計算。** 請模型指出「時間在第幾句」時，它會漏掉，或把「七點」的 7 當成句號。（實測）
- **模型給的地點要在逐字稿裡找得到才用。** 它會把時間填進地點欄。（實測）
- **提示裡提到的字會影響答案。** 標題說明改成「用對話裡的動詞加受詞」後，「羽球比賽」才變回「打羽球」。（實測）
- **日期只存年月日，一律用西曆算。** 存成時間點的話，換時區就會差一天；跟著系統曆法算，民國曆會算錯。（實測）
- **聽不準就不給日期，或讓使用者選。** 已經過去的日子不往後推成明年；同一個約定講到不同日子或時間時，只有清楚的「改到禮拜天」「改八點」才直接採用新的，其他都請使用者選。
- **「改到」不一定是在改這個約定。** 「不要改到」「我的會改到明天」都不算，問句要對方下一句答應才算。（實測）
- **「一點」多半是「一些」。** 「便宜一點」「第一點」都不是時間，前面有「下午」或日期才算數。（實測）
- 模型丟出的錯誤可能帶有對話內容，所以不顯示也不記錄原始錯誤。
- 本地模型一次最多讀 8192 個 token（實測讀到的數值）。太長的通話目前只會顯示說明，還沒做分段。

## 權限和簽章

- 系統錄音要在 Info.plist 放 `NSAudioCaptureUsageDescription`，麥克風放 `NSMicrophoneUsageDescription`。
- **用固定的開發憑證簽章。** 系統用簽章認 App；沒簽或每次不同，權限視窗可能不出現，或一直重問。（[經驗談](https://dgrlabs.co/blog/2026-04-25-capturing-system-audio-on-macos-in-2026.html)）
- **憑證在，簽章仍可能失敗**（`errSecInternalComponent`）：鑰匙圈還沒允許使用私鑰。在終端機執行一次打包腳本，輸入密碼後用滑鼠按「永遠允許」，之後就不再問（實測）。「允許」只算一次；輸入密碼後按 Enter 看起來等於「允許」（從系統 log 推測，還沒實測）。
- **簽章失敗不一定是私鑰的問題。** 打包在簽章途中被中斷，會留下 `CallCue.cstemp`，下一次簽章就出現 `invalid or unsupported format for signature`。打包腳本會先刪掉上次的產物。（實測）
- **不測收音或權限的工作，用 `check.sh` 編出的未簽章 App 就好**，在 `.build/check-app/Build/Products/Debug/CallCue.app`，不需要打包簽章。
- **從 Finder 或 `open` 啟動 App。** 直接在終端機執行裡面的程式，權限可能算到終端機頭上。
- 權限視窗一律由人來按，AI agent 不代按。

## 畫面

- **背景工作從 App 啟動時開始，不要綁在視窗的 `.task`。** 視窗可能沒被建立，工作就完全不會跑。（實測）

## 隱私

- 用系統的 `Logger`，內容只放固定文字和數字。逐字稿、對方名稱、原句和裝置名稱（常有人名）都不進 log。錯誤只記步驟和代碼。通話後還要查的用 `notice` 或 `error`；`info` 幾分鐘後就不見了。看紀錄：`log show --last 1h --predicate 'subsystem == "CallCue"'`。[Apple](https://developer.apple.com/documentation/os/generating-log-messages-from-your-code)

## 測試

**前期先不寫新的測試**（2026-12-24 決定），改用實際執行來驗證。`Packages/CallCueCore/Tests/` 裡已有的留著。維護者決定開始寫時，再照下面做：

- 新測試用 Swift Testing（`@Test`、`#expect`），同一規則的多種情況用參數化測試。[Apple](https://developer.apple.com/documentation/testing/parameterizedtesting)
- 日期測試固定「今天」和時區，結果不能隨執行日期改變。
- 收音無法只靠單元測試：先用合成語音跑通整條路，再打真實電話驗收。

## GitHub 上的檢查

設定在 `.github/workflows/ci.yml`。

- **紅燈但一個步驟都沒跑，是排不到機器，不是程式有錯。** 等 15 分鐘後會出現「The job was not acquired by Runner of type hosted」（實測）。用 `gh run rerun <run id>` 重跑，不要換成要付費的 `xcode-27-xlarge`。（[已知問題](https://github.com/actions/runner-images/issues/15616)）
- **Xcode 版本要指定。** 機器預設是 27.1，所以用 `DEVELOPER_DIR` 選 27.3。
- **最低系統版本先維持 27.0。** 機器是 macOS 27.0.1，設得比它高時，[測試會載入失敗](https://github.com/actions/runner-images/issues/15597)。

## 完成前

1. 跑 `scripts/check.sh`：建置沒有警告、已有的測試沒壞、格式正確、`CallCueCore` 沒有引入不該用的框架。
2. 實際打開 App 跑過改到的流程，包括拒絕權限和沒有裝置的情況。
3. 有畫面時，確認深色模式、只用鍵盤、VoiceOver 都能操作。[Apple](https://developer.apple.com/documentation/accessibility/performing-accessibility-testing-for-your-app)
4. 回報時分清楚「測過」和「還沒測」。

App Store 上架、公證和隱私清單目前用不到；要給別人使用時再補。

# 專案架構

新程式該放哪裡，以這份為準。先看表，再動手。

## 資料夾

```
CallCue/
  CallCue.xcodeproj/     Xcode 專案；Apps/Mac 裡的檔案會自動加入，不用手動登記
  Apps/
    Mac/                 Mac App
      App/               啟動點、App 生命週期、SelfTest、SampleTest
      Listening/         偵測通話、收音、語音辨識，以及控制它們的 session
      LocalModel/        檢查 Apple 的本地模型能不能用
      PlanDetection/     用本地模型從逐字稿找約定
      LinePicking/       用本地模型從逐字稿挑重要的句子
      Suggestions/       建議的流程、待處理清單的存檔、範例對話
      Summary/           摘要的流程：開始、一組一組列出、取消
      Calendar/          把約定寫進行事曆
      UI/                視窗、選單列畫面和按鈕
      Support/           Info.plist
  Packages/
    CallCueCore/         純邏輯和它的測試，不碰畫面和硬體
  scripts/               check.sh（檢查）、try-app.sh（打開沒簽章的 App）、build-app.sh（打包）、one-build-at-a-time.sh（建置排隊）、wait-for-check.py（等 GitHub 的檢查）、check-private-info.sh（找私人資訊）、hooks/（push 前檢查）
  docs/                  文件
  experiments/           實驗、準確度的評分、日期規則的檢查和模擬通話，App 不會用到
```

## 每個資料夾能放什麼

| 資料夾 | 放 | 不放 |
|---|---|---|
| `Apps/Mac/App` | 把各部分接起來的程式 | 規則、畫面細節 |
| `Apps/Mac/Listening` | Core Audio、麥克風、Speech、聽的開始和結束 | SwiftUI 畫面 |
| `Apps/Mac/PlanDetection` | FoundationModels 的兩個問題、提示和錯誤說明 | 日期和時間的計算 |
| `Apps/Mac/LinePicking` | FoundationModels 的提示，和一次讀一組句子的問法 | 要補哪些句子、怎麼分組 |
| `Apps/Mac/LocalModel` | 模型能不能用，和不能用的說明 | 任何提示 |
| `Apps/Mac/Suggestions` | 掛斷後的流程、加入和忽略、待處理清單的存檔 | SwiftUI 畫面、EventKit、FoundationModels |
| `Apps/Mac/Summary` | 摘要的開始、進度和取消，只留在記憶體 | SwiftUI 畫面、FoundationModels、存檔 |
| `Apps/Mac/Calendar` | EventKit | 要不要加入的判斷 |
| `Apps/Mac/UI` | SwiftUI 畫面、畫面文字、只跟畫面有關的狀態 | Core Audio、Speech、判斷規則 |
| `Packages/CallCueCore` | 狀態、日期、文字處理的規則 | Foundation 以外的框架 |

`CallCueCore` 的限制由 `scripts/check.sh` 檢查。其他幾項要靠寫和審查的人自己守。

## 誰可以用誰

```
App ──> UI ──> Listening、Suggestions、Summary ──> CallCueCore
App ──> PlanDetection、LinePicking ──> LocalModel、CallCueCore
App ──> Calendar ──> CallCueCore
```

箭頭只能往右，也可以跳過中間。`Listening` 不能用 `UI` 的東西，`CallCueCore` 不能用 `Apps/` 的任何東西。

`Listening`、`Suggestions`、`Summary`、`PlanDetection`、`LinePicking` 和 `Calendar` 彼此不互相用。`Suggestions` 需要的找約定和寫行事曆，和 `Summary` 需要的挑句子，都由 `App` 傳進去。`ListeningSession` 重新開始聽或清除文字時，也由 `App` 接到 `Summary`，把摘要一起丟掉。

`Listening` 裡有兩個主角：`CallMonitor` 決定什麼時候聽，`ListeningSession` 負責聽並保管這次的逐字稿。它們屬於 App，不屬於視窗，所以關掉視窗後照常運作。

## 新程式放哪裡

還沒有的資料夾，等真的要放第一個檔案時才建。

| 要做的事 | 階段 | 位置 |
|---|---|---|
| 改收音、通話偵測、語音辨識 | 1 | `Apps/Mac/Listening/` |
| 改視窗、按鈕、文字 | 1 | `Apps/Mac/UI/` |
| 不需要畫面和硬體的規則 | 都有 | `Packages/CallCueCore/` |
| 從原句計算日期和時間（[ADR-0004](adr/0004-code-computes-dates.md)） | 2 | `Packages/CallCueCore/` |
| 約定和建議的資料、待處理清單的規則 | 2 | `Packages/CallCueCore/` |
| 用 FoundationModels 從逐字稿找約定 | 2 | `Apps/Mac/PlanDetection/` |
| 用 FoundationModels 挑重要的句子（[ADR-0007](adr/0007-show-the-lines-that-matter.md)） | 2 | `Apps/Mac/LinePicking/` |
| 怎麼分組、補上回答和拒絕、拿掉招呼的規則 | 2 | `Packages/CallCueCore/` |
| 用 EventKit 寫入行事曆（[ADR-0005](adr/0005-write-only-calendar-access.md)） | 2 | `Apps/Mac/Calendar/` |
| 建議的流程、待處理清單存檔 | 2 | `Apps/Mac/Suggestions/` |
| 摘要的流程 | 2 | `Apps/Mac/Summary/` |
| 建議視窗、選單列清單、摘要畫面 | 2 | `Apps/Mac/UI/` |
| iPhone App | 3 | `Apps/iPhone/`，新的 target |
| 動態島畫面（[ADR-0006](adr/0006-dynamic-island-via-shortcuts.md)） | 3 | `Apps/iPhoneWidget/`，新的 target |

`PlanDetection` 和 `Calendar` 都可以用 `CallCueCore`，但彼此不互相用，也不用 `UI`。由 `App` 把它們接起來。

## 什麼時候拆新的 package

只有 Mac 和 iPhone 兩個 App **都**要用同一段程式時才拆。例如階段 3 兩邊都要寫行事曆，那時再把 `Calendar` 移到 `Packages/`。只有一邊用就留在 `Apps/`。

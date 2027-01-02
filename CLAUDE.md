# CallCue

講完 LINE 電話後，建議把約定加入行事曆的個人工具。範圍、規則和階段以 [README.md](README.md) 為準。

## 階段

做到哪裡，看 [README.md](README.md) 的「Status」。「Three stages」的完成條件達到後，先回報結果，等維護者同意再進下一階段，並更新「Status」。

AI agent 自己做技術選擇，並用白話說明。只有產品行為、隱私、花錢、很難回頭的步驟，才問維護者。

## 每次工作的流程

1. 照[下面的表](#改什麼就讀什麼)讀文件。踩到新的坑，當下就補進那一份。哪一條已經有工具會檢查，就拿掉；別人可能會改回去的，留下原因。
2. 改之前看 [docs/known-problems.md](docs/known-problems.md) 有沒有相關的。修好就刪掉那一行；發現小問題就加一行，不要只寫在回報裡。
3. 做最小的修改。
4. 跑 `./scripts/check.sh`，全部通過才算完成。
5. 打開 App，跑過改到的流程。一般用沒簽章的（`./scripts/try-app.sh`），改到收音或權限才打包簽章的。
6. 開 pull request 時，說明裡留一行寫跑了哪些工具、交出去之前哪個紅過，例如 `Tools: check.sh (red: format), try-app.sh`。GitHub 上的檢查變綠燈才算完成，可以用 `./scripts/wait-for-check.py` 等（通常 2 分鐘），排不到機器時它會重跑。紅燈就看那次執行的 log，修好再 push。
7. 用白話繁體中文回報：改了什麼、測了什麼、什麼還沒測、自己決定了什麼、哪些原因是猜的。

## 改什麼就讀什麼

寫或審查程式和腳本，都先讀 [docs/engineering.md](docs/engineering.md)，再照這張表。沒列到的，例如 `scripts/` 和 `.github/`，不用再讀別的規則。ADR 在 [docs/adr/](docs/adr/)。

| 要改的 | 另外讀 |
|---|---|
| 使用者會看到的行為，不管在哪裡 | [README.md](README.md) 的規則和範圍 |
| 通話偵測、收音、語音辨識：`Apps/Mac/Listening/`，`CallCueCore` 的 `CallTracker`、`CallTranscript`、`CaptureRecovery`、`PauseSplit`、`RateCheck`、`SignalWatch`、`SoundTimeline`、`StampCheck`、`Transcript` | [docs/listening.md](docs/listening.md)、ADR-0003。換收音的方式再加 ADR-0001 |
| 找約定、日期和時間：`Apps/Mac/PlanDetection/`，`CallCueCore` 的 `Plan*`、`Spoken*`、`DayContext`、`MisheardWords`、`Transcript` | [docs/plan-detection.md](docs/plan-detection.md)、ADR-0002、ADR-0004 |
| 摘要：`Apps/Mac/LinePicking/`、`Apps/Mac/Summary/`、`SummaryView`、`KeyLines` | [docs/call-summary.md](docs/call-summary.md)、ADR-0003、ADR-0007 |
| 怎麼問本地模型、怎麼顯示它的錯誤：`Apps/Mac/LocalModel/` | [docs/plan-detection.md](docs/plan-detection.md#問本地模型) 的「問本地模型」 |
| 建議和待處理清單：`Apps/Mac/Suggestions/`、`SuggestionCard`、`MainView` 裡的清單、`PendingList` | ADR-0002、ADR-0003、ADR-0005 |
| 行事曆：`Apps/Mac/Calendar/`，和 `Apps/Mac/Support/Info.plist` 裡的行事曆權限 | ADR-0003、ADR-0005 |
| 其他畫面和按鈕：`Apps/Mac/UI/`、`Apps/Mac/App/` | ADR-0003。聽不到、聽不懂的提示再加 [docs/listening.md](docs/listening.md) |
| 動態島 | ADR-0006 |
| `experiments/` 的工具，改或用都算 | 那個資料夾的 README.md。改 `call-flow` 再加 ADR-0003 |
| 新增或搬動檔案，或讓一個資料夾用到另一個 | [docs/architecture.md](docs/architecture.md)。`CallCueCore` 的新檔案和新的資料夾，也要加進這張表 |
| 審查 pull request | [REVIEW.md](REVIEW.md) |

## 開發

- 前期先不寫新的測試，用實際執行驗證。已有的測試由 `check.sh` 一起跑。
- 要跑哪些工具、什麼時候跑，自己決定。只有 `check.sh`（約 15 秒）一定要過。
- `./scripts/try-app.sh` 打開 `check.sh` 編好、沒簽章的 App，並先關掉它自己上次打開的。有別的 CallCue 在執行時，它只說是哪一個，然後停下來。加上 `--sample-test`（約 12 秒）會跑完內建的範例對話，印出建議和摘要，不收音也不寫行事曆。
- [experiments/](experiments/) 的 `run.sh` 用真的模型看約定和摘要準不準。自己編一通約 20 秒，整份從半分鐘到 12 分鐘。改了日期或時間的規則，`experiments/plan-detection/rules.sh` 不問模型，10 秒就看得出有沒有把本來對的弄錯。
- `./scripts/build-app.sh`（約半分鐘）打包簽章的 App，再用 `open .build/CallCue.app` 啟動。關掉視窗後舊的 App 還在選單列執行，所以啟動前先按「結束」，不然打開的會是舊版；不是自己打開的，先問過再按。
- 不靠真實通話測收音：用 `afplay` 播放合成語音，再用 `open -n -W --stdout <檔案> .build/CallCue.app --args --self-test <afplay 的 PID> <秒數>`。它只接受 `afplay`，也不會開麥克風。
- 不靠真實通話測偵測、倒數、拒絕、停止和文字：[experiments/call-flow](experiments/call-flow/) 的 `run.sh` 拿編的通話跑 App 真正的程式，改一行後約 10 秒。`run.sh pages` 把每一頁存成圖片。

## 用 ADR 做決定

- 要做的事跟某份 ADR 衝突時，先告訴維護者是哪一份、為什麼，由維護者決定。
- 同時符合三項才寫新的 ADR：很難回頭、沒有背景的人會覺得奇怪、真的有其他選擇。編號接續最大號，一到三句就夠。
- 推翻舊決定時，新增一份 ADR，並把舊的標成 `status: superseded by ADR-NNNN`，內容保留。
- 說法還沒實測就標明「還沒實測」。實測後更新 [docs/research/platform-limits.md](docs/research/platform-limits.md)。

## 不能破的規則

- 錄音、逐字稿和摘要只留在記憶體。log、測試資料、commit 和對外請求都只用合成或虛構的對話。
- 使用者按下「加入」，才寫入行事曆。
- 需要付費或對外傳資料時，先問維護者。
- 這個 repo 的所有內容都是寫給公開讀者看的：不放維護者的個人資訊、本機路徑或只有內部的人才懂的背景。
- 不合併，也不在 GitHub 上留言，除非工作要求。
- 不開麥克風、不放聲音、不讓權限視窗跳出來，除非工作就是在改這些。
- 一次只開一個 CallCue。不是自己打開的不要結束：它可能正在聽電話，關掉文字就不見了。
- 要結束程式，只結束自己打開的，而且用 process 編號，不用 `pkill` 和 `killall`。macOS 把搜尋字後面的選項也當成搜尋字，所以 `pkill -f "x" -P 1` 會結束命令列裡有 1 的所有程式。
- 不用 `git stash`，所有 worktree 共用同一份。先放著的改動用暫時的 commit。

## 技術選擇

- Swift，最低 macOS 27 和 iOS 27，優先用 Apple 內建框架。
- 語音辨識用 SpeechAnalyzer，判斷用 FoundationModels；準確度不夠時才提議換模型，並附上比較數字。

## 用詞和語言

- 跟維護者用繁體中文、白話討論，先講結論，少用術語。
- README、程式命名和 commit 訊息用英文，其他文件用繁體中文。
- 介面和文件的用詞照 [GLOSSARY.md](GLOSSARY.md)；出現新名詞或意思改變時，當下就更新它。

## Git

- 新的 clone 在第一個 commit 前先跑 `check.sh`。email 不是 noreply，或 push 前檢查沒開，它都會說怎麼修。push 前檢查會擋下有私人 email 或個人資料夾路徑的新 commit；被擋下就照訊息改 commit，不要用 `--no-verify` 跳過。還沒有這個檢查的舊分支不會被擋，push 前先 rebase 到 `main`。
- Repo 是 `justinhsu1477/CallCue`（公開），commit 的內容任何人都看得到。push 前確認 `git config user.email` 是 `189204932+justinhsu1477@users.noreply.github.com`，且 `gh auth status` 的使用中帳號是 `justinhsu1477`。
- CallCue 是獨立專案，程式碼、資料和模型都在這裡從頭寫起，或取自公開來源並註明出處。文件、commit 和 PR 只談 CallCue 本身和公開資料。

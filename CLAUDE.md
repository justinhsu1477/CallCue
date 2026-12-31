# CallCue

講完 LINE 電話後，建議把約定加入行事曆的個人工具。範圍、規則和階段以 [README.md](README.md) 為準。

## 目前階段

**階段 1：測收音，進行中。** 專案重整後，簽章的 App 用合成語音測過，收得到聲音也能轉成文字，但會有錯字。麥克風、通話中換耳機和真實 LINE 通話都還沒實測。README 的完成條件達到後，先回報結果，等維護者同意再進下一階段。階段改變時，同步更新這一節和 README 的「Status」。

AI agent 自己做技術選擇，並用白話說明。只有產品行為、隱私、花錢、很難回頭的步驟，才問維護者。

## 每次工作的流程

1. 讀相關文件：程式放哪裡看 [docs/architecture.md](docs/architecture.md)，Swift 寫法看 [docs/engineering.md](docs/engineering.md)，決定的原因看 [docs/adr/](docs/adr/)。踩到新的坑，當下就補進 engineering.md。
2. 做最小的修改。
3. 跑 `./scripts/check.sh`，全部通過才算完成。
4. 打包並打開 App，跑過改到的流程。
5. 開了 pull request 的話，等 GitHub 上的檢查變綠燈才算完成。紅燈就看那次執行的 log，修好再 push。
6. 用白話繁體中文回報：改了什麼、測了什麼、什麼還沒測。

## 開發

- 前期先不寫新的測試，用實際執行驗證。已有的測試由 `check.sh` 一起跑。
- 打包：`./scripts/build-app.sh`，再用 `open .build/CallCue.app` 啟動。關掉視窗後舊的 App 還在選單列執行，所以啟動前先按「結束」，不然打開的會是舊版。
- 不靠真實通話測收音：用 `afplay` 播放合成語音，再用 `open -n -W --stdout <檔案> .build/CallCue.app --args --self-test <afplay 的 PID> <秒數>`。它只接受 `afplay`，也不會開麥克風。
- 不用通話試約定、建議和摘要：`open -n -W --stdout <檔案> .build/CallCue.app --args --sample-test`。它跑完內建的範例對話，並印出建議和摘要，不收音也不寫行事曆。
- 用開發憑證簽章已經成功（`codesign --verify` 通過）。這個版本的權限視窗還沒實測，重新打包後會不會重問也還沒實測。

## 用 ADR 做決定

- 動到收音方式、隱私、行事曆權限、日期計算或動態島之前，先讀 [docs/adr/](docs/adr/) 裡相關的那份。
- 要做的事跟某份 ADR 衝突時，先告訴維護者是哪一份、為什麼，由維護者決定。
- 同時符合三項才寫新的 ADR：很難回頭、沒有背景的人會覺得奇怪、真的有其他選擇。編號接續最大號，一到三句就夠。
- 推翻舊決定時，新增一份 ADR，並把舊的標成 `status: superseded by ADR-NNNN`，內容保留。
- 說法還沒實測就標明「還沒實測」。實測後更新 [docs/research/platform-limits.md](docs/research/platform-limits.md)。

## 不能破的規則

- 錄音和逐字稿只留在記憶體。log、測試資料、commit 和對外請求都只用合成或虛構的對話。
- 使用者按下「加入」，才寫入行事曆。
- 需要付費或對外傳資料時，先問維護者。
- 這個 repo 的所有內容都是寫給公開讀者看的：不放維護者的個人資訊、本機路徑或只有內部的人才懂的背景。

## 技術選擇

- Swift，最低 macOS 27 和 iOS 27，優先用 Apple 內建框架。
- 語音辨識用 SpeechAnalyzer，判斷用 FoundationModels；準確度不夠時才提議換模型，並附上比較數字。

## 用詞和語言

- 跟維護者用繁體中文、白話討論，先講結論，少用術語。
- README、程式命名和 commit 訊息用英文，其他文件用繁體中文。
- 介面和文件的用詞照 [GLOSSARY.md](GLOSSARY.md)；出現新名詞或意思改變時，當下就更新它。

## Git

- 每份 clone 開啟一次 push 前檢查：`git config core.hooksPath scripts/hooks`，它的 worktree 會共用。新 commit 有私人 email 或個人資料夾路徑時，會在上傳前擋下。被擋下就照訊息改 commit，不要用 `--no-verify` 跳過。還沒有 `scripts/hooks/pre-push` 的舊分支不會被檢查，也不會有提示，push 前先合併或 rebase 到最新的 `main`。
- Repo 是 `justinhsu1477/CallCue`（公開），commit 的內容任何人都看得到。push 前確認 `git config user.email` 是 `189204932+justinhsu1477@users.noreply.github.com`，且 `gh auth status` 的使用中帳號是 `justinhsu1477`。
- CallCue 是獨立專案，程式碼、資料和模型都在這裡從頭寫起，或取自公開來源並註明出處。文件、commit 和 PR 只談 CallCue 本身和公開資料。

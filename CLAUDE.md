# CallCue

講完 LINE 電話後，建議把約定加入行事曆的個人工具。範圍、規則和階段以 [README.md](README.md) 為準。

## 目前階段

**文件階段。** 使用者明確說可以開工後，才寫程式、建 Xcode 專案或安裝套件。開工從階段 1 開始，README 的完成條件達到後，先回報結果，等使用者同意再進下一階段。階段改變時，同步更新這一節和 README 的「Status」。

## 用 ADR 做決定

- 動到收音方式、隱私、行事曆權限、日期計算或動態島之前，先讀 [docs/adr/](docs/adr/) 裡相關的那份。
- 要做的事跟某份 ADR 衝突時，先告訴使用者是哪一份、為什麼，由使用者決定。
- 同時符合三項才寫新的 ADR：很難回頭、沒有背景的人會覺得奇怪、真的有其他選擇。編號接續最大號，一到三句就夠。
- 推翻舊決定時，新增一份 ADR，並把舊的標成 `status: superseded by ADR-NNNN`，內容保留。
- 說法還沒實測就標明「還沒實測」。實測後更新 [docs/research/platform-limits.md](docs/research/platform-limits.md)。

## 不能破的規則

- 錄音和逐字稿只留在記憶體。log、測試資料、commit 和對外請求都只用合成或虛構的對話。
- 使用者按下「加入」，才寫入行事曆。
- 需要付費或對外傳資料時，先問使用者。

## 技術選擇

- Swift，最低 macOS 27 和 iOS 27，優先用 Apple 內建框架。
- 語音辨識用 SpeechAnalyzer，判斷用 FoundationModels；準確度不夠時才提議換模型，並附上比較數字。

## 用詞和語言

- 跟使用者用繁體中文、白話討論，先講結論，少用術語。
- README、程式命名和 commit 訊息用英文，其他文件用繁體中文。
- 介面和文件的用詞照 [GLOSSARY.md](GLOSSARY.md)；出現新名詞或意思改變時，當下就更新它。

## Git

- Repo 是 `justinhsu1477/CallCue`（公開），commit 的內容任何人都看得到。push 前確認 `git config user.email` 是 `189204932+justinhsu1477@users.noreply.github.com`，且 `gh auth status` 的使用中帳號是 `justinhsu1477`。
- CallCue 是獨立專案，程式碼、資料和模型都在這裡從頭寫起，或取自公開來源並註明出處。文件、commit 和 PR 只談 CallCue 本身和公開資料。

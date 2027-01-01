# 怎麼審查 CallCue 的 pull request

給審查的 AI agent。要回答的只有一題：這個 commit 能不能合併。

## 擋下合併的只有這六種

1. **沒讓使用者知道就聽**：看不到倒數、狀態或「這通不要」時在聽；拒絕、停止或掛斷以後還在聽。
2. **文字不見或跑回來**：使用者沒有要刪，文字卻不見；刪掉的又出現。
3. **通話內容離開記憶體**：寫進檔案、log 或 commit，或送出這台 Mac。建議和使用者自己按的「複製」除外。
4. **行事曆或建議出錯**：沒按「加入」就寫入；存好的建議不見。
5. **當掉或卡住。**
6. **日子或時間錯了卻沒問**：一般人會說的話，`main` 顯示對的，或有問而且選項裡有對的，這個版本卻直接顯示錯的。

每一個都要附上方法，讓別人能再看到一次：一步一步的操作，或一通虛構的對話。

這兩種不擋：

- **`main` 也有的問題。** 照 [docs/known-problems.md](docs/known-problems.md) 的格式寫好一行，讓寫程式的人加進去。第 1 到 3 種而且平常就會遇到的，在回覆裡特別標出來，讓維護者看到。
- **很少見的條件湊在一起才會發生的。** 寫清楚要湊哪些條件。

其他都是附註。[docs/known-problems.md](docs/known-problems.md) 裡已經有的不用再報；這次修好的，那一行要刪掉。

## 工具

要跑哪些由你決定。

| 工具 | 看得出什麼 | 大約多久（Mac mini M4） |
|---|---|---|
| `./scripts/check.sh` | 能不能建置、已有的測試、格式。`try-app.sh` 開的就是它編好的 App | 15 秒 |
| `./scripts/try-app.sh` | 真的畫面和按鈕 | 馬上 |
| `./scripts/try-app.sh --sample-test` | 內建的範例對話會出現什麼建議和摘要 | 12 秒 |
| `./experiments/plan-detection/run.sh` | 真的模型從你編的對話找出什麼約定（[用法](experiments/plan-detection/README.md)） | 25 秒，每多一通加 3 秒 |
| `./experiments/key-lines/run.sh` | 你編的對話，摘要會列出哪幾句（[用法](experiments/key-lines/README.md)） | 20 秒，40 句的通話再加 5 秒 |
| `gh pr checks <編號>` | GitHub 在乾淨的機器上跑 `check.sh` 的結果 | 馬上 |

工具都過了，問題多半在它們看不到的地方：通話狀態、按鈕和時間湊在一起的情況，還有沒人想過的說法。

## 界線

只讀：不改這個 pull request，不貼任何東西到 GitHub，也不合併。在同一份 clone 的另一個 worktree 裡看；另外 clone 的話，`check.sh` 會先要你設好 email 和 push 前檢查。其他照 [CLAUDE.md](CLAUDE.md) 的「不能破的規則」。

## 回覆

第一行寫能不能合併，和看的是哪個 commit。每個問題寫：檔案和行、使用者會看到什麼、怎麼重現、`main` 有沒有、擋不擋。最後寫跑了哪些工具，和沒檢查什麼。

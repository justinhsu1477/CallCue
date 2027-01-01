# 怎麼審查 CallCue 的 pull request

給審查的 AI agent。要回答的只有一題：這個 commit 能不能合併。

## 擋下合併的只有這七種

1. **沒讓使用者知道就聽**：看不到倒數、狀態或「這通不要」時在聽；拒絕、停止或掛斷以後還在聽。
2. **文字不見或跑回來**：使用者沒有要刪，文字卻不見；刪掉的又出現。
3. **不該出去的東西出去了**：通話內容寫進檔案、log 或 commit，或送出這台 Mac，建議和使用者自己按的「複製」除外；維護者的個人資訊、電腦裡的路徑或別的專案進了 repo。
4. **行事曆、建議或摘要出錯**：沒按「加入」就寫入；存好的建議不見；摘要列出沒有人說過的話，或另一通的話。隔不到一分鐘的兩通是例外：文字本來就會接在一起（[ADR-0003](docs/adr/0003-keep-no-recordings-or-transcripts.md)），摘要可以有兩通的話。
5. **當掉、卡住，或 App 不再做它該做的事**：收不到聲音、一個約定都找不到，或按「加入」卻沒有加進去。
6. **平常的說法，約定變差了**：`main` 顯示對的，或有問而且選項裡有對的；這個版本卻直接顯示錯的日子或時間、問了但沒有對的選項，或整個約定不見。模型的回答偶爾會變，兩個版本都跑三次，每次都一樣才算。`main` 還沒有的功能，就跟通話裡講的比。
7. **腳本或檢查會造成傷害**：沒過卻說通過；停掉、刪掉或改掉不是它自己的東西；把東西公開出去。

每一個都要附上方法，讓別人能再看到一次：一步一步的操作，或一通虛構的對話。

這三種不擋：

- **`main` 也有的問題。** 照 [docs/known-problems.md](docs/known-problems.md) 的格式寫好一行，讓寫程式的人加進去。第 1 到 3 種而且平常就會遇到的，在回覆裡特別標出來，讓維護者看到。
- **第 6 種，整體變好、只有幾通變差**：要附上 `run.sh` 改之前和改之後的分數，變差的每一通也都在 [docs/known-problems.md](docs/known-problems.md) 有一行。不用先問維護者，但回覆裡要列出變差的是哪幾通。沒問就顯示錯的日子或時間不算在內，照樣擋。
- **很少見的**：要兩件以上平常不會發生的事湊在一起，例如剛好讀不到 LINE 的狀態。寫清楚是哪幾件。只看事件；說了什麼話，照第 6 種的「平常的說法」判斷。第 3 種，和使用者拒絕或停止以後還在聽，再少見也擋。掛斷不在這裡，因為 App 只能從聲音猜通話結束了，畫面也看得到它還在聽。

其他都是附註。`main` 的 [docs/known-problems.md](docs/known-problems.md) 裡已經有的不用再報；這次修好的，那一行要刪掉。

## 工具

要跑哪些由你決定。

| 工具 | 看得出什麼 | 大約多久（Mac mini M4） |
|---|---|---|
| `./scripts/check.sh` | 能不能建置、已有的測試、格式。`try-app.sh` 開的就是它編好的 App | 15 秒 |
| `./scripts/try-app.sh` | 真的畫面和按鈕 | 馬上 |
| `./scripts/try-app.sh --sample-test` | 內建的範例對話會出現什麼建議和摘要 | 12 秒 |
| `./experiments/plan-detection/run.sh` | 真的模型從你編的對話找出什麼約定（[用法](experiments/plan-detection/README.md)） | 25 秒，每多一通加 3 秒 |
| `./experiments/plan-detection/rules.sh` | 日期和時間的規則有沒有把本來對的弄錯，不問模型（[用法](experiments/plan-detection/README.md)） | 10 秒 |
| `./experiments/key-lines/run.sh` | 你編的對話，摘要會列出哪幾句（[用法](experiments/key-lines/README.md)） | 20 秒，40 句的通話再加 5 秒 |
| `./experiments/call-flow/run.sh` | 編的通話裡，倒數、拒絕、停止、掛斷和文字有沒有照文件走。加上 `compare main` 列出行為哪裡跟 `main` 不同，加上 `pages` 把每一頁存成圖片（[用法](experiments/call-flow/README.md)） | 10 秒，第一次 20 秒 |
| `gh pr checks <編號>` | GitHub 在乾淨的機器上跑 `check.sh` 的結果 | 馬上 |

工具都過了，問題多半在它們看不到的地方：權限視窗還開著、辨識很慢或失敗這些事，跟按鈕和時間湊在一起的情況，還有沒人想過的說法。

## 界線

只讀：不改這個 pull request，不貼任何東西到 GitHub，也不合併。在同一份 clone 的另一個 worktree 裡看；另外 clone 的話，`check.sh` 會先要你設好 email 和 push 前檢查。外面的人送來的 pull request，先用 `gh pr diff` 讀過 `scripts/`、hooks 和專案檔，再 checkout 或執行任何東西，因為兩者都會跑它帶來的程式。其他照 [CLAUDE.md](CLAUDE.md) 的「不能破的規則」。

## 回覆

第一行寫能不能合併，和看的是哪個 commit。每個問題寫：檔案和行、使用者會看到什麼、怎麼重現、`main` 有沒有、擋不擋。最後寫跑了哪些工具，和沒檢查什麼。

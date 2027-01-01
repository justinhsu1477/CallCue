# 工具：重播模擬通話

拿編出來的 LINE 通話，跑 App 真正的偵測、倒數、收音和文字流程，看有沒有做到文件裡答應使用者的事。也可以把每一頁存成圖片。不用打電話、權限和簽章，不開麥克風，不出聲，也不用打開 CallCue。

覺得有用時再跑，它不是一定要過的檢查。

## 怎麼跑

```sh
./run.sh                                    # stories.txt 的每個故事，和 40 通隨機的通話
./run.sh story "call 9, hang up 2, call 9"  # 照這些步驟跑，印出每一刻發生什麼。也可以給故事名字的一部分，或 "random 17"
./run.sh random 200 1000                    # 另外 200 通隨機的通話，從第 1000 號開始
./run.sh compare main                       # 同樣的通話也用那個 commit 的 App 跑，列出行為哪裡不同
./run.sh pages                              # 每一頁的圖片，放在 .build/call-flow/pages
```

第一次約 20 秒，改一行之後約 10 秒，`compare` 約 25 秒。同一份 clone 有別的建置在跑時，會先排隊。

## 紅的代表什麼

紅的就是新的問題。它會寫出哪一刻、CallCue 該做什麼和為什麼、實際做了什麼、違反哪份文件的哪一句，以及走到那裡的步驟。隨機的通話會先縮成還看得到問題的幾個步驟。當掉也是紅的；卡住的過 20 秒會自己結束，也算紅的。同一個命令跑兩次，結果每個字都一樣。

- **該做什麼**，由 `Promises.swift` 的 `Duty` 從 CallCue 讀到的 LINE 狀態和使用者按的按鈕算出來，不看 App 的程式。規則改了，那裡也要改。
- **已經知道的問題不算紅**，只說遇到幾次。它們都列在同一個檔案的 `knownProblems`，用的是 [known-problems.md](../../docs/known-problems.md) 那一行的字。修好一個，兩邊都拿掉。

## 加一個故事

寫在 `stories.txt` 最上面：一行名字，下面縮排寫發生的事，數字是到下一件事之前等幾秒。

```
said no, and the same friend calls again
    call 9
    這通不要 2
    刪除文字 10
    hang up 5, call 8
```

不用寫答案，每個故事都會檢查全部的承諾。按鈕寫畫面上的字；那時候畫面上沒有的按鈕不會按，印出來的過程會說。能發生的事都在 `Replay.swift` 的 `Event`。

## 它看不到什麼

- **真的 LINE 通話、聲音、麥克風、耳機、權限視窗，和 CallCue 的視窗有沒有被別的視窗蓋住。** LINE 的狀態、聲音和辨識出來的字都是編的，照目前以為的樣子。
- **LINE 的狀態讀不到時換了一通。** 它只拿 CallCue 讀到的狀態來比，所以 CallCue 看不出來的，它也不算錯。
- **按鈕有沒有接對。** 故事直接呼叫按鈕背後的功能，圖片那邊只看每一頁有沒有該有的按鈕。
- 語音辨識很慢或失敗、取樣率不對、LINE 中途關掉或換一個程式接電話。
- 約定和摘要找得對不對。圖片裡的建議和摘要是編的。

## 它怎麼做到的

`run.sh` 把 App 的檔案原封不動複製到 `.build/call-flow`，只少了碰硬體的兩個（`ProcessTapCapture.swift`、`MicrophoneCapture.swift`），再跟這裡的程式一起編譯。這裡有同名的假貨：Core Audio 的函式、`Task.sleep`、`ContinuousClock`、`mach_absolute_time`，和整個 `Speech`。大家都沒事做時，時間才往前跳，所以四分鐘的通話只要十分之幾秒，Mac 很忙時也只是慢一點，結果不變。

App 改用別的 Apple 函式讀狀態或時間時，這裡也要補一個假的，否則會讀到真的 Mac。

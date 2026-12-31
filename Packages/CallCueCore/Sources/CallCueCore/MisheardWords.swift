import Foundation

/// Writing that the recognizer produces but that is never right here, such as "見麵" for "見面".
///
/// Only such writing belongs in this list. "定位" for "訂位" stays, because it is a word too.
enum MisheardWords {
    static func corrected(_ text: String) -> String {
        text
            // "12 月 25 號" and "7 點 半" are one word each. A space before punctuation is never meant.
            .replacing(/([0-9])\s+([年月日號点點分])/) { $0.output.1 + $0.output.2 }
            // "3點 5個人" is three o'clock and five people.
            .replacing(/([年月點点])\s+([0-9]{1,2}|半)(?!\s*(?:[0-9個位人名]|小時))/) {
                $0.output.1 + $0.output.2
            }
            .replacing(/\s+([，,。！!？?、；;])/) { $0.output.1 }
            // A pause can leave the punctuation that ended the line before.
            .replacing(/^\s*[，,。、；;]+(?=.)/, with: "")
            // A pause inside a date can put a full stop or a space there: "12月。25號", "下 禮拜三".
            .replacing(/([0-9]月|[上下]個?月)[，,。]\s*([0-9]{1,2}[號日])/) {
                $0.output.1 + $0.output.2
            }
            .replacing(/(^|[\s，,。])([上下這]+)\s+(個?(?:禮拜|星期|週|月))/) {
                $0.output.1 + $0.output.2 + $0.output.3
            }
            // "七點…半" is heard as "7:00半" and "7:半".
            .replacing(/([0-9]):(?:00)?\s*半(?!個|小時)/) { $0.output.1 + "點半" }
            // Not in "看見麵包".
            .replacing(/(^|[^看])見麵/) { $0.output.1 + "見面" }
            .replacing("節運站", with: "捷運站")
            .replacing("宿捨", with: "宿舍")
            // Not in "餵狗" or "餵小孩".
            .replacing(/^\s*餵(?=$|[，,。.！!？?、\s]|你好|您好|我是|我啦|哈囉)/, with: "喂")
    }
}

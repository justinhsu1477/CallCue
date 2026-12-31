import Foundation

/// Writing that the recognizer produces but that is never right here, such as "見麵" for "見面".
///
/// Only such writing belongs in this list. "定位" for "訂位" stays, because it is a word too.
enum MisheardWords {
    static func corrected(_ text: String) -> String {
        text
            // "12 月 25 號" and "7 點 半" are one word each. A space before punctuation is never meant.
            .replacing(/([0-9])\s+([年月日號点點分])/) { $0.output.1 + $0.output.2 }
            .replacing(/([年月點点])\s+([0-9半])/) { $0.output.1 + $0.output.2 }
            .replacing(/\s+([，,。！!？?、；;])/) { $0.output.1 }
            // Not in "看見麵包" or "看見麵店".
            .replacing(/見麵(?![包粉店攤條糰線館])/, with: "見面")
            .replacing("節運站", with: "捷運站")
            // Not in "餵狗" or "餵小孩".
            .replacing(/^\s*餵(?=$|[，,。.！!？?、\s]|你好|您好|我是|我啦|哈囉)/, with: "喂")
    }
}

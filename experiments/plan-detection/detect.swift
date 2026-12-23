import Speech
import AVFoundation
import FoundationModels
@Generable struct Plan {
 @Guide(description:"The exact words in the transcript that mention the plan, or empty") var evidence:String
 @Guide(description:"true only if both speakers agreed on a specific future meeting") var agreed:Bool
 @Guide(description:"Short event title in Traditional Chinese, empty if not agreed") var title:String
 @Guide(description:"Day words exactly as spoken, e.g. 禮拜五, empty if none") var day:String
 @Guide(description:"Time as HH:mm 24h, empty if not spoken") var time:String
}
@main struct A { static func main() async throws {
 let instr = "You listen to live phone call transcripts in Taiwanese Mandarin. Decide whether the two speakers have just agreed on a specific future plan together that should go on a calendar. Past events, vague ideas (改天), declined invitations, unsure plans and other people's events are NOT agreed plans. If a plan was moved, use the new day and time. Never invent details."
 for i in 1...10 {
  let f = try AVAudioFile(forReading: URL(fileURLWithPath:"c\(i).aiff"))
  let t = SpeechTranscriber(locale: Locale(identifier:"zh_TW"), preset:.transcription)
  let an = SpeechAnalyzer(modules:[t])
  let t0 = Date()
  let c = Task { var s=""; for try await r in t.results { s += String(r.text.characters) }; return s }
  if let e = try await an.analyzeSequence(from:f) { try await an.finalizeAndFinish(through:e) }
  let text = try await c.value
  let t1 = Date()
  do { let p = try await LanguageModelSession(instructions:instr).respond(to:"Transcript: "+text, generating:Plan.self, options:GenerationOptions(sampling:.greedy)).content
   print(i, text, "\n   =>", p.agreed, "|", p.title, "|", p.day, "|", p.time, String(format:"| stt %.1fs llm %.1fs", t1.timeIntervalSince(t0), Date().timeIntervalSince(t1)))
  } catch { print(i,text,"ERR",error) }
 }
}}

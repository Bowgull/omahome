import AVFoundation
import Foundation
import Speech
struct W: Decodable { let hints: [String]; let phrases: [String] }
func load(_ f: String) -> W { try! JSONDecoder().decode(W.self, from: Data(contentsOf: URL(fileURLWithPath: f))) }
let loc = Locale(identifier: "en-US"), tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("mic-lm")
func build(_ w: W, _ name: String) async throws -> SFSpeechLanguageModel.Configuration {
  let d = tmp.appendingPathComponent(name); try? FileManager.default.removeItem(at: d); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
  let data = SFCustomLanguageModelData(locale: loc, identifier: "mic.test.\(name)", version: "1"); var seen = Set<String>()
  for p in w.phrases where p.count <= 80 && seen.insert(p.lowercased()).inserted { data.insert(phraseCount: .init(phrase: p, count: 10)) }
  let a = d.appendingPathComponent("w.bin"); try await data.export(to: a)
  let c = SFSpeechLanguageModel.Configuration(languageModel: d.appendingPathComponent("lm"), vocabulary: d.appendingPathComponent("vocab"))
  let t = Date(); try await SFSpeechLanguageModel.prepareCustomLanguageModel(for: a, clientIdentifier: "mic.test.\(name)", configuration: c)
  print("built \(name): \(seen.count) phrases, \(Int(Date().timeIntervalSince(t))) s"); return c
}
func hear(_ file: URL, _ hints: [String], _ lm: SFSpeechLanguageModel.Configuration?) async throws -> String {
  var ch: Set<DictationTranscriber.ContentHint> = [.shortForm]; if let lm { ch.insert(.customizedLanguage(modelConfiguration: lm)) }
  let t = DictationTranscriber(locale: loc, contentHints: ch, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
  let a = SpeechAnalyzer(modules: [t])
  if !hints.isEmpty { let c = AnalysisContext(); c.contextualStrings[.general] = hints; try await a.setContext(c) }
  let r = Task { var s = ""; for try await x in t.results where x.isFinal { s += String(x.text.characters) }; return s }
  let f = try AVAudioFile(forReading: file)
  if let last = try await a.analyzeSequence(from: f) { try await a.finalizeAndFinish(through: last) } else { await a.cancelAndFinishNow() }
  return try await r.value.trimmingCharacters(in: .whitespaces)
}
@main struct M { static func main() async {
  setvbuf(stdout, nil, _IONBF, 0)
  do {
    let probe = DictationTranscriber(locale: loc, preset: .progressiveShortDictation)
    print("supported: \(await DictationTranscriber.supportedLocales.count) locales, installed \(await DictationTranscriber.installedLocales.count)")
    if let q = try await AssetInventory.assetInstallationRequest(supporting: [probe]) { print("downloading model"); try await q.downloadAndInstall() }
    let old = load("mic/old.json"), new = load("mic/new.json")
    let lo = try await build(old, "old"), ln = try await build(new, "new")
    let v: [(String, [String], SFSpeechLanguageModel.Configuration?)] = [("plain", [], nil), ("oldhints", old.hints, nil), ("old", old.hints, lo), ("newhints", new.hints, nil), ("new", new.hints, ln)]
    for f in try FileManager.default.contentsOfDirectory(atPath: "wav").sorted() where f.hasSuffix(".wav") {
      for (n, h, l) in v { var s = ""; do { s = try await hear(URL(fileURLWithPath: "wav/" + f), h, l) } catch { s = "ERROR \(error.localizedDescription)" }; print("R\t\(f)\t\(n)\t\(s)") }
    }
  } catch { print("FAILED \(error)"); exit(1) }
} }

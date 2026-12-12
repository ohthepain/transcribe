import AppKit

struct Cue: Codable {
  var start: Int, end: Int, speaker: Int, text: String
}
struct Options: Codable {
  static func saved(_ store: UserDefaults = .standard) -> Options {
    guard let data = store.data(forKey: "options"),
      let o = try? JSONDecoder().decode(Options.self, from: data)
    else { return Options() }
    return o
  }
  func save(_ store: UserDefaults = .standard) {
    store.set(try? JSONEncoder().encode(self), forKey: "options")
  }
  var detect = true, count = 0, language = "auto", model = "small", interval = 5, detailed = false,
    format = "txt"
}
struct Problem: LocalizedError {
  let errorDescription: String?
  init(_ s: String) { errorDescription = s }
}
final class Runner: @unchecked Sendable {
  let lock = NSLock()
  var current: Process?
  var stopped = false
  func cancel() {
    lock.lock()
    defer { lock.unlock() }
    stopped = true
    if current?.isRunning == true { current?.terminate() }
  }
  func run(_ exe: String, _ args: [String]) throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    lock.lock()
    if stopped {
      lock.unlock()
      throw CancellationError()
    }
    current = p
    do { try p.run() } catch {
      lock.unlock()
      throw error
    }
    lock.unlock()
    p.waitUntilExit()
    lock.lock()
    defer { lock.unlock() }
    current = nil
    if stopped { throw CancellationError() }
    if p.terminationStatus != 0 {
      throw Problem(
        "Failed during " + (exe as NSString).lastPathComponent + ". Check the input and settings.")
    }
  }
  func process(_ input: URL, _ opt: Options, reuse: [Cue] = [], _ status: (String) -> Void) throws
    -> (
      words: [Cue], vectors: [Int: [Double]]
    )
  {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(
      at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: dir) }
    let root = Bundle.main.resourceURL!.path + "/"
    let wav = dir.path + "/audio.wav"
    let out = dir.path + "/result"
    status("Preparing audio")
    try run(
      "/opt/homebrew/bin/ffmpeg",
      [
        "-nostdin", "-loglevel", "error", "-i", input.path, "-vn", "-ar", "16000", "-ac", "1",
        "-c:a", "pcm_s16le", wav,
      ])
    var turns = [[Int]]()
    var vectors = [Int: [Double]]()
    if opt.detect {
      status("Detecting speakers")
      try run(
        Bundle.main.executableURL!.deletingLastPathComponent().path + "/voices",
        [root + "model.onnx", root + "voice.onnx", String(opt.count), wav, out])
      for line in try String(contentsOfFile: out, encoding: .utf8).split(separator: "\n") {
        let fields = line.split(separator: " ")
        if fields.count == 514, fields[0] == "V", let id = Int(fields[1]) {
          let vector = fields.dropFirst(2).compactMap { Double($0) }
          if vector.count == 512 && vector.allSatisfy({ $0.isFinite }) { vectors[id] = vector }
        } else if fields.count == 3 {
          let turn = fields.compactMap { Int($0) }
          if turn.count == 3 { turns.append(turn) }
        }
      }
      try fm.removeItem(atPath: out)
      if opt.count == 0 { consolidate(&turns, &vectors) }
      let detected = Set(turns.map { $0[2] }).count
      if opt.count == 0 && detected > 20 {
        throw Problem(
          "Automatic detection found too many voices. Select the speaker count and retry.")
      }
      if opt.count > 0 && detected > opt.count {
        throw Problem("Speaker count exceeded your selection. Please retry.")
      }
      if turns.isEmpty {
        throw Problem("No voices detected. Try again with speaker detection off.")
      }
    }
    var words = reuse
    if words.isEmpty {
      status("Transcribing")
      let args = [
        "-np", "-ml", "1", "-oj", "-of", out, "-m", root + "ggml-" + opt.model + ".bin", "-l",
        opt.language, "-f", wav,
      ]
      do { try run("/opt/homebrew/bin/whisper-cli", args) } catch is CancellationError {
        throw CancellationError()
      } catch {
        status("Transcribing on CPU")
        try run("/opt/homebrew/bin/whisper-cli", ["-ng"] + args)
      }
      struct Token: Decodable {
        struct Times: Decodable { let from: Int, to: Int }
        let text: String, offsets: Times
      }
      struct Transcript: Decodable { let transcription: [Token] }
      let parts = try JSONDecoder().decode(
        Transcript.self, from: Data(contentsOf: URL(fileURLWithPath: out + ".json"))
      ).transcription
      for p in parts {
        let t = p.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { continue }
        let a = max(0, p.offsets.from)
        let b = max(a, p.offsets.to)
        if !words.isEmpty && p.text.first?.isWhitespace == false
          && !t.unicodeScalars.contains(where: { $0.value > 0x2fff && $0.value < 0xa000 })
        {
          words[words.count - 1].text += t
          words[words.count - 1].end = max(words.last!.end, b)
          continue
        }
        words.append(Cue(start: a, end: b, speaker: 0, text: t))
      }
    }
    guard !words.isEmpty else { throw Problem("No speech found.") }
    var ids = [Int: Int]()
    var idx = 0
    for i in words.indices {
      let a = words[i].start
      let b = words[i].end
      let mid = (a + b) / 2
      while idx + 1 < turns.count && mid > (turns[idx][1] + turns[idx + 1][0]) / 2 { idx += 1 }
      let raw = turns.isEmpty ? 0 : turns[idx][2]
      if ids[raw] == nil { ids[raw] = ids.count + 1 }
      words[i].speaker = opt.detect ? ids[raw]! : 0
    }
    // Allow a short timing error when the boundary cuts off a sentence's last word.
    let original = words
    for i in 1..<words.count where original[i - 1].speaker != original[i].speaker {
      if let last = original[i - 1].text.last, !".!?。！？".contains(last),
        let next = original[i].text.last, ".!?。！？".contains(next),
        original[i].end - original[i].start < 1100, i + 1 < words.count,
        original[i + 1].speaker == original[i].speaker,
        original[i].text.first?.isLowercase == true
      {
        words[i].speaker = original[i - 1].speaker
      }
    }
    var mapped = [Int: [Double]]()
    for (raw, id) in ids { mapped[id] = vectors[raw] }
    return (words, mapped)
  }
}
func group(_ words: [Cue], _ seconds: Int) -> [Cue] {
  var lines = [Cue]()
  for w in words {
    if let last = lines.last, last.speaker == w.speaker, seconds != -1,
      seconds == 0 ? w.start - last.end < 2000 : w.start - last.start < seconds * 1000
    {
      lines[lines.count - 1].text += " " + w.text
      lines[lines.count - 1].end = w.end
    } else {
      lines.append(w)
    }
  }
  return lines
}
func stamp(_ ms: Int, _ full: Bool = false) -> String {
  let s = ms / 1000
  if full { return String(format: "%02d:%02d:%02d.%03d", s / 3600, s / 60 % 60, s % 60, ms % 1000) }
  return String(format: "%02d:%02d", s / 60, s % 60)
}
func exportFile(_ lines: [Cue], _ names: [Int: String], _ o: Options, _ url: URL) throws {
  var content = o.format == "vtt" ? "WEBVTT\n\n" : ""
  var json = [[String: Any]]()
  for (i, c) in lines.enumerated() {
    let who = names[c.speaker] ?? "Speaker \(c.speaker)"
    let body = (c.speaker > 0 ? who + ": " : "") + c.text
    let end = max(c.end, c.start + 1)
    switch o.format {
    case "json":
      json.append([
        "start_ms": c.start, "end_ms": end, "speaker": c.speaker == 0 ? "" : who, "text": c.text,
      ])
    case "vtt", "srt":
      var time = stamp(c.start, true) + " --> " + stamp(end, true)
      if o.format == "srt" {
        content += "\(i+1)\n"
        time = time.replacingOccurrences(of: ".", with: ",")
      }
      content +=
        time + "\n"
        + body.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(
          of: "<", with: "&lt;") + "\n\n"
    default: content += "[" + stamp(c.start, o.detailed) + "] " + body + "\n"
    }
  }
  var data = Data(content.utf8)
  if o.format == "json" {
    data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
  }
  if o.format == "docx" {
    let text = NSAttributedString(
      string: content, attributes: [.font: NSFont.systemFont(ofSize: 12)])
    data = try text.data(
      from: NSRange(location: 0, length: text.length),
      documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
  }
  try data.write(to: url, options: .atomic)
}
// Long interviews often split one voice across several acoustic conditions.
// Use sustained speech as a reference and attach short fragments afterwards.
func consolidate(_ turns: inout [[Int]], _ vectors: inout [Int: [Double]]) {
  var duration = [Int: Int]()
  for t in turns { duration[t[2], default: 0] += t[1] - t[0] }
  guard duration.count >= 6, let end = turns.last?[1], end >= 120000 else { return }
  let minimum = min(20000, end / 100)
  let order = duration.keys.sorted { (duration[$0]!, $0) > (duration[$1]!, $1) }
  var anchors = [Int]()
  var mapping = [Int: Int]()
  for id in order {
    guard let v = vectors[id] else { continue }
    let candidates = anchors.map { ($0, similarity(v, vectors[$0]!)) }
    let best = candidates.max { $0.1 < $1.1 }
    let sustained = duration[id]! >= minimum
    if let hit = best, hit.1 >= (sustained ? 0.53 : 0.38) {
      mapping[id] = hit.0
    } else if sustained {
      anchors.append(id)
      mapping[id] = id
    }
  }
  guard anchors.count >= 2 else { return }
  for i in turns.indices {
    let raw = turns[i][2]
    if let chosen = mapping[raw] {
      turns[i][2] = chosen
      continue
    }
    if let v = vectors[raw],
      let closest = anchors.max(by: { similarity(v, vectors[$0]!) < similarity(v, vectors[$1]!) })
    {
      turns[i][2] = closest
    } else if i > 0 {
      turns[i][2] = turns[i - 1][2]
    } else {
      turns[i][2] = turns.lazy.compactMap { mapping[$0[2]] }.first ?? anchors[0]
    }
  }
  vectors = vectors.filter { anchors.contains($0.key) }
}

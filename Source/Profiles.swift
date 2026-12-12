import SwiftUI

struct Profile: Codable, Identifiable {
  let id: UUID
  let name: String
  let vector: [Double]
}
func similarity(_ a: [Double], _ b: [Double]) -> Double {
  guard a.count == 512, b.count == 512 else { return -1 }
  var ab = 0.0
  var aa = 0.0
  var bb = 0.0
  for i in a.indices {
    ab += a[i] * b[i]
    aa += a[i] * a[i]
    bb += b[i] * b[i]
  }
  return ab / max(1e-10, sqrt(aa * bb))
}
final class Profiles: ObservableObject {
  @Published private(set) var list = [Profile]()
  let file: URL
  var loadError: Error?
  init(
    directory: URL = URL.applicationSupportDirectory.appendingPathComponent("local.paul.Transcribe")
  ) {
    file = directory.appendingPathComponent("voices.json")
    if FileManager.default.fileExists(atPath: file.path) {
      do { list = try JSONDecoder().decode([Profile].self, from: Data(contentsOf: file)) } catch {
        loadError = error
      }
    }
  }
  func match(_ v: [Double]) -> Profile? {
    let scores = list.map { ($0, similarity(v, $0.vector)) }.sorted { $0.1 > $1.1 }
    guard let best = scores.first, best.1 >= 0.58,
      best.1 - (scores.dropFirst().first?.1 ?? -1) > 0.08
    else { return nil }
    return best.0
  }
  func commit(_ profiles: [Profile]) throws {
    if let err = loadError { throw err }
    let fm = FileManager.default
    var dir = file.deletingLastPathComponent()
    try fm.createDirectory(
      at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? dir.setResourceValues(values)
    if profiles.isEmpty {
      if fm.fileExists(atPath: file.path) { try fm.removeItem(at: file) }
    } else {
      try JSONEncoder().encode(profiles).write(to: file, options: .atomic)
      try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    list = profiles
  }
  @MainActor func remember(_ name: String, _ vector: [Double], _ speaker: Int) {
    let alert = NSAlert()
    alert.messageText = "Remember \(name) on this Mac?"
    alert.informativeText =
      "Save a voice signature from Speaker \(speaker) and this name for future suggestions. Check that the speaker label is correct and you have permission. No audio is saved in the profile."
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Remember voice")
    guard alert.runModal() == .alertSecondButtonReturn else { return }
    do { try commit(list + [Profile(id: UUID(), name: name, vector: vector)]) } catch {
      NSAlert(error: error).runModal()
    }
  }
  @MainActor func manage() {
    let alert = NSAlert()
    if let err = loadError {
      NSAlert(error: err).runModal()
      return
    }
    alert.messageText = "Remembered voices"
    alert.informativeText =
      list.isEmpty
      ? "No saved voices. Enter a name after transcription, then choose Remember."
      : "Select a local voice profile to forget. Names already applied to transcripts will stay in place."
    alert.addButton(withTitle: "Done")
    if !list.isEmpty {
      let menu = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 270, height: 28))
      for (i, p) in list.enumerated() { menu.addItem(withTitle: "\(i+1). \(p.name)") }
      alert.accessoryView = menu
      alert.addButton(withTitle: "Forget selected voice")
      if alert.runModal() == .alertSecondButtonReturn,
        list.indices.contains(menu.indexOfSelectedItem)
      {
        var updated = list
        updated.remove(at: menu.indexOfSelectedItem)
        do { try commit(updated) } catch { NSAlert(error: error).runModal() }
      }
    } else {
      alert.runModal()
    }
  }
}
struct SpeakerCard: View {
  @ObservedObject var job: Job
  @ObservedObject var profiles: Profiles
  let i: Int
  var body: some View {
    let name = (job.names[i] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        Text("\(i)").font(.caption.bold()).foregroundStyle(.teal)
        TextField(
          "Speaker \(i)",
          text: Binding(get: { job.names[i] ?? "" }, set: { job.names[i] = $0.isEmpty ? nil : $0 })
        ).frame(width: 145)
      }
      if let v = job.vectors[i] {
        if let p = profiles.match(v), name.isEmpty {
          Button("Use \(p.name)?") { job.names[i] = p.name }.help(
            "Possible voice match. Apply to this recording only.")
        } else if profiles.list.contains(where: {
          $0.name == name && similarity(v, $0.vector) > 0.58
        }) {
          Label("Remembered", systemImage: "checkmark").font(.caption)
        } else {
          Button("Remember…") { profiles.remember(name, v, i) }.disabled(name.isEmpty).help(
            "Enter a name to save a voice profile")
        }
      } else {
        Text("Too little clear speech").font(.caption).foregroundStyle(.secondary)
      }
    }.padding(3)
  }
}

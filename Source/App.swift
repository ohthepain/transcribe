import SwiftUI
import UniformTypeIdentifiers

final class Job: ObservableObject, Identifiable {
  let id = UUID(), url: URL
  @Published var vectors = [Int: [Double]]()
  @Published var words = [Cue]()
  @Published var names = [Int: String]()
  @Published var status = "Ready"
  init(_ file: URL) { url = file }
}
@MainActor final class Queue: ObservableObject {
  @Published var jobs = [Job]()
  @Published var selected: UUID?
  @Published var running = false
  @Published var target = false
  @Published var options = Options.saved() { didSet { options.save() } }
  private var pending = [Job]()
  let profiles = Profiles()
  var runner: Runner?
  var active: Job? { jobs.first { $0.id == selected } }
  func add(_ urls: [URL]) {
    for url in urls
    where url.isFileURL && !url.hasDirectoryPath && !jobs.contains(where: { $0.url == url }) {
      let j = Job(url)
      jobs.append(j)
      pending.append(j)
    }
    if !running && !pending.isEmpty { start() }
  }
  func pick() {
    let p = NSOpenPanel()
    p.allowsMultipleSelection = true
    p.allowedContentTypes = [.audio, .movie]
    if p.runModal() == .OK { add(p.urls) }
  }
  func repeatSelected(labelsOnly: Bool) {
    guard let job = active, !running else { return }
    if !job.names.isEmpty {
      let alert = NSAlert()
      alert.messageText = "Reassign speakers?"
      alert.informativeText =
        "This will clear the names on this transcript if the new analysis succeeds. Saved voices stay available."
      alert.addButton(withTitle: "Cancel")
      alert.addButton(withTitle: "Continue")
      guard alert.runModal() == .alertSecondButtonReturn else { return }
    }
    pending = [job]
    start(relabel: labelsOnly ? job.id : nil)
  }
  func start(relabel: UUID? = nil) {
    guard !running else { return }
    if pending.isEmpty { pending = jobs.filter { $0.words.isEmpty } }
    let config = options
    let worker = Runner()
    running = true
    runner = worker
    Task {
      while !pending.isEmpty {
        let j = pending.removeFirst()
        selected = j.id
        let url = j.url
        let reuse = relabel == j.id ? j.words : []
        do {
          let result = try await Task.detached {
            try worker.process(url, config, reuse: reuse) { status in
              DispatchQueue.main.async { j.status = status }
            }
          }.value
          j.names = [:]
          j.vectors = result.vectors
          j.words = result.words
          j.status =
            config.detect
            ? "Transcribed · \(Set(j.words.map(\.speaker)).count) speaker(s)" : "Transcribed"
        } catch is CancellationError {
          pending.removeAll()
          j.status = "Cancelled"
          break
        } catch { j.status = error.localizedDescription }
      }
      running = false
      runner = nil
    }
  }
}
struct Row: View {
  @ObservedObject var job: Job
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(job.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
      Text(job.status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
    }.padding(.vertical, 4)
  }
}
struct Review: View {
  @ObservedObject var job: Job
  @Binding var options: Options
  @ObservedObject var profiles: Profiles
  var body: some View {
    let lines = group(job.words, options.interval)
    VStack(alignment: .leading, spacing: 14) {
      Text(job.url.lastPathComponent).font(.title2.bold()).lineLimit(1).truncationMode(.middle)
      if lines.isEmpty {
        ContentUnavailableView(
          job.status, systemImage: "waveform", description: Text("Audio stays on this Mac."))
      } else {
        let people = Set(job.words.map(\.speaker)).filter { $0 > 0 }.sorted()
        if !people.isEmpty {
          Text("Speaker names (\(people.count))").font(.headline)
          ScrollView(.horizontal) {
            HStack {
              ForEach(people, id: \.self) { i in
                SpeakerCard(job: job, profiles: profiles, i: i)
              }
            }
          }.fixedSize(horizontal: false, vertical: true)
        }
        Divider()
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 16) {
            ForEach(lines.indices, id: \.self) { i in
              let line = lines[i]
              HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("[" + stamp(line.start, options.detailed) + "]").font(
                  .system(.caption, design: .monospaced)
                ).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 3) {
                  if line.speaker > 0 {
                    Text(job.names[line.speaker] ?? "Speaker \(line.speaker)").font(
                      .subheadline.bold()
                    ).foregroundStyle(line.speaker % 2 == 1 ? Color.teal : Color.indigo)
                  }
                  Text(line.text).font(.body).textSelection(.enabled)
                }
              }
            }
          }.frame(maxWidth: .infinity, alignment: .leading)
        }
        Divider()
        HStack {
          Text("\(lines.count) segments").foregroundStyle(.secondary)
          Spacer()
          Picker("Format", selection: $options.format) {
            ForEach(["txt", "docx", "srt", "vtt", "json"], id: \.self) { Text($0.uppercased()) }
          }.frame(width: 150)
          Button("Export…") {
            let p = NSSavePanel()
            let base = job.url.deletingPathExtension()
            p.directoryURL = base.deletingLastPathComponent()
            p.nameFieldStringValue = base.lastPathComponent + "." + options.format
            p.allowedContentTypes = [UTType(filenameExtension: options.format) ?? .data]
            if p.runModal() == .OK, let url = p.url {
              do {
                try exportFile(lines, job.names, options, url)
                job.status = "Exported " + options.format.uppercased()
              } catch { NSAlert(error: error).runModal() }
            }
          }.buttonStyle(.borderedProminent)
        }
      }
    }.padding(24)
  }
}
struct Home: View {
  @StateObject var q = Queue()
  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Label("Recordings", systemImage: "waveform").font(.headline)
          Spacer()
          Button {
            q.pick()
          } label: {
            Image(systemName: "plus")
          }.help("Add recordings").keyboardShortcut("o")
          Button {
            q.jobs.removeAll { $0.id == q.selected }
            q.selected = q.jobs.first?.id
          } label: {
            Image(systemName: "minus")
          }.help("Remove from queue").disabled(q.running || q.active == nil)
        }
        List(selection: $q.selected) { ForEach(q.jobs) { j in Row(job: j).tag(j.id) } }.listStyle(
          .inset
        ).clipShape(RoundedRectangle(cornerRadius: 10))
        Button("Remembered voices…") { q.profiles.manage() }
        Text("Transcription").font(.headline)
        VStack(spacing: 10) {
          Toggle("Detect speakers", isOn: $q.options.detect).toggleStyle(.switch).frame(
            maxWidth: .infinity, alignment: .leading)
          Picker("Speakers", selection: $q.options.count) {
            Text("Automatic").tag(0)
            ForEach(1...20, id: \.self) { Text(String($0)) }
          }.disabled(!q.options.detect)
          Picker("Language", selection: $q.options.language) {
            ForEach(
              [
                "auto", "en", "sv", "de", "fr", "es", "it", "da", "no", "fi", "nl", "pt", "pl",
                "uk", "ru", "ja", "ko", "zh", "ar", "hi",
              ], id: \.self
            ) { s in
              Text(
                s == "auto" ? "Automatic" : Locale.current.localizedString(forLanguageCode: s) ?? s)
            }
          }
          Picker("Quality", selection: $q.options.model) {
            Text("Fast · Base").tag("base")
            Text("Balanced · Small").tag("small")
            Text("Maximum · Large v3").tag("large-v3-q5_0")
          }
        }.disabled(q.running)
        Divider()
        Text("Timestamps").font(.headline)
        Picker("Split at", selection: $q.options.interval) {
          Text("Speaker or pause").tag(0)
          ForEach([2, 5, 10, 15, 30], id: \.self) { Text("About \($0) seconds") }
          Text("Each word").tag(-1)
        }
        Toggle("Show milliseconds", isOn: $q.options.detailed)
        Divider()
        if q.running {
          HStack {
            ProgressView().controlSize(.small)
            Text("Processing…")
            Spacer()
            Button("Cancel") { q.runner?.cancel() }
          }
        } else if !q.jobs.isEmpty && q.jobs.allSatisfy({ !$0.words.isEmpty }) {
          Button("Update speaker labels") { q.repeatSelected(labelsOnly: true) }.disabled(
            q.active == nil
          )
          .help("Apply the speaker count without transcribing the words again.")
          Button("Transcribe selected again") { q.repeatSelected(labelsOnly: false) }.disabled(
            q.active == nil)
        } else {
          Button {
            q.start()
          } label: {
            Text("Transcribe queue").frame(maxWidth: .infinity)
          }.buttonStyle(.borderedProminent).controlSize(.large).disabled(q.jobs.isEmpty)
        }
      }.padding(18).frame(width: 285).background(.bar)
      Divider()
      Group {
        if let j = q.active {
          Review(job: j, options: $q.options, profiles: q.profiles).id(j.id)
        } else {
          VStack(spacing: 16) {
            Image(systemName: "waveform.badge.plus").font(.system(size: 50)).foregroundStyle(.teal)
            Text("Drop recordings here").font(.title.bold())
            Text("Transcription starts immediately using your saved settings.").foregroundStyle(
              .secondary)
            Button("Choose files…") { q.pick() }.controlSize(.large).buttonStyle(.borderedProminent)
          }.padding(40).overlay(
            RoundedRectangle(cornerRadius: 20).stroke(
              .secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }.frame(minWidth: 855, minHeight: 670)
      .overlay {
        if q.target {
          RoundedRectangle(cornerRadius: 12).stroke(Color.teal, lineWidth: 4).allowsHitTesting(
            false)
        }
      }
      .dropDestination(for: URL.self) { urls, _ in
        q.add(urls)
        return true
      } isTargeted: {
        q.target = $0
      }
  }
}
@main struct Transcribe: App {
  var body: some Scene {
    Window("Transcribe", id: "main") { Home() }.defaultSize(width: 1020, height: 715)
  }
}

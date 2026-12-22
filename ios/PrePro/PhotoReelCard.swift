import ImageIO
import PhotosUI
import PreProCore
import SwiftUI
import UniformTypeIdentifiers

enum ReelError: Error, CustomStringConvertible {
    case nothing

    var description: String { "no cut fits these photos" }
}

/// What the phone made of the creator's photos: the analysis, the cut it chose and the timeline with every decision,
/// and the reel itself, ready to play and to export.
struct ReelResult {
    var analysis: ProjectAnalysis
    var direction: Direction
    var story: StoryPlan
    var timeline: Timeline
    var thumbs: [String: UIImage]                  // asset id → its thumbnail
    var seconds: Double
    var song: String?
    var playback: ReelPlayback
    var base: (story: StoryPlan, polish: PolishPlan, direction: Direction, timeline: Timeline)
    var files: [String: URL]                       // asset id → its working copy (and the song) on this phone
    var ops: [Revise.Op] = []                      // the creator's ✓/✕ and typed notes, replayed on the base plans
    var notes: [ReelNote] = []                     // what the creator typed, with PrePro's answer
    var brief: CreatorBrief = .empty               // your lines, kept through every re-cut

    /// What draws the reel: photos from their working copies, video clips straight from their files (read ahead).
    static func renderer(_ tl: Timeline, files: [String: URL]) async -> ReelRenderer {
        let r = ReelRenderer(tl, photo: { id in files[id].flatMap { ReelRenderer.workingCopy($0) } }, video: { files[$0] })
        await r.prepareVideos()
        return r
    }
}

/// A typed note at a point of the reel and what PrePro did about it (the desktop's timeline comments).
struct ReelNote: Identifiable {
    let id: String                                 // c1, c2 … (its edits carry it)
    let text: String
    let t: Double
    let reply: String
    let understood: Bool
}

/// Picks photos and a song, reads and measures every photo on the phone, and cuts the reel with PreProCore — the
/// desktop's own decisions, made here, offline. Each photo's working copy (upright, at most 2560 px, like the
/// desktop's) stays on the phone while the reel is open, for the preview and the video.
@MainActor @Observable
final class ReelMaker {
    var status: String?
    var result: ReelResult?
    var failure: String?
    var busy: Bool { status != nil }

    /// A fresh folder for this reel's working copies (the last reel's goes).
    static func freshFolder() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = caches.appendingPathComponent("PrePro reel", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func make(_ items: [PhotosPickerItem], song: URL?, songName: String?) async {
        result = nil
        failure = nil
        let started = Date()
        let folder = Self.freshFolder()
        var inputs: [PhotoInput] = []
        var copies: [String: URL] = [:]
        for (k, item) in items.enumerated() {
            status = "Reading photo \(k + 1) of \(items.count)…"
            guard let media = try? await item.loadTransferable(type: PickedMedia.self) else { continue }
            let url = media.url, name = media.name
            let copy = folder.appendingPathComponent(String(format: "%03d.jpg", k))
            let input = await Task.detached(priority: .userInitiated) { () -> PhotoInput? in
                guard let input = try? PhotoShoot.input(url, name: name) else { return nil }
                if let wc = ReelRenderer.workingCopy(url) { ReelRenderer.writeJPEG(wc, to: copy) }
                return input
            }.value
            try? FileManager.default.removeItem(at: url)               // the original goes; its working copy stays
            if let input {
                inputs.append(input)
                copies[input.name] = copy
            }
        }
        await cut(inputs, copies: copies, song: song, songName: songName, started: started)
    }

    /// The whole reel without the photo library: a day of sample photos and a sample song, made on this phone.
    func makeSample() async {
        result = nil
        failure = nil
        let started = Date()
        status = "Making sample photos…"
        let folder = Self.freshFolder()
        let made = await Task.detached(priority: .userInitiated) { SampleDay.make(in: folder) }.value
        var inputs: [PhotoInput] = []
        var copies: [String: URL] = [:]
        for (k, photo) in made.photos.enumerated() {
            status = "Reading photo \(k + 1) of \(made.photos.count)…"
            let url = photo.url, name = photo.name
            if let input = await Task.detached(priority: .userInitiated, operation: { try? PhotoShoot.input(url, name: name) }).value {
                inputs.append(input)
                copies[name] = url                                      // small enough to be its own working copy
            }
        }
        await cut(inputs, copies: copies, song: made.song, songName: made.song == nil ? nil : "Sample song", started: started)
    }

    /// ✓/✕ on one decision: turned off (an optional one taken), or back as PrePro had it; the reel is cut again from
    /// the brain's plans with every choice so far (the desktop's revise), and the preview and the video follow.
    func toggle(_ s: Suggestion) async {
        guard let r = result, let key = s.key, !busy else { return }
        var ops = r.ops
        if let i = ops.firstIndex(where: { $0.key == key }) {
            ops.remove(at: i)                                           // undo: back as PrePro had it
        } else {
            ops.append(Revise.Op(s.status == "optional" ? "accept" : "reject", key))
        }
        await recut(ops)
    }

    /// A typed note at time t ("faster", "no music", "big text: …"): PrePro answers in a line and, when it can, cuts
    /// the reel again with it — rules on the phone, offline. A note it can't act on stays listed with the reason.
    func note(_ text: String, at t: Double) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var r = result, !text.isEmpty, !busy else { return }
        let n = (r.notes.compactMap { Int($0.id.dropFirst()) }.max() ?? 0) + 1
        let id = "c\(n)"
        var answer = Notes.interpret(text, at: t, timeline: r.timeline, analysis: r.analysis, direction: r.direction, story: r.story,
                                     rules: r.brief.rules)
        if answer.ops.isEmpty && answer.reply.hasPrefix("I couldn't turn this into an edit") {
            // the rules didn't understand it: Apple's on-device model rewrites it as a command they do (if this iPhone has it)
            status = "Reading your note…"
            let cover = r.direction.playbook == "photo_reel"
            if let phrase = await NoteReader.rewrite(text, cover: cover) {
                let again = Notes.interpret(phrase, at: t, timeline: r.timeline, analysis: r.analysis, direction: r.direction, story: r.story,
                                            rules: r.brief.rules)
                if !again.ops.isEmpty { answer = (again.ops, "Read as “\(phrase)”: \(again.reply)") }
            }
            status = nil
        }
        let ops = answer.ops.map { o -> Revise.Op in
            var o = o
            o.commentId = id
            return o
        }
        r.notes.append(ReelNote(id: id, text: text, t: (t * 100).rounded() / 100, reply: answer.reply, understood: !ops.isEmpty))
        result = r
        if !ops.isEmpty { await recut(r.ops + ops) }
    }

    /// A note deleted: its edits come out and the reel is cut again without them.
    func removeNote(_ id: String) async {
        guard var r = result, !busy else { return }
        r.notes.removeAll { $0.id == id }
        result = r
        let ops = r.ops.filter { $0.commentId != id }
        if ops.count != r.ops.count { await recut(ops) }
    }

    /// The reel cut again from the brain's plans with every choice and note so far (the desktop's revise); the
    /// preview and the video follow.
    private func recut(_ ops: [Revise.Op]) async {
        guard var r = result else { return }
        status = "Cutting the reel again…"
        let base = r.base, pa = r.analysis, choices = ops, brief = r.brief
        let outcome = await Task.detached(priority: .userInitiated) {
            Result { try Revise.recompile(choices, pa: pa, direction: base.direction, story: base.story, polish: base.polish, base: base.timeline,
                                          brief: brief) }
        }.value
        status = nil
        let made: (timeline: Timeline, story: StoryPlan, direction: Direction)
        switch outcome {
        case .success(let m): made = (m.timeline, m.story, m.direction)
        case .failure(let error):
            failure = "That change couldn't be made: \(error)"
            return
        }
        let files = r.files
        r.ops = ops
        r.timeline = made.timeline
        r.story = made.story
        r.direction = made.direction
        r.playback = ReelPlayback(await ReelResult.renderer(made.timeline, files: files)) { files[$0] }
        result = r
    }

    private func cut(_ inputs: [PhotoInput], copies: [String: URL], song: URL?, songName: String?, started: Date) async {
        guard !inputs.isEmpty else {
            failure = "None of those photos could be read."
            status = nil
            return
        }
        var music: (asset: Asset, clip: ClipAnalysis)?
        if let song {
            status = "Listening to the song…"
            music = await Task.detached(priority: .userInitiated) { try? PhotoShoot.song(song, name: songName) }.value
            if music == nil { failure = "The song couldn't be read, so the reel is cut to a steady beat." }
        }
        status = "Cutting the reel…"
        let photos = inputs, tune = music
        let spent = Date().timeIntervalSince(started)
        let made = await Task.detached(priority: .userInitiated) { () -> Result<(ProjectAnalysis, Direction, StoryPlan, PolishPlan, Timeline), Error> in
            Result {
                let pa = PhotoShoot.analysis(photos: photos, music: tune, seconds: spent)
                let brain = RulesBrain(pa)
                guard let d = try brain.directions().first else { throw ReelError.nothing }
                let story = try brain.story(d)
                let polish = try brain.polish(d, story: story)
                let tl = try Compiler.compile(pa, direction: d, story: story, polish: polish)
                return (pa, d, story, polish, tl)
            }
        }.value
        switch made {
        case .success(let (pa, d, story, polish, tl)):
            var thumbs: [String: UIImage] = [:]
            var files: [String: URL] = [:]
            for a in pa.assets where a.kind == "image" {
                if let p = photos.first(where: { $0.name == a.path }), let cg = p.thumbnail.cgImage { thumbs[a.id] = UIImage(cgImage: cg) }
                if let f = copies[a.path] { files[a.id] = f }
            }
            if let id = tune?.asset.id, let song { files[id] = song }
            let lookup = files
            let renderer = ReelRenderer(tl) { id in lookup[id].flatMap { ReelRenderer.workingCopy($0) } }
            result = ReelResult(analysis: pa, direction: d, story: story, timeline: tl, thumbs: thumbs,
                                seconds: Date().timeIntervalSince(started), song: songName, playback: ReelPlayback(renderer) { lookup[$0] },
                                base: (story, polish, d, tl), files: lookup)
        case .failure(let error):
            failure = "The reel couldn't be cut: \(error)"
        }
        status = nil
    }

    /// The reel in words for the test report: what went in, what PrePro decided and why — asset ids instead of file
    /// names, never a photo.
    var report: [String] {
        guard let r = result else { return ["Photo reel: not made"] }
        let pa = r.analysis
        let photos = pa.assets.filter { $0.kind == "image" }
        let shots = photos.compactMap { pa.clips[$0.id]?.shots.first }
        let song = pa.assets.first(where: { $0.kind == "music" })
        var lines: [String] = []
        let length = String(format: "%.1f", r.timeline.duration), took = String(format: "%.1f", r.seconds)
        let clips = pa.assets.filter { ["aroll", "broll", "screen"].contains($0.kind) }
        var head = clips.isEmpty ? "Photo reel: \(photos.count) photos in" : "Video reel: \(clips.count) clips in"
        head += ", \(r.story.items.count) shots in the reel, \(length) s"
        if let id = song?.id, let bpm = pa.clips[id]?.music?.bpm {
            head += ", " + String(format: "%.0f", bpm) + " BPM"
        } else {
            head += ", no song"
        }
        lines.append(head + ", made in \(took) s")
        lines.append("Cut: \(r.direction.name) — \(r.direction.why)")
        let order: [String] = r.story.items.map { $0.ref.replacingOccurrences(of: ".k0", with: "") }
        lines.append("Order: " + order.joined(separator: " "))
        let faces: [String] = shots.filter { !$0.faces.isEmpty }.map { "\($0.assetId) \($0.faces.count)" }
        lines.append("Faces: " + faces.joined(separator: ", "))
        var bursts: [String] = []
        for g in Set(shots.compactMap(\.dupGroup)).sorted() {
            bursts.append(shots.filter { $0.dupGroup == g }.map(\.assetId).joined(separator: "+"))
        }
        lines.append("Bursts: " + bursts.joined(separator: ", "))
        let flagged: [String] = shots.filter { !$0.flags.isEmpty }.map { "\($0.assetId) \($0.flags.joined(separator: "/"))" }
        lines.append("Left out as blurry/dark: " + flagged.joined(separator: ", "))
        let days = pa.stats["days"].map { String(format: "%.0f", $0) } ?? "?"
        let zone = pa.stats["utc_offset_min"].map { String(format: "%+.0f min", $0) } ?? "none stated"
        let named = pa.clips.values.contains { $0.place != nil } ? "yes" : "no"
        lines.append("Times: \(days) day(s), zone \(zone), places named: \(named)")
        if let info = r.playback.exportInfo, let secs = r.playback.exportSeconds {
            lines.append("Video: \(info), made in " + String(format: "%.1f", secs) + " s" + (r.playback.saved ? ", saved to Photos" : ""))
        } else {
            lines.append("Video: not made")
        }
        lines.append("Smooth preview: " + (r.playback.smoothSeconds.map { String(format: "ready in %.1f s", $0) } ?? "not ready"))
        lines.append("Your choices: " + (r.ops.isEmpty ? "none" : r.ops.map { "\($0.op) \($0.key.isEmpty ? ($0.ref ?? "") : $0.key)" }.joined(separator: ", ")))
        lines.append("Your notes: " + (r.notes.isEmpty ? "none" : r.notes.map { "“\($0.text)” → \($0.reply)" }.joined(separator: " · ")))
        lines.append("Decisions:")
        for s in r.timeline.suggestions {
            var why = s.reason
            for a in pa.assets { why = why.replacingOccurrences(of: a.path, with: a.id) }
            lines.append("  [\(s.type)] \(why)")
        }
        return lines
    }
}

/// A day of sample photos (PreProCore's test pictures: a day in Goa, with the burst copy, the out-of-focus and the dark
/// shot an editor leaves out, each stamped with when and where it was taken) and a sample song, made on this phone.
enum SampleDay {
    static let photos: [(name: String, spec: PictureSynth.Spec, taken: String)] = [
        ("IMG_0001.jpg", .init(w: 1600, h: 1200, seed: 81, palette: "beach"), "08:02:10"),
        ("IMG_0002.jpg", .init(w: 1200, h: 1600, seed: 82, palette: "beach", faces: [[460, 400, 300]]), "08:05:31"),
        ("IMG_0003.jpg", .init(w: 1200, h: 1600, seed: 82, palette: "beach", dx: 11, dy: 8, blur: 1, faces: [[460, 400, 300]]), "08:05:32"),
        ("IMG_0004.jpg", .init(w: 1200, h: 1600, seed: 84, palette: "cafe"), "09:31:00"),
        ("IMG_0005.jpg", .init(w: 1600, h: 1200, seed: 85, palette: "food"), "10:12:45"),
        ("IMG_0006.jpg", .init(w: 1200, h: 1600, seed: 86, palette: "market", blur: 6), "11:03:20"),
        ("IMG_0007.jpg", .init(w: 1200, h: 1600, seed: 87, palette: "forest"), "13:22:05"),
        ("IMG_0008.jpg", .init(w: 1920, h: 1080, seed: 88, palette: "sunset"), "17:46:40"),
        ("IMG_0009.jpg", .init(w: 1200, h: 1600, seed: 89, palette: "sunset", faces: [[550, 400, 300]]), "18:10:12"),
        ("IMG_0010.jpg", .init(w: 1600, h: 1200, seed: 90, palette: "city", noise: 24, dim: [3, 10]), "21:34:50"),
        ("IMG_0011.jpg", .init(w: 1600, h: 1200, seed: 92, palette: "cafe", faces: [[200, 420, 140], [500, 420, 140], [800, 420, 140]]), "12:31:15"),
    ]
    static let place = (lat: 15.5527, lon: 73.7517)                // Calangute, Goa

    static func make(in folder: URL) -> (photos: [(url: URL, name: String)], song: URL?) {
        var out: [(url: URL, name: String)] = []
        for p in photos {
            let url = folder.appendingPathComponent(p.name)
            if let cg = PhotoFrame.image(PictureSynth.picture(p.spec)), write(cg, to: url, taken: "2026:10:10 \(p.taken)") {
                out.append((url, p.name))
            }
        }
        let sections = [SongSynth.Section("intro", 2, 0.3), SongSynth.Section("verse", 4, 0.6), SongSynth.Section("chorus", 8, 0.9),
                        SongSynth.Section("outro", 2, 0.35)]
        let y = SongSynth.song(bpm: 100, sections: sections, minor: false, seed: 16, sampleRate: 44100).0
        let song = try? SoundFile.write([y, y], rate: 44100, to: folder.appendingPathComponent("sample-song.wav"))
        return (out, song)
    }

    /// A JPEG with the camera's time (and its offset) and the place, as a phone writes them.
    static func write(_ image: CGImage, to url: URL, taken: String) -> Bool {
        guard let dst = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        let props: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.92,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: taken, kCGImagePropertyExifOffsetTimeOriginal: "+05:30"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: place.lat, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: place.lon, kCGImagePropertyGPSLongitudeRef: "E"],
        ]
        CGImageDestinationAddImage(dst, image, props as CFDictionary)
        return CGImageDestinationFinalize(dst)
    }
}

/// The photo reel card: choose photos and a song (or try the sample day), then see and hear the reel PrePro cuts,
/// make the video, and check every decision with its reason.
struct PhotoReelCard: View {
    let maker: ReelMaker
    @State private var picked: [PhotosPickerItem] = []
    @State private var song: URL?
    @State private var songName: String?
    @State private var choosingSong = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Make a photo reel").font(.headline)
            Text("Pick the photos of a day or a trip and a song from Files. PrePro reads them on this phone and cuts the reel on the beat.")
                .font(.subheadline).foregroundStyle(.secondary)
            PhotosPicker(selection: $picked, maxSelectionCount: 40, matching: .images, preferredItemEncoding: .current,
                         photoLibrary: .shared()) {
                Label(picked.isEmpty ? "Choose photos" : "\(picked.count) photos chosen", systemImage: "photo.stack")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(maker.busy)
            .accessibilityIdentifier("choose-photos")
            Button {
                choosingSong = true
            } label: {
                Label(songName ?? "Choose a song (optional)", systemImage: "music.note").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(maker.busy)
            .accessibilityIdentifier("choose-song")
            .fileImporter(isPresented: $choosingSong, allowedContentTypes: [.audio]) { result in
                if case .success(let url) = result, let copy = Self.copyIn(url) {
                    song = copy
                    songName = url.lastPathComponent
                }
            }
            Button {
                Task { await maker.make(picked, song: song, songName: songName) }
            } label: {
                Label(maker.status ?? "Make the reel", systemImage: "wand.and.stars").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(picked.isEmpty || maker.busy)
            .accessibilityIdentifier("make-reel")
            Button {
                Task { await maker.makeSample() }
            } label: {
                Label("Try it with sample photos", systemImage: "sparkles").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(maker.busy)
            .accessibilityIdentifier("sample-reel")
            if maker.busy, let why = Device.slowdown {
                Label(why, systemImage: "thermometer.medium").font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("slowdown")
            }
            if let failure = maker.failure {
                Text(failure).font(.footnote).foregroundStyle(.orange)
                    .accessibilityIdentifier("reel-failure")
            }
            if let r = maker.result { ReelView(result: r, maker: maker) }
        }
    }

    static func copyIn(_ url: URL) -> URL? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dst = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: url, to: dst)
            return dst
        } catch {
            return nil
        }
    }
}

/// The reel PrePro cut: playing, ready to make into a video, with the photos in order and every decision's reason.
struct ReelView: View {
    let result: ReelResult
    let maker: ReelMaker
    @Environment(\.horizontalSizeClass) private var size
    @State private var draft = ""

    func asset(_ ref: String) -> String { String(ref.split(separator: ".").first ?? "") }

    var summary: String {
        var s = "\(result.story.items.count) shots · " + String(format: "%.1f", result.timeline.duration) + " s"
        if let song = result.song { s += " · " + song }
        return s
    }

    var body: some View {
        if size == .regular {               // iPad, or a wide window: the reel beside its decisions
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 10) { media }
                    .frame(width: 360)
                VStack(alignment: .leading, spacing: 10) { decisions }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                media
                decisions
            }
        }
    }

    @ViewBuilder var media: some View {
        ReelPlayerView(playback: result.playback, width: size == .regular ? 320 : 240)
        Text(summary).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
        ReelExportView(playback: result.playback)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(result.story.items.enumerated()), id: \.offset) { _, item in
                    if let img = result.thumbs[asset(item.ref)] {
                        Image(uiImage: img).resizable().scaledToFill().frame(width: 54, height: 96).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
            }
        }
        .accessibilityIdentifier("reel-cover")
    }

    @ViewBuilder var notes: some View {
        Text("Your notes").font(.subheadline.weight(.semibold)).padding(.top, 8)
        Text("Pause where you want a change and type it: “faster”, “let it breathe”, “no music”, “music quieter”, “change song”, "
             + "“another cover”, “cut this”, “big text: …”.")
            .font(.footnote).foregroundStyle(.secondary)
        HStack(spacing: 8) {
            TextField("A note at this point of the reel", text: $draft)
                .textFieldStyle(.roundedBorder)
                .submitLabel(.send)
                .onSubmit(send)
                .accessibilityIdentifier("note-field")
            Button("Add", action: send)
                .buttonStyle(.borderedProminent).tint(.prepro)
                .disabled(maker.busy || draft.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("note-add")
        }
        ForEach(result.notes.reversed()) { n in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: n.understood ? "text.bubble.fill" : "questionmark.bubble")
                    .foregroundStyle(n.understood ? Color.prepro : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Self.clock(n.t)) · “\(n.text)”").font(.footnote.weight(.semibold))
                    Text(n.reply).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button {
                    Task { await maker.removeNote(n.id) }
                } label: {
                    Image(systemName: "xmark.circle").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .disabled(maker.busy)
                .accessibilityLabel("Delete this note")
                .accessibilityHint(n.understood ? "Its change comes out of the reel" : "")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("note-\(n.id)")
        }
    }

    static func clock(_ t: Double) -> String { String(format: "%d:%04.1f", Int(t / 60), t.truncatingRemainder(dividingBy: 60)) }

    func send() {
        let text = draft
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty, !maker.busy else { return }
        let t = result.playback.time(at: Date())
        draft = ""
        Task { await maker.note(text, at: t) }
    }

    @ViewBuilder var decisions: some View {
        Text("What PrePro decided").font(.subheadline.weight(.semibold))
        Text("Tap a decision to turn it off, or an optional one to take it; tap again to undo. The reel is cut again.")
            .font(.footnote).foregroundStyle(.secondary)
        ForEach(result.timeline.suggestions, id: \.id) { s in
            let off = s.status == "rejected"
            Button {
                Task { await maker.toggle(s) }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: off ? "xmark.circle" : s.status == "optional" ? "circle" : "checkmark.circle.fill")
                        .foregroundStyle(off ? Color.secondary : Color.prepro)
                    Text(s.reason).font(.footnote).strikethrough(off).foregroundStyle(off ? Color.secondary : Color.primary)
                        .multilineTextAlignment(.leading)
                }
                .frame(minHeight: 32, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(maker.busy || s.key == nil || s.key == "hook")
            .accessibilityValue(off ? "off" : s.status == "optional" ? "optional" : "on")
            .accessibilityHint(s.key == nil || s.key == "hook" ? "" : off ? "Double-tap to put it back" : s.status == "optional" ? "Double-tap to take it" : "Double-tap to turn it off")
            .sensoryFeedback(.selection, trigger: s.status)
            .accessibilityIdentifier("decision-\(s.key ?? s.id)")
        }
        notes
    }
}

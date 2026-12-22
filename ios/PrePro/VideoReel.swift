import AVFoundation
import PhotosUI
import PreProCore
import SwiftUI
import UniformTypeIdentifiers

/// A reel from videos: the clips of a day (and a song), read and measured on the phone, cut as the desktop cuts them —
/// a day in my life in the order it happened, or, when you write lines, your words on video. The review, the live
/// preview, ✓/✕ and the export are the photo reel's.
extension ReelMaker {
    func makeVideos(_ items: [PhotosPickerItem], lines: String, song: URL?, songName: String?) async {
        result = nil
        failure = nil
        let started = Date()
        let folder = Self.freshFolder()
        var clips: [(url: URL, name: String)] = []
        for (k, item) in items.enumerated() {
            status = "Copying clip \(k + 1) of \(items.count)…"
            guard let media = try? await item.loadTransferable(type: PickedMedia.self), !media.isImage else { continue }
            let ext = media.url.pathExtension.isEmpty ? "mov" : media.url.pathExtension
            let copy = folder.appendingPathComponent(String(format: "VID_%04d.%@", k + 1, ext))
            do {
                try FileManager.default.moveItem(at: media.url, to: copy)
            } catch {
                continue
            }
            clips.append((copy, "footage/" + copy.lastPathComponent))
        }
        await cutVideos(clips, lines: lines, song: song, songName: songName, started: started)
    }

    /// The whole thing without the photo library: a day of sample clips (each with its time and place, as a phone
    /// records them) and a sample song, made on this phone.
    func makeSampleVideos(lines: String) async {
        result = nil
        failure = nil
        let started = Date()
        status = "Making sample clips…"
        let folder = Self.freshFolder()
        let made = await SampleClips.make(in: folder)
        await cutVideos(made.clips, lines: lines, song: made.song, songName: made.song == nil ? nil : "Sample song", started: started)
    }

    /// Your lines as the desktop's brief has them: each one, word for word, in order.
    static func brief(lines: String) -> CreatorBrief {
        var brief = CreatorBrief.empty
        let kept = lines.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        brief.rawText = kept.isEmpty ? "" : "Text:\n" + kept.joined(separator: "\n")
        brief.sources = kept.isEmpty ? [] : ["ui"]
        brief.rules = kept.enumerated().map { k, line in
            HardRule(kind: "text_line", target: line, anchor: "", value: .number(Double(k)), arg: [:], source: line, resolved: true)
        }
        return brief
    }

    private func cutVideos(_ clips: [(url: URL, name: String)], lines: String, song: URL?, songName: String?, started: Date) async {
        guard !clips.isEmpty else {
            failure = "None of those clips could be read."
            status = nil
            return
        }
        var music: (asset: Asset, clip: ClipAnalysis)?
        if let song {
            status = "Listening to the song…"
            music = await Task.detached(priority: .userInitiated) { try? PhotoShoot.song(song, name: songName) }.value
            if music == nil { failure = "The song couldn't be read, so the reel is cut to a steady beat." }
        }
        let videos = clips.map { VideoShoot.Video(name: $0.name, url: $0.url) }
        let brief = Self.brief(lines: lines)
        let tune = music, maker = self
        let made = await Task.detached(priority: .userInitiated) { () -> Result<(ProjectAnalysis, Direction, StoryPlan, PolishPlan, Timeline), Error> in
            do {
                let pa = try await VideoShoot.analyse(videos: videos, music: tune.map { [$0] } ?? [], note: { done, total, _ in
                    Task { @MainActor in maker.status = "Reading clip \(done + 1) of \(total)…" }
                })
                await MainActor.run { maker.status = "Cutting the reel…" }
                let brain = RulesBrain(pa, brief: brief)
                guard let d = try brain.directions().first else { throw ReelError.nothing }
                let story = try brain.story(d)
                let polish = try brain.polish(d, story: story)
                let tl = try Compiler.compile(pa, direction: d, story: story, polish: polish, brief: brief)
                return .success((pa, d, story, polish, tl))
            } catch {
                return .failure(error)
            }
        }.value
        switch made {
        case .success(let (pa, d, story, polish, tl)):
            var files: [String: URL] = [:]
            for a in pa.assets {
                if let c = clips.first(where: { $0.name == a.path }) { files[a.id] = c.url }
            }
            if let id = tune?.asset.id, let song { files[id] = song }
            status = "Getting the preview ready…"
            var thumbs: [String: UIImage] = [:]
            for it in story.items {
                let id = String(it.ref.split(separator: ".").first ?? "")
                if thumbs[id] == nil, let url = files[id], let img = await Self.still(url, at: it.t0 ?? 0) { thumbs[id] = img }
            }
            let lookup = files
            let renderer = await ReelResult.renderer(tl, files: lookup)
            result = ReelResult(analysis: pa, direction: d, story: story, timeline: tl, thumbs: thumbs,
                                seconds: Date().timeIntervalSince(started), song: songName, playback: ReelPlayback(renderer) { lookup[$0] },
                                base: (story, polish, d, tl), files: lookup, brief: brief)
        case .failure(let error):
            failure = "The reel couldn't be cut: \(error)"
        }
        status = nil
    }

    /// A still of a clip (upright) for the row of shots under the preview.
    static func still(_ url: URL, at t: Double) async -> UIImage? {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 240, height: 240)
        guard let got = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)) else { return nil }
        return UIImage(cgImage: got.image)
    }
}

/// The card on the home screen: clips from Photos (or the sample day), your lines if you want them on screen, a song.
struct VideoReelCard: View {
    let maker: ReelMaker
    @State private var picked: [PhotosPickerItem] = []
    @State private var lines = ""
    @State private var song: URL?
    @State private var songName: String?
    @State private var choosingSong = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Make a reel from videos").font(.headline)
            Text("Pick the clips of a day and a song. PrePro cuts your day in the order it happened, on the beat. Write lines below and they go on your clips instead, one by one.")
                .font(.subheadline).foregroundStyle(.secondary)
            PhotosPicker(selection: $picked, maxSelectionCount: 30, matching: .videos, preferredItemEncoding: .current,
                         photoLibrary: .shared()) {
                Label(picked.isEmpty ? "Choose clips" : "\(picked.count) clips chosen", systemImage: "film.stack")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(maker.busy)
            .accessibilityIdentifier("choose-clips")
            TextField("Your lines, one per line (optional)", text: $lines, axis: .vertical)
                .lineLimit(2...6)
                .textFieldStyle(.roundedBorder)
                .disabled(maker.busy)
                .accessibilityIdentifier("reel-lines")
            Button {
                choosingSong = true
            } label: {
                Label(songName ?? "Choose a song (optional)", systemImage: "music.note").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(maker.busy)
            .accessibilityIdentifier("choose-video-song")
            .fileImporter(isPresented: $choosingSong, allowedContentTypes: [.audio]) { result in
                if case .success(let url) = result, let copy = PhotoReelCard.copyIn(url) {
                    song = copy
                    songName = url.lastPathComponent
                }
            }
            Button {
                Task { await maker.makeVideos(picked, lines: lines, song: song, songName: songName) }
            } label: {
                Label(maker.status ?? "Make the reel", systemImage: "wand.and.stars").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(picked.isEmpty || maker.busy)
            .accessibilityIdentifier("make-video-reel")
            Button {
                Task { await maker.makeSampleVideos(lines: lines) }
            } label: {
                Label("Try it with sample clips", systemImage: "sparkles").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(maker.busy)
            .accessibilityIdentifier("sample-video-reel")
            if maker.busy, let why = Device.slowdown {
                Label(why, systemImage: "thermometer.medium").font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("slowdown")
            }
            if let failure = maker.failure {
                Text(failure).font(.footnote).foregroundStyle(.orange)
                    .accessibilityIdentifier("video-reel-failure")
            }
            if let r = maker.result { ReelView(result: r, maker: maker) }
        }
    }
}

/// A day of sample clips made on this phone: six short scenes of a day in Goa (a picture the camera drifts across,
/// in light that changes through the day), each stamped with its time and place as an iPhone records them, and a
/// sample song.
enum SampleClips {
    static let scenes: [(spec: PictureSynth.Spec, taken: String, move: (dx: Double, dy: Double, zoom: Double))] = [
        (.init(w: 1080, h: 1600, seed: 81, palette: "beach"), "07:12:10", (0.10, 0.0, 1.0)),
        (.init(w: 1080, h: 1600, seed: 84, palette: "cafe"), "09:31:00", (0.0, 0.0, 1.08)),
        (.init(w: 1080, h: 1600, seed: 85, palette: "food"), "12:40:45", (-0.08, 0.0, 1.0)),
        (.init(w: 1080, h: 1600, seed: 87, palette: "forest"), "15:22:05", (0.0, 0.08, 1.0)),
        (.init(w: 1080, h: 1600, seed: 88, palette: "sunset"), "18:16:40", (0.12, 0.0, 1.0)),
        (.init(w: 1080, h: 1600, seed: 90, palette: "city", noise: 12), "21:34:50", (0.0, 0.0, 1.1)),
    ]
    static let seconds = 4.0
    static let size = (w: 720, h: 1280)

    static func make(in folder: URL) async -> (clips: [(url: URL, name: String)], song: URL?) {
        var out: [(url: URL, name: String)] = []
        for (k, s) in scenes.enumerated() {
            let url = folder.appendingPathComponent(String(format: "VID_%04d.mov", k + 1))
            guard let cg = PhotoFrame.image(PictureSynth.picture(s.spec)) else { continue }
            if await write(cg, move: s.move, to: url, taken: "2026-10-10T\(s.taken)+0530") { out.append((url, "footage/" + url.lastPathComponent)) }
        }
        let sections = [SongSynth.Section("intro", 2, 0.3), SongSynth.Section("verse", 4, 0.6), SongSynth.Section("chorus", 8, 0.9),
                        SongSynth.Section("outro", 4, 0.35)]
        let y = SongSynth.song(bpm: 96, sections: sections, minor: false, seed: 21, sampleRate: 44100).0
        let song = try? SoundFile.write([y, y], rate: 44100, to: folder.appendingPathComponent("sample-song.wav"))
        return (out, song)
    }

    /// A clip of `image` with the camera drifting across it (or pushing in), with the creation date and place an iPhone
    /// writes in its own metadata.
    static func write(_ image: CGImage, move: (dx: Double, dy: Double, zoom: Double), to url: URL, taken: String) async -> Bool {
        try? FileManager.default.removeItem(at: url)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return false }
        let (w, h) = size
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w,
            kCVPixelBufferHeightKey as String: h, kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ])
        writer.add(input)
        let date = AVMutableMetadataItem()
        date.keySpace = .quickTimeMetadata
        date.key = AVMetadataKey.quickTimeMetadataKeyCreationDate.rawValue as NSString
        date.value = taken as NSString
        let place = AVMutableMetadataItem()
        place.keySpace = .quickTimeMetadata
        place.key = AVMetadataKey.quickTimeMetadataKeyLocationISO6709.rawValue as NSString
        place.value = "+15.5527+073.7517/" as NSString
        writer.metadata = [date, place]
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)
        let frames = Int(seconds * 30)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        for k in 0..<frames {
            while !input.isReadyForMoreMediaData { try? await Task.sleep(nanoseconds: 2_000_000) }
            guard let pool = adaptor.pixelBufferPool else { return false }
            var buffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let pb = buffer else { return false }
            CVPixelBufferLockBaseAddress(pb, [])
            if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: w, height: h, bitsPerComponent: 8,
                                   bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: space,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                let f = Double(k) / Double(frames - 1)
                let z = 1.0 + (move.zoom - 1.0) * f
                let scale = max(Double(w) / Double(image.width), Double(h) / Double(image.height)) * 1.15 * z
                let iw = Double(image.width) * scale, ih = Double(image.height) * scale
                let x = (Double(w) - iw) / 2 + move.dx * Double(w) * (f - 0.5)
                let y = (Double(h) - ih) / 2 + move.dy * Double(h) * (f - 0.5)
                ctx.interpolationQuality = .high
                ctx.draw(image, in: CGRect(x: x, y: y, width: iw, height: ih))
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            guard adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: 30)) else { return false }
        }
        input.markAsFinished()
        await writer.finishWriting()
        return writer.status == .completed
    }
}

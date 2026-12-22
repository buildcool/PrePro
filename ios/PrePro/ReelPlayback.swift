import AVFoundation
import Photos
import PreProCore
import SwiftUI

/// The cut PrePro made, playing on the phone: the frames the export will have (drawn smaller, live) with the mixed song
/// in time with them, looping like a reel; then the video itself (.mp4, 1080×1920), to share or save to Photos.
@MainActor @Observable
final class ReelPlayback {
    let renderer: ReelRenderer
    let fps: Double
    var status: String? = "Mixing the sound…"
    var playing = false
    var scrub = 0.0                                          // where the preview stands while paused, in seconds
    var exportProgress: Double?
    var exported: URL?
    var exportInfo: String?                                  // "13.2 s · 1080×1920": what the file holds
    var exportSeconds: Double?
    var saved = false
    var failure: String?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var sound: [[Float]]?
    @ObservationIgnored private var cache: (frame: Int, image: CGImage)?
    @ObservationIgnored private var startedAt: Date?
    @ObservationIgnored private var offset = 0.0
    @ObservationIgnored private var exporting: Task<Void, Never>?
    /// The smooth preview: the reel made small (360×640, the export's own renderer and sound) in the background, then
    /// played by AVPlayer, so playback never stutters on a busy phone and is exactly what the export will be. Until
    /// it is ready (and while paused) the frames are drawn live.
    var smooth: AVQueuePlayer?
    var smoothSeconds: Double?                               // how long it took to make (the debug report)
    @ObservationIgnored private var looper: AVPlayerLooper?
    @ObservationIgnored private let making = Canceller()
    static let previewScale = 1.0 / 3.0                      // 360×640 for a 9:16 reel

    init(_ renderer: ReelRenderer, file: @escaping @Sendable (String) -> URL?) {
        self.renderer = renderer
        fps = renderer.fps
        Task { await prepareSound(file) }
    }

    var duration: Double { renderer.duration }

    /// The sound, made off the main thread as the desktop makes it (the song cut, faded, levelled to −14 LUFS), as long
    /// as the picture so the loop stays in step.
    private func prepareSound(_ file: @escaping @Sendable (String) -> URL?) async {
        let tl = renderer.timeline, seconds = renderer.duration
        let made = await Task.detached(priority: .userInitiated) { () -> (channels: [[Float]], preview: URL?)? in
            guard let m = try? AudioMix.render(tl, file: file), m.lufsIn != nil else { return nil }       // silence: no song
            let n = min(m.channels[0].count, Int(seconds * AudioMix.rate))
            let trimmed = m.channels.map { Array($0.prefix(n)) }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("prepro-preview-\(UUID().uuidString).wav")
            return (channels: m.channels, preview: try? SoundFile.write(trimmed, rate: AudioMix.rate, to: url))
        }.value
        sound = made?.channels
        if let url = made?.preview, let p = try? AVAudioPlayer(contentsOf: url) {
            p.numberOfLoops = -1
            p.prepareToPlay()
            player = p
        }
        status = made == nil ? "No song: the reel plays silent." : nil
        makeSmooth()
    }

    /// Makes the smooth preview off the main thread with a twin renderer (its own clip readers), at low priority.
    private func makeSmooth() {
        let twin = renderer.twin(), sound = self.sound
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("prepro-smooth-\(UUID().uuidString).mp4")
        let scale = Self.previewScale
        making.task = Task(priority: .utility) { [weak self] in
            let started = Date()
            do {
                try await ReelExport.export(twin, sound: sound, to: url, scale: scale, bitrate: 2_500_000)
            } catch {
                try? FileManager.default.removeItem(at: url)
                return
            }
            guard !Task.isCancelled, let self else {
                try? FileManager.default.removeItem(at: url)
                return
            }
            self.useSmooth(url, seconds: Date().timeIntervalSince(started))
        }
    }

    private func useSmooth(_ url: URL, seconds: Double) {
        let t = time(at: Date())                              // where the live preview is, before the swap
        let q = AVQueuePlayer()
        q.actionAtItemEnd = .advance
        looper = AVPlayerLooper(player: q, templateItem: AVPlayerItem(url: url))
        smooth = q
        smoothSeconds = seconds
        if playing {                                          // swap over without a jump: same point, same sound
            player?.pause()
            q.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            q.play()
        }
    }

    /// Where the preview is now: the song's own clock while it plays (it loops itself), else the paused position.
    func time(at date: Date) -> Double {
        guard playing else { return scrub }
        if let q = smooth {
            let t = q.currentTime().seconds
            return t.isFinite ? min(max(0, t), duration) : scrub
        }
        if let p = player { return p.currentTime }
        guard let s = startedAt, duration > 0 else { return scrub }
        return (offset + date.timeIntervalSince(s)).truncatingRemainder(dividingBy: duration)
    }

    /// The frame at `t`, drawn at preview size (the next photo got ready half a second ahead of its cut).
    func frameImage(at t: Double) -> CGImage? {
        let k = min(max(0, renderer.frameCount - 1), max(0, Int(t * fps)))
        if let c = cache, c.frame == k { return c.image }
        renderer.prefetch(frame: k + Int(fps / 2))
        let img = renderer.image(frame: k, scale: Self.previewScale)
        if let img { cache = (k, img) }
        return img
    }

    func toggle() {
        if playing {
            scrub = time(at: Date())
            player?.pause()
            smooth?.pause()
            playing = false
            return
        }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback)
        try? session.setActive(true)
        if let q = smooth {
            q.seek(to: CMTime(seconds: scrub, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            q.play()
        } else {
            player?.currentTime = scrub
            player?.play()
        }
        startedAt = Date()
        offset = scrub
        playing = true
    }

    func seek(_ t: Double) {
        scrub = min(max(0, t), duration)
        guard playing else { return }
        smooth?.seek(to: CMTime(seconds: scrub, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        player?.currentTime = scrub
        startedAt = Date()
        offset = scrub
    }

    // MARK: - the video

    static func stamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f.string(from: Date())
    }

    /// Makes the .mp4 (H.264 + AAC, as the desktop's export), then reads back what it holds.
    func export() {
        guard exportProgress == nil else { return }
        if playing { toggle() }
        if smooth == nil { making.task?.cancel() }            // the full video first; the phone has one encoder to spare
        exportProgress = 0
        exported = nil
        exportInfo = nil
        saved = false
        failure = nil
        let r = renderer, sound = self.sound
        // switching apps mid-export: iOS gives the app some time to finish instead of stopping it at once
        let background = UIApplication.shared.beginBackgroundTask(withName: "Make the reel") { [weak self] in
            self?.exporting?.cancel()
        }
        exporting = Task {
            defer { UIApplication.shared.endBackgroundTask(background) }
            let started = Date()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("PrePro reel \(Self.stamp()).mp4")
            do {
                try await ReelExport.export(r, sound: sound, to: url) { p in Task { @MainActor in self.exportProgress = p } }
                let asset = AVURLAsset(url: url)
                let secs = try await asset.load(.duration).seconds
                let tracks = try await asset.loadTracks(withMediaType: .video)
                let size = try await tracks.first?.load(.naturalSize) ?? .zero
                exportInfo = String(format: "%.1f s · %d×%d", secs, Int(size.width.rounded()), Int(size.height.rounded()))
                exportSeconds = Date().timeIntervalSince(started)
                exported = url
            } catch RenderError.cancelled {
                failure = UIApplication.shared.applicationState == .background
                    ? "Stopped: PrePro was in the background too long. Keep it open while the video is made."
                    : "Stopped."
            } catch {
                failure = "The video couldn't be made: \(error)"
            }
            exportProgress = nil
        }
    }

    func cancelExport() { exporting?.cancel() }

    func saveToPhotos() async {
        guard let url = exported else { return }
        let allowed = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard allowed == .authorized || allowed == .limited else {
            failure = "PrePro isn't allowed to add to your photos. You can allow it in Settings › PrePro › Photos."
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
            }
            saved = true
        } catch {
            failure = "The video couldn't be saved: \(error.localizedDescription)"
        }
    }
}

/// Cancels its task when it goes away (with the playback that owns it), so a re-cut reel stops making the old preview.
final class Canceller: @unchecked Sendable {
    var task: Task<Void, Never>?
    deinit { task?.cancel() }
}

/// The smooth preview's picture: an AVPlayerLayer, filling the 9:16 frame as the drawn frames do.
struct SmoothPlayerView: UIViewRepresentable {
    let player: AVPlayer

    final class LayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let v = LayerView()
        v.playerLayer.videoGravity = .resizeAspect
        v.playerLayer.player = player
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ v: LayerView, context: Context) { v.playerLayer.player = player }
}

/// A WAV file of float samples (RIFF, IEEE float, interleaved), written byte by byte.
enum SoundFile {
    static func write(_ channels: [[Float]], rate: Double, to url: URL) throws -> URL {
        let ch = channels.count, n = channels.first?.count ?? 0
        var data = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(n * ch * 4)
        data.append(contentsOf: Array("RIFF".utf8))
        u32(4 + (8 + 16) + (8 + 4) + (8 + bytes))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        u32(16)
        u16(3)                                               // IEEE float
        u16(UInt16(ch))
        u32(UInt32(rate))
        u32(UInt32(rate) * UInt32(ch) * 4)
        u16(UInt16(ch * 4))
        u16(32)
        data.append(contentsOf: Array("fact".utf8))
        u32(4)
        u32(UInt32(n))
        data.append(contentsOf: Array("data".utf8))
        u32(bytes)
        var inter = [Float](repeating: 0, count: n * ch)
        for i in 0..<n {
            for c in 0..<ch { inter[i * ch + c] = channels[c][i] }
        }
        inter.withUnsafeBytes { data.append(contentsOf: $0) }
        try data.write(to: url)
        return url
    }
}

/// The live preview: the reel's frames with the song; tap to play or pause, drag to move through it.
struct ReelPlayerView: View {
    @Bindable var playback: ReelPlayback
    var width: CGFloat = 240

    var body: some View {
        VStack(spacing: 8) {
            TimelineView(.animation(minimumInterval: 1.0 / max(playback.fps, 1), paused: !playback.playing)) { context in
                let t = playback.time(at: context.date)
                ZStack {
                    if playback.playing, let q = playback.smooth {
                        SmoothPlayerView(player: q).aspectRatio(9.0 / 16.0, contentMode: .fit)
                    } else if let img = playback.frameImage(at: t) {
                        Image(decorative: img, scale: 1).resizable().aspectRatio(9.0 / 16.0, contentMode: .fit)
                    } else {
                        Color.black.aspectRatio(9.0 / 16.0, contentMode: .fit)
                    }
                    if !playback.playing {
                        Image(systemName: "play.circle.fill").font(.system(size: 56)).foregroundStyle(.white.opacity(0.9)).shadow(radius: 6)
                    }
                }
            }
            .frame(maxWidth: width)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture { playback.toggle() }
            .accessibilityElement()
            .accessibilityLabel(playback.playing ? "Pause the reel" : "Play the reel")
            .accessibilityValue(playback.smooth == nil ? "" : "smooth playback")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("reel-preview")
            Slider(value: Binding(get: { playback.scrub }, set: { playback.seek($0) }), in: 0...max(playback.duration, 0.1))
                .disabled(playback.playing)
                .frame(maxWidth: width)
                .accessibilityIdentifier("reel-scrub")
            if let s = playback.status {
                Text(s).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .background { keys }
    }

    /// A hardware keyboard (iPad, Mac): Space plays or pauses, ← → step a frame while paused.
    var keys: some View {
        Group {
            Button("Play or pause") { playback.toggle() }.keyboardShortcut(.space, modifiers: [])
            Button("Back a frame") { step(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("Forward a frame") { step(1) }.keyboardShortcut(.rightArrow, modifiers: [])
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    func step(_ frames: Double) {
        if playback.playing { playback.toggle() }
        playback.seek(min(max(playback.scrub + frames / max(playback.fps, 1), 0), playback.duration))
    }
}

/// The video: made on this phone, then shared or saved to Photos.
struct ReelExportView: View {
    @Bindable var playback: ReelPlayback

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let p = playback.exportProgress {
                ProgressView(value: p) {
                    Text("Making the video… \(Int(p * 100)) %").font(.subheadline)
                }
                .accessibilityIdentifier("export-progress")
                Button("Stop", role: .cancel) { playback.cancelExport() }
            } else {
                Button {
                    playback.export()
                } label: {
                    Label("Make the video (1080×1920)", systemImage: "film").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut("e", modifiers: .command)
                .accessibilityIdentifier("export-reel")
            }
            if let url = playback.exported, let info = playback.exportInfo {
                Text("Ready: \(info)").font(.subheadline.weight(.semibold)).accessibilityIdentifier("export-done")
                HStack {
                    ShareLink(item: url) {
                        Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("share-reel")
                    Button {
                        Task { await playback.saveToPhotos() }
                    } label: {
                        Label(playback.saved ? "Saved" : "Save to Photos", systemImage: playback.saved ? "checkmark" : "photo.on.rectangle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(playback.saved)
                    .accessibilityIdentifier("save-reel")
                }
            }
            if let f = playback.failure {
                Text(f).font(.footnote).foregroundStyle(.orange)
            }
        }
    }
}

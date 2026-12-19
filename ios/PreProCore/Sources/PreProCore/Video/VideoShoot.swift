import AVFoundation
import Foundation

/// A shoot with videos, analysed as the desktop's analyse_project does it (analyze/pipeline.py, context.py): every
/// clip's details, shots and sound; then kinds, softer-than-its-siblings blur, retakes, bursts, days and places on the
/// creator's clock, and the genre guess.
///
/// Faces are found by Vision (the desktop has its own detector: the same faces, boxes a little apart). Not on the
/// phone yet: transcripts (M4), screen-recording webcams.
public enum VideoShoot {
    static let screenWords = try! NSRegularExpression(
        pattern: "screen|gameplay|obs|record|capture|match|stream|valorant|bgmi|pubg|minecraft|fortnite|freefire", options: .caseInsensitive)
    static let memeWords = try! NSRegularExpression(
        pattern: "meme|reaction|bruh|lol|wtf|shock|facepalm|damage|vine|boom|sticker|cringe|wait.?what", options: .caseInsensitive)
    static let dayNames = try! NSRegularExpression(pattern: "ditl|day.?in.?(the|my).?life|my.?day|daily.?vlog|routine", options: .caseInsensitive)
    static let foodNames = try! NSRegularExpression(pattern: "cook|food|recipe|grwm|morning|routine|cafe", options: .caseInsensitive)
    static let comedySounds = try! NSRegularExpression(pattern: "laugh|scratch|boom|bruh|fail|airhorn|rimshot", options: .caseInsensitive)

    static func found(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    /// Faces in a video frame, found by Vision as in photos, stamped with the frame's time.
    public static let visionFaces: @Sendable (PhotoPixels, Double) -> [FaceBox] = { img, t in
        Faces.find(in: img).map { f in
            var b = f
            b.t = t
            return b
        }
    }

    // MARK: a clip's details

    /// probe(): what the desktop's ffprobe reads from a video, from AVFoundation — size, length, frame rate, rotation,
    /// sound, and the time stamps and place the camera wrote (the same tag names, so the clock reads them alike).
    public static func info(_ url: URL, name: String) async throws -> MediaInfo {
        let asset = AVURLAsset(url: url)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        let duration = try await asset.load(.duration).seconds
        let video = try await asset.loadTracks(withMediaType: .video).first
        let audio = try await asset.loadTracks(withMediaType: .audio).first
        var width: Int? = nil, height: Int? = nil, fps: Double? = nil, rotation = 0
        if let v = video {
            let (natural, transform, rate) = try await v.load(.naturalSize, .preferredTransform, .nominalFrameRate)
            width = Int(natural.width.rounded())
            height = Int(natural.height.rounded())
            fps = Py.round(Double(rate), 3)
            let angle = atan2(Double(transform.b), Double(transform.a)) * 180 / .pi
            rotation = ((Int((angle / 90).rounded()) * 90) % 360 + 360) % 360
        }
        var sampleRate: Int? = nil, channels: Int? = nil
        if let a = audio, let desc = try await a.load(.formatDescriptions).first,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
            sampleRate = Int(asbd.mSampleRate)
            channels = Int(asbd.mChannelsPerFrame)
        }
        var tags: [String: String] = [:]
        var created: String? = nil
        var location: GeoPoint? = nil
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        iso.timeZone = TimeZone(secondsFromGMT: 0)
        // The file's own boxes first (AVFoundation leaves out the keys ffmpeg and some apps keep in udta/meta), then
        // whatever AVFoundation adds.
        let boxed = MP4Meta.tags(url)
        if let s = boxed[Clock.appleCreationDate] { tags[Clock.appleCreationDate] = s }
        if let s = boxed["location"] ?? boxed["com.apple.quicktime.location.ISO6709"] {
            tags["location"] = s
            location = iso6709(s)
        }
        for item in try await asset.load(.metadata) {
            let key = item.identifier?.rawValue ?? ""
            if key.hasSuffix(Clock.appleCreationDate), tags[Clock.appleCreationDate] == nil, let s = try? await item.load(.stringValue) {
                tags[Clock.appleCreationDate] = s
            } else if key.contains("ISO6709") || key.hasSuffix("%A9xyz") || key.hasSuffix("©xyz"), location == nil,
                      let s = try? await item.load(.stringValue) {
                tags["location"] = s
                location = iso6709(s)
            }
        }
        if let d = try? await asset.load(.creationDate), let date = try? await d.load(.dateValue) {
            created = iso.string(from: date)
            tags["creation_time"] = created
        }
        if created == nil { created = tags[Clock.appleCreationDate] }
        return MediaInfo(path: name, size: size, formatName: "mov,mp4,m4a,3gp,3g2,mj2", duration: duration, hasVideo: video != nil,
                         hasAudio: audio != nil, isImage: false, width: width, height: height, fps: fps, vfr: false, rotation: rotation,
                         vcodec: nil, acodec: nil, pixFmt: nil, sampleRate: sampleRate, channels: channels, bitrate: nil,
                         creationTime: created, location: location, tags: tags)
    }

    /// parse_iso6709: "+15.5527+073.7517/" (and an altitude when there is one).
    static func iso6709(_ s: String) -> GeoPoint? {
        let re = try! NSRegularExpression(pattern: #"([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)?"#)
        guard let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        func group(_ i: Int) -> Double? {
            guard let r = Range(m.range(at: i), in: s) else { return nil }
            return Double(s[r])
        }
        guard let lat = group(1), let lon = group(2), (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
        return GeoPoint(lat: lat, lon: lon, alt: group(3))
    }

    /// initial_kind for a video without a folder to go by: a screen recording by its name, else decided after analysis.
    static func initialKind(_ name: String, duration: Double) -> (String, String) {
        let file = (name as NSString).lastPathComponent
        if found(screenWords, file) { return ("screen", "screen/gameplay folder or name") }
        if duration <= 4 && found(memeWords, file) { return ("meme_video", "short clip with a meme-like name") }
        return ("unknown", "decided after analysis")
    }

    // MARK: the shoot

    public struct Video: Sendable {
        public var name: String          // as the shoot calls it, e.g. "footage/VID_0001.mp4"
        public var url: URL
        public init(name: String, url: URL) {
            self.name = name
            self.url = url
        }
    }

    /// The shoot's analysis: videos as C01, C02 … in name order (then any photos as I01 …, then the songs, already
    /// heard). `note(done, total, what)` says how far it is.
    public static func analyse(videos: [Video], photos: [PhotoInput] = [], music: [(asset: Asset, clip: ClipAnalysis)] = [],
                               deviceZone: TimeZone = .current, now: Date = Date(),
                               faces: ((PhotoPixels, Double) -> [FaceBox])? = VideoShoot.visionFaces,
                               note: (@Sendable (Int, Int, String) -> Void)? = nil) async throws -> ProjectAnalysis {
        let started = Date()
        var pa = ProjectAnalysis(version: PhotoShoot.analysisVersion, root: "", assets: [], clips: [:], genres: [], speechLanguage: nil,
                                 stats: [:], warnings: [])
        let ordered = videos.stableSorted { Py.less($0.name, $1.name) }
        for (k, v) in ordered.enumerated() {
            let id = String(format: "C%02d", k + 1)
            note?(k, ordered.count, v.name)
            let info: MediaInfo
            do {
                info = try await Self.info(v.url, name: v.name)
            } catch {
                pa.warnings.append("cannot read \(v.name): \(error)")
                continue
            }
            let (kind, why) = initialKind(v.name, duration: info.duration)
            pa.assets.append(Asset(id: id, path: v.name, hash: PhotoFile.fastHash(v.url), kind: kind, kindReason: why, info: info,
                                   tags: [], notes: [], userTags: []))
            var clip = PhotoShoot.emptyClip(id)
            do {
                if info.hasAudio {
                    let y = try await ClipSound.read(v.url)
                    clip.speech = ClipSound.speech(y)
                    clip.silences = ClipSound.invert(clip.speech, total: Double(y.count) / Double(ClipSound.rate), minLen: 0.3)
                    clip.audio = ClipSound.report(y, speech: clip.speech)
                }
                let r = try await VideoFrames.analyse(v.url, assetId: id, faces: kind == "meme_video" ? nil : faces)
                clip.shots = r.shots
                if kind == "meme_video" { for i in clip.shots.indices { clip.shots[i].flags = [] } }
            } catch {
                clip.errors.append("\(type(of: error)): \(error)")
            }
            pa.clips[id] = clip
        }
        for (k, p) in photos.stableSorted(by: { Py.less($0.name, $1.name) }).enumerated() {
            let id = String(format: "I%02d", k + 1)
            let info = MediaInfo(path: p.name, size: p.size, formatName: p.formatName, duration: 0.04, hasVideo: true, hasAudio: false,
                                 isImage: true, width: p.width, height: p.height, fps: 25.0, vfr: false,
                                 rotation: [3: 180, 6: 90, 8: 270][p.orientation] ?? 0, vcodec: nil, acodec: nil, pixFmt: nil,
                                 sampleRate: nil, channels: nil, bitrate: nil, creationTime: p.creationTime, location: p.location, tags: [:])
            pa.assets.append(Asset(id: id, path: p.name, hash: p.hash, kind: "image", kindReason: "photo", info: info, tags: [], notes: [],
                                   userTags: []))
            var clip = PhotoShoot.emptyClip(id)
            clip.shots = [PhotoShoot.shot(id, p, duration: info.duration)]
            pa.clips[id] = clip
        }
        for m in music {
            pa.assets.append(m.asset)
            pa.clips[m.asset.id] = m.clip
        }
        for i in pa.assets.indices { refineKind(&pa.assets[i], pa.clips[pa.assets[i].id]) }
        let broll = pa.assets.filter { $0.kind == "broll" }.map(\.id)
        relativeBlur(&pa, ids: broll)
        PhotoShoot.duplicateGroups(&pa, ids: broll, maxDist: 10, prefix: "dup")
        PhotoShoot.duplicateGroups(&pa, ids: pa.assets.filter { $0.kind == "image" }.map(\.id), maxDist: 12, prefix: "burst")
        PhotoShoot.clusterContext(&pa, deviceZone: deviceZone, now: now)
        pa.genres = genres(pa, deviceZone: deviceZone, now: now)
        pa.stats["context_version"] = Double(PhotoShoot.contextVersion)
        pa.stats["assets"] = Double(pa.assets.count)
        pa.stats["analysis_seconds"] = Py.round(Date().timeIntervalSince(started), 1)
        var footage = 0.0
        for a in pa.assets where a.info.hasVideo && !a.info.isImage { footage += a.info.duration }
        pa.stats["footage_seconds"] = Py.round(footage, 1)
        note?(ordered.count, ordered.count, "")
        return pa
    }

    /// refine_kind for a clip decided after analysis: a screen recording (still text over moving content), talking
    /// (speech and words), else B-roll.
    static func refineKind(_ a: inout Asset, _ ca: ClipAnalysis?) {
        guard a.kind == "unknown", let ca else { return }
        let words = ca.transcript?.words.count ?? 0
        let face = ca.shots.map(\.faceRatio).max() ?? 0
        let still = ca.shots.map(\.staticRatio).max() ?? 0
        let hud = ca.shots.map(\.hud).max() ?? 0
        let motion = ca.shots.map(\.motion).max() ?? 0
        let speech = ca.audio.speechRatio
        if 0.01 < still && still < 0.6 && hud > 0.06 && motion > 0.04 && face < 0.5 {
            a.kind = "screen"
            a.kindReason = "static text/HUD regions (\(Py.fixed(still * 100, 0))%, edges \(Py.fixed(hud * 100, 0))%) over moving content"
        } else if speech >= 0.3 && words >= 5 {
            a.kind = "aroll"
            a.kindReason = "speech \(Py.fixed(speech * 100, 0))%, \(words) words, face \(Py.fixed(face * 100, 0))%"
        } else {
            a.kind = "broll"
            a.kindReason = "little speech (\(Py.fixed(speech * 100, 0))%)"
        }
    }

    /// relative_blur: a shot far softer than its siblings is blurry even when it is sharp enough on its own.
    static func relativeBlur(_ pa: inout ProjectAnalysis, ids: [String]) {
        let vals = ids.flatMap { pa.clips[$0]?.shots ?? [] }.map(\.sharpness).filter { $0 > 0 }
        guard vals.count >= 3 else { return }
        let med = Py.median(vals)
        for id in ids {
            guard let n = pa.clips[id]?.shots.count else { continue }
            for i in 0..<n {
                guard var s = pa.clips[id]?.shots[i], s.sharpness < 0.06 * med, !s.flags.contains("blurry") else { continue }
                s.flags.append("blurry")
                s.quality = Py.round(max(0.0, s.quality - 0.4), 3)
                pa.clips[id]?.shots[i] = s
            }
        }
    }

    // MARK: context.py guess_genres

    /// day_shape: the main shooting day of the video clips — how many it holds, its share of the dated clips, and the
    /// hours from its first clip to its last.
    static func dayShape(_ pa: ProjectAnalysis, deviceZone: TimeZone, now: Date) -> (clips: Int, share: Double, first: LocalTime, last: LocalTime, hours: Double)? {
        let zone = pa.stats["utc_offset_min"].flatMap { TimeZone(secondsFromGMT: Int(($0 * 60).rounded())) }
        var times: [LocalTime] = []
        for a in pa.assets where ["broll", "aroll"].contains(a.kind) && a.info.hasVideo && !a.info.isImage {
            if let t = Clock.plausible(Clock.localTime(a.info.clipTimes, zone: zone, deviceZone: deviceZone), now: now) { times.append(t) }
        }
        guard !times.isEmpty else { return nil }
        var count: [String: Int] = [:]
        var order: [String] = []
        for t in times {
            let d = Clock.shootingDay(t)
            if count[d] == nil { order.append(d) }
            count[d, default: 0] += 1
        }
        var day = order[0]
        for d in order where count[d]! > count[day]! { day = d }        // Counter.most_common: the first of the most
        let on = times.filter { Clock.shootingDay($0) == day }.sorted { $0.date < $1.date }
        return (count[day]!, Double(count[day]!) / Double(times.count), on[0], on[on.count - 1],
                on[on.count - 1].date.timeIntervalSince(on[0].date) / 3600)
    }

    /// guess_genres: which formats this footage suits, best first, each with its reason.
    public static func genres(_ pa: ProjectAnalysis, deviceZone: TimeZone = .current, now: Date = Date()) -> [GenreGuess] {
        func of(_ kind: String) -> [Asset] { pa.assets.filter { $0.kind == kind } }
        func dur(_ xs: [Asset]) -> Double { xs.reduce(0.0) { $0 + $1.info.duration } }
        let arollT = dur(of("aroll")), brollT = dur(of("broll")), screenT = dur(of("screen"))
        let videoT = arollT + brollT + screenT + 1e-6
        let places = pa.stats["places"] ?? 0, days = pa.stats["days"] ?? 0
        let music = of("music").count
        let motion = of("broll").flatMap { pa.clips[$0.id]?.shots ?? [] }.map(\.motion)
        let meanMotion = motion.isEmpty ? 0.0 : motion.reduce(0.0, +) / Double(motion.count)
        let tags = pa.assets.flatMap { pa.clips[$0.id]?.shots ?? [] }.flatMap(\.tags).joined(separator: " ")
        let foodHint = ["food", "plate", "cooking", "coffee", "kitchen"].contains { tags.contains($0) }
            || pa.assets.contains { found(foodNames, $0.path) }
        let vertical = pa.assets.filter { a in
            guard ["aroll", "broll"].contains(a.kind), let ds = a.info.displaySize else { return false }
            return ds.h > ds.w
        }.count
        var out: [GenreGuess] = []
        func add(_ pb: String, _ score: Double, _ why: String) { out.append(GenreGuess(playbook: pb, score: Py.round(min(1.0, score), 3), why: why)) }
        func pct(_ x: Double) -> String { Py.fixed(x * 100, 0) + "%" }
        func b(_ x: Bool) -> Double { x ? 1 : 0 }

        if screenT / videoT > 0.5 { add("gaming", 0.9, "\(pct(screenT / videoT)) of footage is screen/gameplay") }
        if arollT / videoT > 0.6 && brollT / videoT < 0.35 {
            add("talking_head", 0.75 + 0.2 * (arollT / videoT), "\(pct(arollT / videoT)) talking footage")
            add("podcast_clip", 0.45, "long talking footage can be clipped into Shorts")
        }
        if arollT > 0 && brollT > 0 {
            let s = 0.55 + 0.15 * min(places, 3) / 3 + 0.1 * min(days, 3) / 3 + 0.1 * (brollT / videoT)
            add("story_vlog", s, "talking + B-roll across \(Int(places == 0 ? 1 : places)) place(s), \(Int(days == 0 ? 1 : days)) day(s)")
        }
        let mtags = of("music").compactMap { pa.clips[$0.id]?.music }.map { Set($0.moodTags) }
        let hasHype = mtags.contains { !$0.isDisjoint(with: ["hype", "energetic"]) }
        let hasCine = mtags.contains { !$0.isDisjoint(with: ["epic", "happy", "warm", "chill", "calm", "upbeat"]) && !$0.contains("hype") }
        if brollT / videoT > 0.3 && music > 0 {
            let talk = arollT / videoT
            add("travel_film", 0.45 + 0.25 * (brollT / videoT) + 0.1 * b(places > 1) + 0.05 * b(days > 1) + 0.1 * b(hasCine) - 0.3 * talk,
                "\(Py.fixed(brollT, 0)) s of B-roll and music" + (places > 1 ? " across \(Int(places)) places" : "") + " — a wordless film cut to the music")
            let energy = meanMotion > 0.2 ? "lots of movement" : (meanMotion > 0.08 ? "some movement" : "mostly calm shots")
            add("hype_reel", 0.45 + min(0.35, meanMotion * 0.6) + 0.15 * b(hasHype) + 0.1 * b(brollT < 60) - 0.15 * (arollT / videoT),
                "\(energy) in the B-roll" + (hasHype ? ", and a high-energy track" : "") + (meanMotion > 0.08 ? "" : " — a hype cut would be a stretch"))
        }
        let shape = dayShape(pa, deviceZone: deviceZone, now: now)
        let nPhotos = of("image").filter { pa.clips[$0.id] != nil }.count
        var day: Double? = nil
        if let sh = shape, sh.clips >= 5, sh.hours >= 3.0, sh.share >= 0.75, brollT / videoT >= 0.5, nPhotos <= sh.clips {
            let named = pa.assets.contains { found(dayNames, $0.path) }
            let d = 0.66 + 0.25 * min(1.0, (sh.hours - 3.0) / 5.0) + 0.06 * b(sh.clips >= 10) + 0.1 * b(named)
            day = d
            add("day_in_life", d, "\(sh.clips) clips from one day, \(Clock.stamp(sh.first)) to \(Clock.stamp(sh.last))"
                + " — your day in the order it happened, cut on the beat, with small time stamps")
        }
        if brollT / videoT > 0.5 && (foodHint || (meanMotion < 0.25 && vertical > 0)) {
            add("aesthetic", 0.6 + 0.25 * b(foodHint) - (day != nil && day! != 0 ? 0.1 : 0.0),
                "calm close-ups / routine footage" + (foodHint ? " with food" : ""))
        }
        let memes = of("meme_image").count + of("meme_video").count
        let comedicSfx = of("sfx").contains { found(comedySounds, $0.path) }
        let lines = of("aroll").compactMap { pa.clips[$0.id]?.transcript }.flatMap(\.segments)
        let punchy = Double(lines.filter { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("!") || Py.words($0.text).count <= 4 }.count)
            / Double(max(1, lines.count))
        if arollT > 0 && (memes > 0 || comedicSfx) && punchy >= 0.25 && brollT / videoT < 0.35 {
            add("comedy", 0.7 + 0.15 * b(memes > 0) + 0.1 * b(comedicSfx) + 0.15 * min(1.0, punchy),
                "short punchy lines with \(memes) meme(s)" + (comedicSfx ? " and comedy sound effects" : "") + " in the folder")
        }
        if videoT > 45 && brollT > 10 { add("teaser", 0.4, "enough strong moments for a 15–30 s teaser that sells the full video") }
        let photos = of("image").filter { pa.clips[$0.id] != nil }
        if !photos.isEmpty && (videoT < 5 || (photos.count >= 3 && Double(photos.count) * 1.5 >= 0.5 * videoT)) {
            let one = photos.count == 1
            add("photo_reel", (videoT < 5 ? 0.9 : 0.62) + 0.05 * b(music > 0),
                (one ? "one photo" : "\(photos.count) photos") + (music > 0 ? " and a song" : "")
                + (one ? " — your words on the photo, timed to the music" : " — a photo reel cut on the beat"))
        }
        if out.isEmpty { add("story_vlog", 0.4, "default") }
        return out.stableSorted { $0.score > $1.score }
    }
}

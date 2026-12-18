import AVFoundation
import XCTest
@testable import PreProCore

/// Vision finds the faces the desktop's detector finds, the same way up: on frames of a real face (Intel's sample
/// video, CC BY 4.0, downloaded by the CI into $PREPRO_FACE_VIDEO), measured like a photo (the 480 px thumbnail), every
/// face the desktop saw has a Vision face on it (Golden/photos/faces.json). Text beside a face depends on it.
final class FacesTests: XCTestCase {
    struct Golden: Decodable {
        struct Frame: Decodable {
            let t: Double
            let size: [Int]
            let boxes: [FaceBox]
        }

        let video: String
        let frames: [Frame]
    }

    func testNoFaceInALandscape() {
        let pic = PictureSynth.picture(.init(w: 480, h: 360, seed: 81, palette: "beach", shapes: 7, noise: 8, dx: 0, dy: 0, blur: 0,
                                             dim: nil, faces: []))
        XCTAssertEqual(Faces.find(in: pic), [])
    }

    /// The video analysis with Vision finding the faces: a face in as many frames as the desktop saw one, and the
    /// face's path over time where the desktop's was (Golden/videos/face_video.json).
    func testVisionFollowsTheFaceInAVideoAsTheDesktopDoes() async throws {
        guard let path = ProcessInfo.processInfo.environment["PREPRO_FACE_VIDEO"], FileManager.default.fileExists(atPath: path) else {
            throw XCTSkip("the face video isn't here (the CI downloads it; set PREPRO_FACE_VIDEO to run this locally)")
        }
        struct Want: Decodable {
            struct Shot: Decodable {
                let t0: Double, t1: Double, camera_move: String, flags: [String], face_ratio: Double
                let track: [[Double]]
            }
            let shots: [Shot]
        }
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil))
        let want = try JSONDecoder().decode(Want.self, from: Data(contentsOf: dir.appendingPathComponent("videos/face_video.json")))
        let r = try await VideoFrames.analyse(URL(fileURLWithPath: path), assetId: "C01", faces: VideoShoot.visionFaces)
        XCTAssertEqual(r.shots.count, want.shots.count, "shots")
        for (s, w) in zip(r.shots, want.shots) {
            XCTAssertEqual(s.cameraMove, w.camera_move, "camera move")
            XCTAssertEqual(s.flags, w.flags, "flags")
            XCTAssertEqual(s.faceRatio, w.face_ratio, accuracy: 0.1, "frames with a face")
            var matched = 0, worst = 0.0
            for p in w.track {
                guard let q = s.track.first(where: { abs($0[0] - p[0]) < 0.01 }) else { continue }
                matched += 1
                worst = max(worst, abs(q[1] - p[1]), abs(q[2] - p[2]))
                XCTAssertEqual(q[1], p[1], accuracy: 0.08, "face x at \(p[0]) s")
                XCTAssertEqual(q[2], p[2], accuracy: 0.1, "face y at \(p[0]) s")
            }
            XCTAssertGreaterThanOrEqual(Double(matched), 0.8 * Double(w.track.count), "the face's path: \(matched) of \(w.track.count) points")
            print("FACES video: faces in \(s.faceRatio) of frames (desktop \(w.face_ratio)), path \(matched)/\(w.track.count) points, worst \(Py.round(worst, 3))")
        }
    }

    func testVisionFindsTheFaceTheDesktopFinds() async throws {
        guard let path = ProcessInfo.processInfo.environment["PREPRO_FACE_VIDEO"], FileManager.default.fileExists(atPath: path) else {
            throw XCTSkip("the face video isn't here (the CI downloads it; set PREPRO_FACE_VIDEO to run this locally)")
        }
        let g = try PhotoAnalysisTests.golden(Golden.self, "faces.json")
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        for f in g.frames {
            let (cg, _) = try await gen.image(at: CMTime(seconds: f.t, preferredTimescale: 600))
            let thumb = Pillow.thumbnail(try XCTUnwrap(PhotoPixels(cgImage: cg)))
            XCTAssertEqual([thumb.width, thumb.height], f.size, "frame at \(f.t) s")
            let found = Faces.find(in: thumb)
            print("FACES t=\(f.t) vision=\(found.map { [$0.x, $0.y, $0.w, $0.h, $0.conf].map { Py.round($0, 3) } }) desktop=\(f.boxes.map { [$0.x, $0.y, $0.w, $0.h].map { Py.round($0, 3) } })")
            for b in f.boxes {
                let near = found.filter { abs($0.x - b.x) < 0.1 && abs($0.y - b.y) < 0.12 }
                XCTAssertFalse(near.isEmpty, "t=\(f.t): the desktop's face at (\(b.x), \(b.y)) — Vision: \(found)")
                if let v = near.first {
                    XCTAssertGreaterThan(v.w / b.w, 0.5, "t=\(f.t): about the same size")
                    XCTAssertLessThan(v.w / b.w, 2.0, "t=\(f.t): about the same size")
                    XCTAssertGreaterThanOrEqual(v.conf, 0.6)
                }
            }
        }
    }
}

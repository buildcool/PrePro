import Foundation
import PreProCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// When the rules don't understand a typed note ("make the beach bit snappier", "lose the song"), Apple's on-device
/// model rewrites it as one command the rules do understand, and the rules make the edit — so every edit is still
/// one PrePro can explain and undo. Only the note's words go to the model, and the model runs on this iPhone: no
/// photo, clip, file name or place leaves it. Without Apple Intelligence (an older iPhone, or turned off) the
/// rules' own answer stands.
enum NoteReader {
    /// What the on-device model chose, as the phrase the rules read ("faster", "big text: goa forever"), or nil.
    static func rewrite(_ note: String, cover: Bool) async -> String? {
        #if canImport(FoundationModels)
        guard case .available = SystemLanguageModel.default.availability else { return nil }
        let session = LanguageModelSession(instructions: instructions(cover: cover))
        guard let answer = try? await session.respond(to: note, generating: NoteRewrite.self) else { return nil }
        return answer.content.command.phrase(words: answer.content.words, cover: cover)
        #else
        return nil
        #endif
    }

    static func instructions(cover: Bool) -> String {
        """
        A creator is reviewing a short vertical video cut on the beat of a song: \(cover ? "photos" : "clips of their day"), \
        each holding a few beats. They typed a note about the point of the video they are looking at. Choose the one \
        command that does what the note asks. faster: this shot is too long or boring. letItBreathe: hold this shot \
        longer. cutThis: drop this shot. noMusic, musicQuieter, musicLouder, changeSong: the song. another\(cover ? "Cover" : "Hook"): \
        open the video on a different shot. bigText or smallText: put words on screen (give the exact words). removeText: \
        take the words off. slowMo: play this clip slower. none: nothing here fits, or the note is not about editing.
        """
    }
}

#if canImport(FoundationModels)
@Generable
enum NoteCommand {
    case faster, letItBreathe, cutThis, noMusic, musicQuieter, musicLouder, changeSong, anotherCover, anotherHook
    case bigText, smallText, removeText, slowMo, none

    func phrase(words: String, cover: Bool) -> String? {
        let w = words.trimmingCharacters(in: .whitespacesAndNewlines)
        switch self {
        case .faster: return "faster"
        case .letItBreathe: return "let it breathe"
        case .cutThis: return "cut this"
        case .noMusic: return "no music"
        case .musicQuieter: return "music quieter"
        case .musicLouder: return "music louder"
        case .changeSong: return "change song"
        case .anotherCover, .anotherHook: return cover ? "another cover" : "another hook"
        case .bigText: return w.isEmpty ? nil : "big text: \(w)"
        case .smallText: return w.isEmpty ? nil : "small text: \(w)"
        case .removeText: return "remove the text"
        case .slowMo: return "slow-mo"
        case .none: return nil
        }
    }
}

@Generable
struct NoteRewrite {
    @Guide(description: "The one command that does what the note asks, or none")
    var command: NoteCommand
    @Guide(description: "Only for bigText or smallText: the exact words to show on screen, at most eight words; otherwise empty")
    var words: String
}
#endif

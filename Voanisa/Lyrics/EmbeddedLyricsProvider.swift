import Foundation

/// Reads lyrics embedded in the audio file's tags (ID3 USLT, MP4 ©lyr,
/// Vorbis LYRICS, APEv2 Lyrics).
enum EmbeddedLyricsProvider {
    static func lyrics(for track: LyricsTrack) -> LyricsDocument {
        guard let url = track.fileURL,
              let tags = RustCore.tags(url: url),
              let raw = tags.lyrics?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let document = LyricsImportStore.parse(
                  text: raw,
                  fileExtension: "lrc",
                  source: "Embedded"
              ) else {
            return .empty
        }
        return document
    }
}

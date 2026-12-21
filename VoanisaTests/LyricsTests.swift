import XCTest
@testable import Voanisa

final class LyricsTests: XCTestCase {
    func testLRCReadsRubyAsTransliterationAndTranslation() {
        let lines = LRC.parse("""
        [00:01.00][漢字]{かんじ}
        [00:01.00][tr:meaning]
        [00:05.00]plain
        """)

        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].text, "漢字")
        XCTAssertEqual(lines[0].transliteration, "かんじ")
        XCTAssertEqual(lines[0].translation, "meaning")
        XCTAssertEqual(lines[1].text, "plain")
    }

    func testPlainLyricsWithoutTimestampsRemainUnsynced() throws {
        let document = try XCTUnwrap(
            LyricsImportStore.parse(text: "第一行\n[漢字]{かんじ}", fileExtension: "txt")
        )

        XCTAssertFalse(document.isSynced)
        XCTAssertEqual(document.lines.map(\.text), ["第一行", "[漢字]{かんじ}"])
    }

    func testRubyParserKeepsUnmatchedBracketsAsText() {
        let segments = RubyText.parse("[漢字]{かんじ} [not ruby] tail")

        XCTAssertEqual(segments.map(\.base).joined(), "漢字 [not ruby] tail")
        XCTAssertEqual(segments.first?.ruby, "かんじ")
    }
}

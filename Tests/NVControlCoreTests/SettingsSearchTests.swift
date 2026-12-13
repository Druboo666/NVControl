import XCTest
@testable import NVControlCore

final class SettingsSearchTests: XCTestCase {
    func testWhitespaceKeepsSelectedMode() {
        let query = SettingsSearch(" \n\t ")
        XCTAssertTrue(query.isEmpty)
        XCTAssertTrue(query.matches("DLSS"))
    }

    func testVietnameseWithoutAccentsAndWithReorderedWords() {
        let query = SettingsSearch("  tre   DO ")
        XCTAssertTrue(query.matches("Độ trễ thấp".decomposedStringWithCanonicalMapping))
        XCTAssertFalse(query.matches("Độ sáng màn hình"))
    }

    func testDriverKeysAndLocalizedWordsCanBeCombined() {
        let query = SettingsSearch("game NVMTL_game_gpu")
        XCTAssertTrue(query.matches("NVMTL_GAME_GPU_PRIORITY Ưu tiên game"))
        XCTAssertFalse(query.matches("NVMTL_GAME_LOWER_BACKGROUND Game Mode"))
    }
}

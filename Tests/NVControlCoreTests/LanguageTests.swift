import XCTest
@testable import NVControlCore

final class LanguageTests: XCTestCase {
    func testEnglishFallbackAndRememberedLanguages() {
        XCTAssertEqual(AppLanguage.resolve(nil), .en)
        XCTAssertEqual(AppLanguage.resolve("unknown"), .en)
        for language in AppLanguage.allCases {
            XCTAssertEqual(AppLanguage.resolve(language.rawValue), language)
        }
        XCTAssertEqual(AppLanguage.resolve("ru").displayName, "Русский")
    }

    func testSimplifiedChineseKeepsExistingPreferences() throws {
        XCTAssertEqual(AppLanguage.resolve(nil, fallback: .zh), .zh)
        XCTAssertEqual(AppLanguage.resolve("unknown", fallback: .zh), .zh)
        XCTAssertEqual(AppLanguage.resolve("en", fallback: .zh), .en)
        XCTAssertEqual(AppLanguage.resolve("zh").displayName, "简体中文")
        XCTAssertEqual(AppLanguage.resolve("vi").displayName, "Tiếng Việt")
        XCTAssertEqual(AppLanguage.resolve("bn").displayName, "বাংলা")
        XCTAssertEqual(AppLanguage.resolve("en").displayName, "English")
        let update: LocalizedText = "Update v\("2.0") is available"
        XCTAssertEqual(update.translated(using: ChineseStrings.table), "发现新版本 v2.0")
        XCTAssertEqual(ChineseStrings.table["Basic"], "基础")
        XCTAssertEqual(ChineseStrings.table["Language"], "语言")
        let setting = try XCTUnwrap(DriverCatalog.byId["color-compression"])
        let label = try XCTUnwrap(ChineseStrings.table[setting.title])
        XCTAssertTrue(SettingsSearch("显存").matches(label))
    }

    func testTranslationTablesKeepAllKeysAndFormatting() {
        let zh = ChineseStrings.table
        XCTAssertEqual(Set(zh.keys), Set(BanglaStrings.table.keys))
        XCTAssertEqual(zh.count, ChineseStrings.interface.count + ChineseStrings.settings.count)
        checkFormats(zh)
        checkFormats(RussianStrings.table)
    }

    func testRussianCoverageAndFormatting() {
        let ru = RussianStrings.table
        XCTAssertEqual(Set(ru.keys), Set(BanglaStrings.table.keys))
        XCTAssertEqual(ru.count, RussianStrings.interface.count + RussianStrings.settings.count)
        let update: LocalizedText = "Update v\("2.0") is available"
        XCTAssertEqual(update.translated(using: ru), "Доступна версия v2.0")
        XCTAssertEqual(ru["Basic"], "Основные")
    }

    private func checkFormats(_ table: [String: String]) {
        for (source, translation) in table {
            XCTAssertFalse(translation.isEmpty)
            // Interpolated text may be reordered. printf arguments must retain their order.
            func slots(_ s: String) -> [String] { s.matches(of: /\{\d+\}/).map { String($0.output) }.sorted() }
            func formats(_ s: String) -> [String] { s.matches(of: /%(?:\.\d+)?[dfs%@]/).map { String($0.output) } }
            XCTAssertEqual(slots(source), slots(translation), source)
            XCTAssertEqual(formats(source), formats(translation), source)
        }
    }
}

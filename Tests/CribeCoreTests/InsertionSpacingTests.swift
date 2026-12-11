import XCTest
@testable import CribeCore

/// Пробел перед диктовкой: в пустое поле — как было, после текста — с пробелом.
final class InsertionSpacingTests: XCTestCase {

    func testEmptyFieldOrStartGetsNoSpace() {
        XCTAssertEqual(InsertionSpacing.prefixed("Привет.", context: .atStart), "Привет.")
    }

    func testUnknownFieldIsInsertedAsBefore() {
        XCTAssertEqual(InsertionSpacing.prefixed("Привет.", context: .unknown), "Привет.")
    }

    func testAfterSentenceOrWordGetsSpace() {
        XCTAssertEqual(InsertionSpacing.prefixed("А таблицы?", context: .after(".")), " А таблицы?")
        XCTAssertEqual(InsertionSpacing.prefixed("и ещё", context: .after("т")), " и ещё")
        XCTAssertEqual(InsertionSpacing.prefixed("Да", context: .after("!")), " Да")
        XCTAssertEqual(InsertionSpacing.prefixed("Да", context: .after(",")), " Да")
    }

    func testAfterWhitespaceOrNewlineGetsNoSpace() {
        XCTAssertEqual(InsertionSpacing.prefixed("Да", context: .after(" ")), "Да")
        XCTAssertEqual(InsertionSpacing.prefixed("Да", context: .after("\n")), "Да")
        XCTAssertEqual(InsertionSpacing.prefixed("Да", context: .after("\t")), "Да")
        XCTAssertEqual(InsertionSpacing.prefixed("Да", context: .after("\u{00A0}")), "Да")
    }

    func testAfterOpeningBracketOrQuoteGetsNoSpace() {
        for opener: Character in ["(", "[", "«", "„", "/"] {
            XCTAssertEqual(InsertionSpacing.prefixed("текст", context: .after(opener)), "текст", "\(opener)")
        }
    }

    /// Прямые кавычки бывают закрывающими, а дефисом в переписке пишут тире — после них
    /// слипшееся слово хуже лишнего пробела.
    func testAfterStraightQuoteOrHyphenGetsSpace() {
        XCTAssertEqual(InsertionSpacing.prefixed("и ушёл", context: .after("\"")), " и ушёл")
        XCTAssertEqual(InsertionSpacing.prefixed("и ушёл", context: .after("'")), " и ушёл")
        XCTAssertEqual(InsertionSpacing.prefixed("столица", context: .after("-")), " столица")
    }

    /// Невидимые символы веб-редакторов — как пробел.
    func testAfterZeroWidthCharactersGetsNoSpace() {
        for invisible: Character in ["\u{200B}", "\u{FEFF}", "\u{2060}"] {
            XCTAssertEqual(InsertionSpacing.prefixed("Да", context: .after(invisible)), "Да")
        }
    }

    func testTextStartingWithPunctuationAttaches() {
        XCTAssertEqual(InsertionSpacing.prefixed(", и ещё", context: .after("т")), ", и ещё")
        XCTAssertEqual(InsertionSpacing.prefixed("?", context: .after("т")), "?")
        XCTAssertEqual(InsertionSpacing.prefixed(" уже с пробелом", context: .after("т")), " уже с пробелом")
        XCTAssertEqual(InsertionSpacing.prefixed("", context: .after("т")), "")
    }

    /// AX отдаёт позицию курсора в UTF-16: эмодзи и кириллица считаются по-разному.
    func testContextReadsCharacterBeforeUTF16Caret() {
        XCTAssertEqual(InsertionSpacing.context(in: "", utf16Location: 0), .atStart)
        XCTAssertEqual(InsertionSpacing.context(in: "Привет.", utf16Location: 7), .after("."))
        XCTAssertEqual(InsertionSpacing.context(in: "Привет. Ещё", utf16Location: 8), .after(" "))
        XCTAssertEqual(InsertionSpacing.context(in: "ок 👍", utf16Location: 5), .after("👍"))
        XCTAssertEqual(InsertionSpacing.context(in: "ок 👍", utf16Location: 4), .unknown, "посреди суррогатной пары")
        XCTAssertEqual(InsertionSpacing.context(in: "ок", utf16Location: 9), .unknown, "курсор за концом текста")
    }

    /// Пробел — только в поле: в историю уходит текст без него.
    @MainActor
    func testLogNameDoesNotLeakText() {
        XCTAssertEqual(CaretContext.after("ж").logName, "после текста")
        XCTAssertEqual(CaretContext.after(" ").logName, "после пробела")
        XCTAssertEqual(CaretContext.atStart.logName, "начало поля")
    }
}

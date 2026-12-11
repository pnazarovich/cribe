import XCTest
@testable import CribeCore

/// Строка «стоп → вставка» в журнале: стадии по порядку, итог и — главное — ни слова
/// из самой диктовки.
final class DictationTimingsTests: XCTestCase {

    func testStagesAreMeasuredBetweenLaps() {
        let start = ContinuousClock.now
        var timings = DictationTimings(start: start)
        timings.lap("очередь", now: start.advanced(by: .milliseconds(12)))
        timings.lap("распознавание", now: start.advanced(by: .milliseconds(312)))
        timings.lap("вставка", now: start.advanced(by: .milliseconds(340)))

        XCTAssertEqual(timings.stages.map(\.name), ["очередь", "распознавание", "вставка"])
        XCTAssertEqual(timings.stages.map(\.milliseconds), [12, 300, 28])

        let line = timings.summary(audioSeconds: 3, speechSeconds: 2.54, outcome: "вставлено")
        XCTAssertEqual(
            line,
            "Тайминг диктовки: очередь 12 мс · распознавание 300 мс · вставка 28 мс; всего 340 мс; "
                + "запись 3.0 c, речь 2.5 c; итог: вставлено"
        )
    }

    /// Сбой до обрезки: стадий может не быть вовсе, а речи — не найтись. Строка всё равно есть.
    func testFailureBeforeAnyStageStillLogs() {
        let timings = DictationTimings()
        let line = timings.summary(audioSeconds: 1, speechSeconds: nil, outcome: "ошибка")
        XCTAssertTrue(line.contains("речь —"), line)
        XCTAssertTrue(line.hasSuffix("итог: ошибка"), line)
    }
}

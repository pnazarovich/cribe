import XCTest
@testable import CribeCore

/// Какой кусок записи уходит распознаванию. Сам Silero здесь не участвует (CoreML-модель
/// на чистой машине тянулась бы из сети) — проверяется решение по его сегментам.
final class VadSpanTests: XCTestCase {
    private let rate = 16_000
    private var minimum: Int { rate / 2 }
    private var padding: Int { rate * 3 / 10 }

    private func samples(_ seconds: Double) -> Int { Int(seconds * Double(rate)) }

    private func span(count: Int, _ segments: [Range<Int>]) -> Range<Int>? {
        VadGate.speechRange(count: count, segments: segments, minimum: minimum, padding: padding)
    }

    /// Настоящая тишина по-прежнему отвергается: ни одного сегмента — речи нет.
    func testSilenceIsRejected() {
        XCTAssertNil(span(count: samples(3), []))
    }

    /// Обычная речь обрезается ровно по сегментам, как и раньше.
    func testLongSpeechIsTrimmedToSegments() {
        let speech = samples(1)..<samples(2.5)
        XCTAssertEqual(span(count: samples(4), [speech]), speech)
    }

    /// «Да» в один кадр Silero: 0,256 с + 2×0,1 с запаса = 0,456 с — меньше полусекунды.
    /// Раньше это кончалось «речь не обнаружена»; теперь слово идёт с запасом по краям.
    func testOneWordGetsPaddedInsteadOfRejected() throws {
        let word = samples(1.0)..<samples(1.456)
        let result = try XCTUnwrap(span(count: samples(3), [word]))
        XCTAssertEqual(result, (word.lowerBound - padding)..<(word.upperBound + padding))
        XCTAssertGreaterThanOrEqual(result.count, minimum)
    }

    /// Слово у самого начала записи: запас упирается в край и за него не выходит.
    func testPaddingStopsAtTheEdge() {
        XCTAssertEqual(span(count: samples(3), [0..<samples(0.2)]), 0..<samples(0.5))
    }

    /// Запись так коротка, что и с запасом отрезка мало, — идёт вся: терять сказанное нельзя.
    func testTooShortEvenWithPaddingUsesTheWholeBuffer() {
        let count = samples(0.4)
        XCTAssertEqual(span(count: count, [samples(0.1)..<samples(0.2)]), 0..<count)
    }
}

import Foundation

/// Сколько заняла каждая стадия одной диктовки — от стопа до вставки.
///
/// Раньше время мерилось только у попыток GPT, и «медленная диктовка» не раскладывалась
/// ни на что: ожидание в очереди, обрезка VAD, распознавание (вместе с ожиданием за
/// проходом бегущей строки), опрос фокуса и сама вставка оставались одной суммой.
/// Строка журнала одна на диктовку, уровня `.notice` (ложится на диск), и в ней только
/// числа и названия стадий — ни слова из самой диктовки.
struct DictationTimings {
    private(set) var stages: [(name: String, milliseconds: Int64)] = []
    private var mark: ContinuousClock.Instant
    private let start: ContinuousClock.Instant

    init(start: ContinuousClock.Instant = .now) {
        self.start = start
        self.mark = start
    }

    /// Закрыть стадию: всё время с прошлой отметки уходит ей.
    mutating func lap(_ name: String, now: ContinuousClock.Instant = .now) {
        stages.append((name, Self.milliseconds(mark.duration(to: now))))
        mark = now
    }

    /// Строка для журнала. Всего — от стопа до последней отметки.
    func summary(audioSeconds: Double, speechSeconds: Double?, outcome: String) -> String {
        let parts = stages.map { "\($0.name) \($0.milliseconds) мс" }.joined(separator: " · ")
        let total = Self.milliseconds(start.duration(to: mark))
        let speech = speechSeconds.map { String(format: "%.1f c", $0) } ?? "—"
        return """
            Тайминг диктовки: \(parts.isEmpty ? "—" : parts); всего \(total) мс; \
            запись \(String(format: "%.1f c", audioSeconds)), речь \(speech); итог: \(outcome)
            """
    }

    private static func milliseconds(_ duration: Duration) -> Int64 {
        let parts = duration.components
        return parts.seconds * 1_000 + parts.attoseconds / 1_000_000_000_000_000
    }
}

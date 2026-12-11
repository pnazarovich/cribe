import Combine
import XCTest
@testable import CribeCore

// Конвейер целиком, но без сети, без связки ключей, без чужих окон и без живого микрофона:
// слой 3, доставка, VAD, захват и история — двойники.

/// Движок, отдающий тексты по очереди; кончились — повторяет последний.
private final class ListEngine: TranscriptionEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var texts: [String]

    init(_ texts: [String]) { self.texts = texts }

    func prepare(language: Language, onState: @escaping @Sendable (ASRModelState) -> Void) async throws {
        onState(.ready)
    }

    func transcribe(_ samples: [Float], language: Language, prompt: String) async throws -> String {
        lock.withLock { texts.count > 1 ? texts.removeFirst() : texts[0] }
    }
}

/// Движок, чья загрузка висит, пока тест её не отпустит, — как компиляция под ANE.
private final class SlowLoadingEngine: TranscriptionEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var released = false
    private var transcribed = 0

    var transcriptions: Int { lock.withLock { transcribed } }
    func release() { lock.withLock { released = true } }

    func prepare(language: Language, onState: @escaping @Sendable (ASRModelState) -> Void) async throws {
        onState(.loading)
        while !lock.withLock({ released }) {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        onState(.ready)
    }

    func transcribe(_ samples: [Float], language: Language, prompt: String) async throws -> String {
        lock.withLock { transcribed += 1 }
        return "текст"
    }
}

private final class PassVad: SpeechGating, @unchecked Sendable {
    func trimmed(_ samples: [Float]) async throws -> [Float]? { samples.isEmpty ? nil : samples }
    func resetStream() async {}
    func feedStream(_ chunk: [Float]) async throws -> Bool { false }
}

/// VAD, чей сброс стрима висит, пока тест его не отпустит: окно между подъёмом VAD и
/// стартом записи, в которое человек может нажать Esc.
private final class HangingResetVad: SpeechGating, @unchecked Sendable {
    private let lock = NSLock()
    private var released = false
    private var entered = false

    var resetEntered: Bool { lock.withLock { entered } }
    func release() { lock.withLock { released = true } }

    func trimmed(_ samples: [Float]) async throws -> [Float]? { samples.isEmpty ? nil : samples }
    func resetStream() async {
        lock.withLock { entered = true }
        while !lock.withLock({ released }) {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }
    func feedStream(_ chunk: [Float]) async throws -> Bool { false }
}

/// Слой 3: чистка помечает текст, перевод — тоже; может «упасть сетью».
private final class StubGPT: @unchecked Sendable {
    private let lock = NSLock()
    private var failing = false
    private var count = 0

    var calls: Int { lock.withLock { count } }
    func setFailing(_ value: Bool) { lock.withLock { failing = value } }

    var layer: GPTLayer {
        GPTLayer(
            cleanup: { text, _, _, _, translateTo, _ in
                try self.answer(text, translating: translateTo != nil)
            },
            // Прогрев соединения не должен ходить никуда — и не ходит.
            prewarm: { _ in }
        )
    }

    private func answer(_ text: String, translating: Bool) throws -> String {
        try lock.withLock {
            count += 1
            if failing { throw URLError(.notConnectedToInternet) }
            return translating ? "EN: \(text)" : "Чисто: \(text)"
        }
    }
}

/// Доставка: вставки, копирования и замены — в списки; «поле» задаёт тест.
private final class Delivery: @unchecked Sendable {
    private let lock = NSLock()
    private var insertedTexts: [String] = []
    private var copiedTexts: [String] = []
    private var replacedTexts: [String] = []
    private var field: String?
    private var caret: CaretContext = .unknown
    private var outcome: InsertOutcome = .pasted

    var inserted: [String] { lock.withLock { insertedTexts } }
    var copied: [String] { lock.withLock { copiedTexts } }
    var replaced: [String] { lock.withLock { replacedTexts } }
    func setField(_ text: String?) { lock.withLock { field = text } }
    func setCaret(_ context: CaretContext) { lock.withLock { caret = context } }
    func setOutcome(_ value: InsertOutcome) { lock.withLock { outcome = value } }

    var delivery: TextDelivery {
        TextDelivery(
            focus: { FocusVerdict(state: .unknown, role: nil) },
            insert: { text in
                self.lock.withLock {
                    self.insertedTexts.append(text)
                    return self.outcome
                }
            },
            copy: { text in self.lock.withLock { self.copiedTexts.append(text) } },
            replace: { text in
                self.lock.withLock { self.replacedTexts.append(text) }
                return .pasted
            },
            fieldText: { self.lock.withLock { self.field } },
            caretContext: { self.lock.withLock { self.caret } }
        )
    }
}

private final class Recorder: AudioCapturing, @unchecked Sendable {
    var onLevel: (@Sendable (Float) -> Void)?
    var onFailure: (@Sendable (String) -> Void)?
    var capturedSamples: [Float] = [Float](repeating: 0.1, count: AudioCaptureFormat.samples(seconds: 3))
    var capturedSilence = false
    var capturedSampleCount: Int { capturedSamples.count }

    func setInputDevice(uid: String?) {}
    func prepare() {}
    func start(onChunk: @escaping @Sendable ([Float]) -> Void) throws {}
    func stop() -> [Float] { capturedSamples }
    func teardown() {}
}

/// Сколько раз поднимали VAD.
private final class VadFactory: @unchecked Sendable {
    private let lock = NSLock()
    private var made = 0
    var count: Int { lock.withLock { made } }

    func make() async throws -> SpeechGating {
        lock.withLock { made += 1 }
        try await Task.sleep(nanoseconds: 50_000_000)
        return PassVad()
    }
}

@MainActor
final class DictationReliabilityTests: XCTestCase {
    private var dir: URL!
    private var suite: String!
    private var history: HistoryStore!
    private var recordings: RecordingStore!

    override func setUpWithError() throws {
        dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("DictationReliabilityTests-\(UUID().uuidString)")
        suite = "DictationReliabilityTests-\(UUID().uuidString)"
        history = HistoryStore(defaults: UserDefaults(suiteName: suite + "-history")!)
        recordings = RecordingStore(folder: dir.appendingPathComponent("recordings"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
        UserDefaults.standard.removePersistentDomain(forName: suite)
        UserDefaults.standard.removePersistentDomain(forName: suite + "-history")
    }

    // MARK: - Повтор чистки

    /// Две неудачные чистки подряд. Раньше id строки истории был один на контроллер, и
    /// повтор ПЕРВОЙ диктовки переписывал строку ВТОРОЙ. Теперь id едет с повтором.
    func testRetryRewritesItsOwnHistoryRowOnly() async throws {
        let gpt = StubGPT()
        gpt.setFailing(true)
        let delivery = Delivery()
        let controller = makeController(engine: ListEngine(["первая", "вторая"]), gpt: gpt, delivery: delivery)
        var retries: [CleanupRetry] = []
        controller.onCleanupFailed = { retries.append($0) }

        try await dictate(controller)
        try await wait(for: "первую строку") { self.history.items.count == 1 }
        try await dictate(controller)
        try await wait(for: "вторую строку") { self.history.items.count == 2 && retries.count == 2 }

        let second = try XCTUnwrap(history.items.first)
        let first = try XCTUnwrap(history.items.last)
        XCTAssertEqual(retries.map(\.historyID), [first.id, second.id], "у каждой неудачи своя строка")

        gpt.setFailing(false)
        let outcome = await controller.retryCleanup(retries[0])

        XCTAssertEqual(history.items.last?.text, "Чисто: первая", "своя строка переписана")
        XCTAssertEqual(history.items.first?.text, "вторая", "чужая строка не тронута")
        XCTAssertEqual(controller.lastOriginal, "вторая", "последняя диктовка — по-прежнему вторая")
        // После первой в поле уехала вторая: Cmd-A стёр бы её — только буфер обмена.
        XCTAssertEqual(outcome, .copied)
        XCTAssertTrue(delivery.replaced.isEmpty)
    }

    /// Повтор последней диктовки, поле нетронуто — замена на месте, как и было задумано.
    func testRetryOfLatestDictationReplacesTheField() async throws {
        let gpt = StubGPT()
        gpt.setFailing(true)
        let delivery = Delivery()
        let controller = makeController(engine: ListEngine(["текст"]), gpt: gpt, delivery: delivery)
        var retries: [CleanupRetry] = []
        controller.onCleanupFailed = { retries.append($0) }

        try await dictate(controller)
        try await wait(for: "предложение повтора") { retries.count == 1 }
        try await wait(for: "конец обработки") { controller.pendingCount == 0 }
        delivery.setField("текст")
        gpt.setFailing(false)

        let outcome = await controller.retryCleanup(retries[0])

        XCTAssertEqual(outcome, .replaced)
        XCTAssertEqual(delivery.replaced, ["Чисто: текст"])
        XCTAssertEqual(controller.lastOriginal, "Чисто: текст")
        XCTAssertEqual(history.items.first?.text, "Чисто: текст")
    }

    // MARK: - Оригинал переводной диктовки

    /// Правый ⌥: в строку истории — перевод, а сказанное — рядом, оригиналом.
    func testTranslatedDictationKeepsItsOriginalInHistory() async throws {
        let controller = makeController(engine: ListEngine(["привет мир"]), gpt: StubGPT())

        try await dictate(controller, translating: true)
        try await wait(for: "строку истории") { self.history.items.count == 1 }

        XCTAssertEqual(history.items.first?.text, "EN: привет мир")
        XCTAssertEqual(history.items.first?.original, "привет мир")
    }

    /// Перевод не удался — в строку легло сказанное, оригинала нет. Удачный повтор обязан
    /// положить перевод И оригинал: иначе строка английская без исходника, и «Распознать
    /// заново» сочла бы её обычной и переписала бы по-русски.
    func testTranslationRetryRestoresOriginalInHistory() async throws {
        let gpt = StubGPT()
        gpt.setFailing(true)
        let controller = makeController(engine: ListEngine(["привет мир"]), gpt: gpt)
        var retries: [CleanupRetry] = []
        controller.onCleanupFailed = { retries.append($0) }

        try await dictate(controller, translating: true)
        try await wait(for: "предложение повтора") { retries.count == 1 && self.history.items.count == 1 }
        XCTAssertEqual(history.items.first?.text, "привет мир")
        XCTAssertNil(history.items.first?.original)
        XCTAssertTrue(retries[0].translating)

        gpt.setFailing(false)
        _ = await controller.retryCleanup(retries[0])

        XCTAssertEqual(history.items.first?.text, "EN: привет мир")
        XCTAssertEqual(history.items.first?.original, "привет мир")
    }

    /// Обычная диктовка оригинала не заводит: текст в строке и есть сказанное.
    /// В поле уже есть текст — вставка получает пробел впереди, а история и «последнее»
    /// хранят текст без него.
    func testSpaceIsAddedOnlyInTheFieldAfterExistingText() async throws {
        let delivery = Delivery()
        delivery.setCaret(.after("."))
        let controller = makeController(engine: ListEngine(["привет мир"]), gpt: StubGPT(), delivery: delivery)

        try await dictate(controller)
        try await wait(for: "вставку") { delivery.inserted.count == 1 }

        XCTAssertEqual(delivery.inserted, [" Чисто: привет мир"])
        try await wait(for: "строку истории") { self.history.items.count == 1 }
        XCTAssertEqual(history.items.first?.text, "Чисто: привет мир")
    }

    /// Вставки не случилось (защищённый ввод) — в буфере обязан лежать текст без пробела.
    func testClipboardHoldsTextWithoutSpaceWhenPasteFails() async throws {
        let delivery = Delivery()
        delivery.setCaret(.after("."))
        delivery.setOutcome(.clipboardOnly(reason: "secure input"))
        let controller = makeController(engine: ListEngine(["привет мир"]), gpt: StubGPT(), delivery: delivery)

        try await dictate(controller)
        try await wait(for: "копию в буфер") { delivery.copied.contains("Чисто: привет мир") }

        XCTAssertEqual(delivery.inserted, [" Чисто: привет мир"])
        XCTAssertEqual(delivery.copied.last, "Чисто: привет мир")
    }

    /// Пустое поле — как раньше, без пробела.
    func testNoSpaceAtStartOfEmptyField() async throws {
        let delivery = Delivery()
        delivery.setCaret(.atStart)
        let controller = makeController(engine: ListEngine(["привет мир"]), gpt: StubGPT(), delivery: delivery)

        try await dictate(controller)
        try await wait(for: "вставку") { delivery.inserted.count == 1 }

        XCTAssertEqual(delivery.inserted, ["Чисто: привет мир"])
    }

    func testPlainDictationHasNoOriginal() async throws {
        let controller = makeController(engine: ListEngine(["привет мир"]), gpt: StubGPT())

        try await dictate(controller)
        try await wait(for: "строку истории") { self.history.items.count == 1 }

        XCTAssertEqual(history.items.first?.text, "Чисто: привет мир")
        XCTAssertNil(history.items.first?.original)
    }

    // MARK: - Повторное распознавание и чистка

    /// «Распознать заново» чистит так же, как обычная диктовка.
    func testRetranscribeRunsCleanup() async throws {
        let controller = makeController(engine: ListEngine(["дэплой готов"]), gpt: StubGPT())
        let item = try storedItem()

        let result = try await controller.retranscribe(item: item)

        XCTAssertEqual(result.text, "Чисто: дэплой готов")
        XCTAssertNil(result.note)
        XCTAssertEqual(history.items.first?.text, "Чисто: дэплой готов")
    }

    /// Чистка не прошла — остаётся текст слоя 2 и честная оговорка, как в диктовке.
    func testRetranscribeFallsBackToDictionaryTextWhenCleanupFails() async throws {
        let gpt = StubGPT()
        gpt.setFailing(true)
        let controller = makeController(engine: ListEngine(["дэплой готов"]), gpt: gpt)
        let item = try storedItem()

        let result = try await controller.retranscribe(item: item)

        XCTAssertEqual(result.text, "дэплой готов")
        XCTAssertTrue(result.note?.hasPrefix("без AI-чистки") == true, result.note ?? "nil")
        XCTAssertEqual(history.items.first?.text, "дэплой готов")
    }

    /// Переводная строка: переводим снова, а свежее распознавание ложится оригиналом —
    /// английская строка не превращается молча в русскую.
    func testRetranscribeOfTranslatedRowUpdatesBoth() async throws {
        let controller = makeController(engine: ListEngine(["привет мир"]), gpt: StubGPT())
        let item = try storedItem(text: "old translation", original: "старый оригинал")

        let result = try await controller.retranscribe(item: item)

        XCTAssertEqual(result.text, "EN: привет мир")
        XCTAssertEqual(result.original, "привет мир")
        XCTAssertEqual(history.items.first?.text, "EN: привет мир")
        XCTAssertEqual(history.items.first?.original, "привет мир")
    }

    // MARK: - Отмена на загрузке модели

    /// Esc на загрузке модели действует сразу: «Отменено» на экране, сессии нет — не через
    /// минуты, когда загрузка кончится. Загрузка при этом доживает в фоне.
    func testEscapeDuringModelLoadCancelsAtOnce() async throws {
        let engine = SlowLoadingEngine()
        let controller = makeController(engine: engine, gpt: StubGPT())

        controller.toggle()
        try await wait(for: "загрузку модели") {
            if case .preparingModel = controller.state { return true }
            return false
        }

        controller.cancelDictation()
        XCTAssertEqual(controller.state, .cancelled, "отмена видна сразу, загрузка ещё идёт")
        XCTAssertNil(controller.activeSessionLanguages)

        engine.release()
        try await wait(for: "возврат в простой") { controller.state == .idle }
        XCTAssertEqual(engine.transcriptions, 0, "отменённая сессия не пишет и не распознаёт")
    }

    /// Хоткей на загрузке гасит сессию молча и сразу; следующий хоткей начинает новую,
    /// не дожидаясь старой загрузки, — и она пишется, когда модель готова.
    func testHotkeyCancelsAtOnceAndNextSessionStartsAfterLoad() async throws {
        let engine = SlowLoadingEngine()
        let controller = makeController(engine: engine, gpt: StubGPT())

        controller.toggle()
        try await wait(for: "загрузку модели") {
            if case .preparingModel = controller.state { return true }
            return false
        }
        controller.toggle()
        XCTAssertEqual(controller.state, .idle, "отмена хоткеем — сразу и без вспышки")

        controller.toggle()
        try await wait(for: "загрузку для новой сессии") {
            if case .preparingModel = controller.state { return true }
            return false
        }
        engine.release()
        try await wait(for: "запись новой сессии") {
            if case .recording = controller.state { return true }
            return false
        }
        controller.cancelDictation()
    }

    /// Esc ровно на сбросе VAD — последнем await перед записью. Раньше старт после него
    /// продолжался для уже отменённой сессии: пилюля «пишет», Esc глотается, а стоп и
    /// отмена молча выходят — состояние залипало до перезапуска.
    func testEscapeDuringVadResetDoesNotStartRecording() async throws {
        let vad = HangingResetVad()
        let controller = makeController(engine: ListEngine(["текст"]), gpt: StubGPT(), makeVad: { vad })
        var states: [DictationState] = []
        let subscription = controller.$state.sink { states.append($0) }
        defer { subscription.cancel() }

        controller.toggle()
        try await wait(for: "сброс VAD") { vad.resetEntered }
        guard case .preparingModel = controller.state else {
            return XCTFail("на сбросе VAD пилюля ещё готовит модель, а не \(controller.state)")
        }

        controller.cancelDictation()
        XCTAssertEqual(controller.state, .cancelled)
        vad.release()

        try await wait(for: "возврат в простой") { controller.state == .idle }
        XCTAssertFalse(
            states.contains { if case .recording = $0 { return true } else { return false } },
            "отменённая сессия не должна доходить до записи: \(states)"
        )
        XCTAssertNil(controller.activeSessionLanguages)
    }

    // MARK: - Прогрев VAD

    /// VAD поднимается заранее и молча, ровно один раз — даже если прогрев и первая
    /// диктовка спросили его одновременно.
    func testVadPrewarmIsSilentAndSingle() async throws {
        let factory = VadFactory()
        let controller = makeController(engine: ListEngine(["текст"]), gpt: StubGPT(), makeVad: { try await factory.make() })
        var states: [DictationState] = []
        let subscription = controller.$state.sink { states.append($0) }
        defer { subscription.cancel() }

        async let first: Void = controller.prewarmVad()
        async let second: Void = controller.prewarmVad()
        _ = await (first, second)

        XCTAssertEqual(factory.count, 1, "один гейт на всех")
        XCTAssertTrue(states.allSatisfy { $0 == .idle }, "прогрев при запуске пилюлю не показывает: \(states)")

        try await dictate(controller)
        try await wait(for: "строку истории") { self.history.items.count == 1 }
        XCTAssertEqual(factory.count, 1, "диктовка взяла прогретый гейт")
    }

    // MARK: - Обвязка

    private func makeController(
        engine: TranscriptionEngine,
        gpt: StubGPT,
        delivery: Delivery = Delivery(),
        makeVad: @escaping @Sendable () async throws -> SpeechGating = { PassVad() }
    ) -> DictationController {
        let settings = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        settings.soundsEnabled = false
        settings.gptEnabled = true
        // Наблюдение за правками ходит в живой Accessibility — прогону туда нельзя.
        settings.learnsFromEdits = false
        return DictationController(
            engine: engine,
            dictionary: UserDictionary(url: dir.appendingPathComponent("dictionary.json")),
            settings: settings,
            recorder: Recorder(),
            delivery: delivery.delivery,
            makeVad: makeVad,
            recordings: recordings,
            gpt: gpt.layer,
            history: history
        )
    }

    private func dictate(_ controller: DictationController, translating: Bool? = nil) async throws {
        controller.toggle(translating: translating)
        try await wait(for: "старт записи") {
            if case .recording = controller.state { return true }
            return false
        }
        controller.toggle()
    }

    /// Строка истории с сохранённой записью — для повторного распознавания.
    private func storedItem(text: String = "", original: String? = nil) throws -> HistoryItem {
        let count = AudioCaptureFormat.samples(seconds: 2)
        let samples = (0..<count).map { 0.5 * sin(Float($0) * 0.05) }
        let saved = try XCTUnwrap(recordings.save(samples, keeping: 3))
        _ = history.add(text.isEmpty ? "x" : text, language: .ru, audio: saved.name, seconds: saved.seconds, original: original)
        let item = try XCTUnwrap(history.items.first)
        if text.isEmpty { history.replace(id: item.id, text: "") }
        return try XCTUnwrap(history.items.first)
    }

    private func wait(for description: String, timeout: TimeInterval = 5, until: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if until() { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("не дождались: \(description)")
    }
}

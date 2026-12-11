import XCTest
@testable import CribeCore

/// Наблюдение за полем. Живой Accessibility здесь не участвует — подставлен двойник:
/// прогон не имеет права читать чужие окна. Проверяется то, из-за чего приём мог бы
/// приписать нам чужие правки.
final class EditWatcherTests: XCTestCase {
    /// Обычный случай: текст вставился и виден в поле — есть от чего отсчитывать.
    func testBaselineIsTakenWhenOurTextIsVisible() {
        XCTAssertEqual(
            EditWatcher.baseline(value: "старое и новый текст", inserted: "новый текст"),
            "старое и новый текст"
        )
    }

    /// Поле не отдало содержимое или вставка уехала не туда: вставленного текста не видно.
    /// Наблюдать нельзя — иначе любая чужая правка была бы записана на наш счёт.
    func testBaselineIsRefusedWhenOurTextIsMissing() {
        XCTAssertNil(EditWatcher.baseline(value: "совсем другое", inserted: "новый текст"))
    }

    /// Пустая вставка «содержится» в любой строке — на этом можно было бы построить
    /// наблюдение за чем угодно. Отказываем явно.
    func testEmptyInsertIsRefused() {
        XCTAssertNil(EditWatcher.baseline(value: "какой-то текст", inserted: "   "))
    }

    /// Полный ход: вставили, человек поправил слово, правка доехала до обработчика.
    func testEditIsNoticedEndToEnd() {
        let field = NSObject()
        let text = LockedText(value: "поправим хероблок сегодня")
        // Такт и окно берём крошечные: проверяется сам цикл наблюдения, а не терпение.
        let watcher = EditWatcher(
            access: FieldAccess(focused: { field }, text: { _ in text.value }),
            pollInterval: 0.05,
            pollWindow: 0.4
        )

        let noticed = expectation(description: "правка замечена")
        var got: FieldObservation?
        // Услышанное намеренно другое: причёсывание меняет слова, а словарю нужны именно
        // те, что выдало распознавание, — они обязаны доехать до судьи как есть.
        watcher.watch(inserted: "поправим хероблок сегодня", recognized: "поправим херо блок сегодня") { observation in
            got = observation
            noticed.fulfill()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + EditWatcher.settleDelay + 0.1) {
            text.value = "поправим heroblock сегодня"
        }

        wait(for: [noticed], timeout: 3)
        XCTAssertEqual(
            got?.corrections.map(\.correction),
            [Correction(heard: "хероблок", meant: "heroblock")]
        )
        XCTAssertEqual(got?.baseline, "поправим хероблок сегодня", "точка отсчёта — поле после вставки")
        XCTAssertEqual(got?.final, "поправим heroblock сегодня", "и поле в конце наблюдения")
        XCTAssertEqual(got?.recognized, "поправим херо блок сегодня", "услышанное доезжает нетронутым")
    }

    /// Судье нужен не только вывод разбора, но и сам ход событий: что менялось и когда.
    /// Здесь человек сперва поправил слово, а потом дописал фразу — оба такта обязаны
    /// доехать, и порознь.
    func testEveryTickIsRecordedWithItsMoment() {
        let field = NSObject()
        let text = LockedText(value: "поправим хероблок сегодня")
        let watcher = EditWatcher(
            access: FieldAccess(focused: { field }, text: { _ in text.value }),
            pollInterval: 0.05,
            pollWindow: 0.6
        )

        let noticed = expectation(description: "изменения замечены")
        var got: FieldObservation?
        watcher.watch(inserted: "поправим хероблок сегодня", recognized: "поправим хероблок сегодня") { observation in
            got = observation
            noticed.fulfill()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + EditWatcher.settleDelay + 0.1) {
            text.value = "поправим heroblock сегодня"
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + EditWatcher.settleDelay + 0.35) {
            text.value = "поправим heroblock сегодня и завтра"
        }

        wait(for: [noticed], timeout: 3)
        XCTAssertEqual(got?.changes.count, 2, "два такта — два изменения")
        XCTAssertEqual(
            got?.changes.first?.blocks,
            [EditBlock(removed: ["хероблок"], added: ["heroblock"])]
        )
        XCTAssertEqual(
            got?.changes.last?.blocks,
            [EditBlock(removed: [], added: ["и", "завтра"])],
            "дописанное считается от прошлого такта, а не от точки отсчёта"
        )
        XCTAssertLessThan(
            got?.changes.first?.after ?? .infinity,
            got?.changes.last?.after ?? 0,
            "секунды идут по возрастанию"
        )
    }

    /// Главная поломка приёма — и то, ради чего наблюдение стало накопительным.
    ///
    /// Человек поправил слово, а потом принялся печатать поверх соседнего. К концу окна
    /// разница «до/после» вырождается: два соседних изменения сливаются в один блок из
    /// двух слов, а разбор считает только замены «слово на слово» — и не даёт НИЧЕГО.
    /// Единственный поздний снимок ровно так и терял настоящую правку. Накопление по
    /// тактам её сохраняет: на раннем такте изменено было одно слово, и пара нашлась.
    func testEarlyEditSurvivesLaterTypingThatDestroysTheDiff() {
        let field = NSObject()
        let text = LockedText(value: "поправим хероблок сегодня")
        let watcher = EditWatcher(
            access: FieldAccess(focused: { field }, text: { _ in text.value }),
            pollInterval: 0.05,
            pollWindow: 0.6
        )

        let noticed = expectation(description: "правка замечена")
        var got: FieldObservation?
        watcher.watch(inserted: "поправим хероблок сегодня", recognized: "поправим хероблок сегодня") { observation in
            got = observation
            noticed.fulfill()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + EditWatcher.settleDelay + 0.1) {
            text.value = "поправим heroblock сегодня"
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + EditWatcher.settleDelay + 0.35) {
            text.value = "поправим heroblock gjrть"
        }

        wait(for: [noticed], timeout: 3)
        XCTAssertEqual(
            got?.corrections.map(\.correction),
            [Correction(heard: "хероблок", meant: "heroblock")]
        )
        XCTAssertLessThan(
            got?.corrections.first?.after ?? .infinity, 0.35, "правка найдена на раннем такте"
        )
    }

    /// Сообщение отправлено — поле опустело, и ждать оставшееся окно нечего: править
    /// уже нечего, а печать следующего сообщения к нашему тексту отношения не имеет.
    ///
    /// Итогом при этом идёт последнее НЕПУСТОЕ состояние. Возьми мы пустое поле — слово,
    /// которое человек вписал, в нём не нашлось бы, и его же правку отбросили бы как
    /// выдуманную (см. `DictionaryJudge.confirmed`).
    func testEmptiedFieldClosesTheWindowAtOnce() {
        let field = NSObject()
        let text = LockedText(value: "поправим хероблок сегодня")
        // Окно намеренно длинное: если ранний выход не сработает, тест не дождётся.
        let watcher = EditWatcher(
            access: FieldAccess(focused: { field }, text: { _ in text.value }),
            pollInterval: 0.05,
            pollWindow: 5
        )

        let noticed = expectation(description: "правка доехала досрочно")
        var got: FieldObservation?
        watcher.watch(inserted: "поправим хероблок сегодня", recognized: "поправим хероблок сегодня") { observation in
            got = observation
            noticed.fulfill()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + EditWatcher.settleDelay + 0.1) {
            text.value = "поправим heroblock сегодня"
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + EditWatcher.settleDelay + 0.25) {
            text.value = ""
        }

        wait(for: [noticed], timeout: 2)
        XCTAssertEqual(
            got?.corrections.map(\.correction),
            [Correction(heard: "хероблок", meant: "heroblock")]
        )
        XCTAssertEqual(got?.final, "поправим heroblock сегодня", "итог — последнее непустое поле")
    }

    /// Две диктовки подряд. Такт прошлого наблюдения уже стоит в очереди и просыпается
    /// поверх нового: раньше он вёл новое поле своими часами и закрывал его по своему окну,
    /// так что правка второго текста терялась. Теперь прошлый такт молча уходит.
    ///
    /// Тайминги (такт 1 с, окно 2,5 с): первое наблюдение встаёт на 0,5 с, его такты — на
    /// 1,5 и 2,5 с. Второе начинается на 1,7 с и встаёт на 2,2 с; такт первого на 2,5 с
    /// без проверки поколения закрыл бы его (1+1 > 2,5 по чужим часам). Правка — на 2,8 с.
    func testOlderWatchDoesNotCutTheNewOneShort() {
        let field = NSObject()
        let text = LockedText(value: "первый текст")
        let watcher = EditWatcher(
            access: FieldAccess(focused: { field }, text: { _ in text.value }),
            pollInterval: 1.0,
            pollWindow: 2.5
        )

        let noticed = expectation(description: "правка второго текста замечена")
        let got = LockedObservations()
        watcher.watch(inserted: "первый текст", recognized: "первый текст") { got.append($0) }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) {
            text.value = "поправим хероблок сегодня"
            watcher.watch(inserted: "поправим хероблок сегодня", recognized: "поправим хероблок сегодня") { observation in
                got.append(observation)
                noticed.fulfill()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
            text.value = "поправим heroblock сегодня"
        }

        wait(for: [noticed], timeout: 6)
        let observations = got.values
        XCTAssertEqual(observations.count, 1, "первый текст не правили — о нём рассказывать нечего")
        XCTAssertEqual(observations.first?.baseline, "поправим хероблок сегодня")
        XCTAssertEqual(
            observations.first?.corrections.map(\.correction),
            [Correction(heard: "хероблок", meant: "heroblock")]
        )
    }

    /// Поле не тронули — обработчик не зовётся вовсе. Это самый частый исход, и он обязан
    /// быть тихим: ни правок, ни лишней работы.
    func testUntouchedFieldReportsNothing() {
        let field = NSObject()
        let watcher = EditWatcher(
            access: FieldAccess(focused: { field }, text: { _ in "поправим хероблок сегодня" }),
            pollInterval: 0.05,
            pollWindow: 0.2
        )

        let silent = expectation(description: "обработчик не позван")
        silent.isInverted = true
        watcher.watch(inserted: "поправим хероблок сегодня", recognized: "поправим хероблок сегодня") { _ in silent.fulfill() }
        wait(for: [silent], timeout: 1.5)
    }
}

/// Изменяемый текст поля, к которому обращаются с нескольких очередей.
private final class LockedText: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: String

    init(value: String) { storage = value }

    var value: String {
        get { lock.withLock { storage } }
        set { lock.withLock { storage = newValue } }
    }
}

/// Наблюдения приходят с очереди наблюдателя — копим их под замком.
private final class LockedObservations: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [FieldObservation] = []

    func append(_ observation: FieldObservation) { lock.withLock { storage.append(observation) } }
    var values: [FieldObservation] { lock.withLock { storage } }
}

import XCTest
@testable import CribeCore

/// Отказ от Fast стоит дорого: без него чистка идёт около 5 с против 1,5, а приложение
/// живёт неделями. Поэтому проверяется не «умеет ли отказаться», а «не отказывается ли
/// зря и не навсегда».
final class FastRefusalTests: XCTestCase {

    /// Часы, которые двигает тест.
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var value = Date(timeIntervalSince1970: 1_000_000)
        var now: Date { lock.withLock { value } }
        func advance(_ seconds: TimeInterval) { lock.withLock { value += seconds } }
    }

    /// Сервер-двойник: что ответить на запрос с Fast и без него. Запоминает, что просили.
    private final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private let fast: Error?
        private let plain: Error?
        private var seen: [String?] = []

        init(fast: Error?, plain: Error? = nil) {
            self.fast = fast
            self.plain = plain
        }

        var tiers: [String?] { lock.withLock { seen } }

        func send(_ config: GPTConfig) throws -> String {
            lock.withLock { seen.append(config.serviceTier) }
            if config.serviceTier != nil, let fast { throw fast }
            if config.serviceTier == nil, let plain { throw plain }
            return "ответ"
        }
    }

    private var fastConfig: GPTConfig {
        var config = GPTConfig(mode: .codex)
        config.serviceTier = "priority"
        return config
    }

    private func run(_ server: Server, refusal: FastRefusal) async throws -> String {
        try await PostProcessor.fallingBackFromFast(config: fastConfig, refusal: refusal) { config in
            try server.send(config)
        }
    }

    /// Сервер прямо говорит про уровень обслуживания, и без Fast запрос прошёл — это и есть
    /// отказ в Fast: запоминаем.
    func testTierRefusalIsLatchedAfterPlainSuccess() async throws {
        let refusal = FastRefusal()
        let server = Server(fast: GPTClientError.http(400, "Unsupported service_tier: priority"))

        let answer = try await run(server, refusal: refusal)

        XCTAssertEqual(answer, "ответ")
        XCTAssertEqual(server.tiers, ["priority", nil])
        XCTAssertTrue(refusal.isRefused)
    }

    /// Без Fast упало так же — значит, дело было не в Fast. Запоминать нечего.
    func testNoLatchWhenPlainRetryFailsToo() async throws {
        let refusal = FastRefusal()
        let error = GPTClientError.http(400, "Unsupported service_tier: priority")
        let server = Server(fast: error, plain: error)

        do {
            _ = try await run(server, refusal: refusal)
            XCTFail("ошибка обязана дойти до вызывающего")
        } catch {}
        XCTAssertFalse(refusal.isRefused)
    }

    /// Ошибка не про уровень (404, случайный 400) — повтор без Fast позволен, а запоминать
    /// его нельзя: следующая диктовка снова пойдёт быстро.
    func testUnrelatedErrorIsRetriedButNotLatched() async throws {
        let refusal = FastRefusal()
        let server = Server(fast: GPTClientError.http(404, "Not Found"))

        _ = try await run(server, refusal: refusal)

        XCTAssertEqual(server.tiers, ["priority", nil])
        XCTAssertFalse(refusal.isRefused)
    }

    /// 403 от защиты chatgpt.com, фильтр содержимого, авторизация и лимит — ни повтора
    /// без Fast, ни тем более отказа от него.
    func testForbiddenContentAuthAndLimitsNeverLatch() async throws {
        let errors: [Error] = [
            GPTClientError.http(403, "<html>Just a moment...</html>"),
            GPTClientError.stream("Invalid prompt: flagged", code: "invalid_prompt"),
            GPTClientError.http(400, "content_filter triggered"),
            GPTClientError.http(401, "Unauthorized"),
            GPTClientError.http(429, "usage_limit_reached"),
        ]
        for error in errors {
            let refusal = FastRefusal()
            let server = Server(fast: error)
            do {
                _ = try await run(server, refusal: refusal)
                XCTFail("ошибка обязана дойти до вызывающего: \(error)")
            } catch {}
            XCTAssertEqual(server.tiers, ["priority"], "без Fast не повторяем: \(error)")
            XCTAssertFalse(refusal.isRefused, "\(error)")
        }
    }

    /// 403, который прямо говорит про уровень, — честный отказ тарифа.
    func testForbiddenAboutTierIsLatched() async throws {
        let refusal = FastRefusal()
        let server = Server(fast: GPTClientError.http(403, "service_tier priority is not available for this account"))

        _ = try await run(server, refusal: refusal)

        XCTAssertTrue(refusal.isRefused)
    }

    /// Отказ не навсегда: через `duration` Fast пробуем снова.
    func testLatchExpires() {
        let clock = Clock()
        let refusal = FastRefusal(now: { clock.now })

        refusal.refuse()
        XCTAssertTrue(refusal.isRefused)
        clock.advance(FastRefusal.duration - 1)
        XCTAssertTrue(refusal.isRefused)
        clock.advance(2)
        XCTAssertFalse(refusal.isRefused, "через полчаса Fast снова просим")
    }

    /// Ultrafast есть не у всех моделей и тарифов: отказ в нём спускает на Fast, а не сразу
    /// на обычный уровень, и запоминается отдельно — Fast при этом остаётся.
    func testUltrafastRefusalFallsToFastAndLatchesOnlyUltrafast() async throws {
        let refusal = FastRefusal()
        let server = TierServer(refusing: ["ultrafast": GPTClientError.http(400, "Unsupported service_tier: ultrafast")])

        let answer = try await runUltrafast(server, refusal: refusal)

        XCTAssertEqual(answer, "ответ")
        XCTAssertEqual(server.tiers, ["ultrafast", "priority"])
        XCTAssertTrue(refusal.isRefused("ultrafast"))
        XCTAssertFalse(refusal.isRefused, "Fast не трогаем")

        // Следующая диктовка сразу идёт в Fast, без лишнего запроса в Ultrafast.
        _ = try await runUltrafast(server, refusal: refusal)
        XCTAssertEqual(server.tiers, ["ultrafast", "priority", "priority"])
    }

    /// Отказали и в Ultrafast, и в Fast — доходим до обычного уровня и запоминаем оба.
    func testUltrafastAndFastRefusedFallToPlain() async throws {
        let refusal = FastRefusal()
        let server = TierServer(refusing: [
            "ultrafast": GPTClientError.http(400, "Unsupported service_tier: ultrafast"),
            "priority": GPTClientError.http(400, "Unsupported service_tier: priority"),
        ])

        _ = try await runUltrafast(server, refusal: refusal)

        XCTAssertEqual(server.tiers, ["ultrafast", "priority", nil])
        XCTAssertTrue(refusal.isRefused("ultrafast"))
        XCTAssertTrue(refusal.isRefused)
    }

    /// Ошибка не про уровень у Ultrafast (лимит) — вниз не идём вовсе.
    func testUltrafastLimitIsNotRetriedLower() async throws {
        let refusal = FastRefusal()
        let server = TierServer(refusing: ["ultrafast": GPTClientError.http(429, "usage_limit_reached")])
        do {
            _ = try await runUltrafast(server, refusal: refusal)
            XCTFail("ошибка обязана дойти до вызывающего")
        } catch {}
        XCTAssertEqual(server.tiers, ["ultrafast"])
        XCTAssertFalse(refusal.isRefused("ultrafast"))
    }

    func testTierLadder() {
        XCTAssertEqual(PostProcessor.tierLadder(from: "ultrafast"), ["ultrafast", "priority", nil])
        XCTAssertEqual(PostProcessor.tierLadder(from: "priority"), ["priority", nil])
        XCTAssertEqual(PostProcessor.tierLadder(from: nil), [nil])
    }

    /// Сервер-двойник с отказом по конкретным уровням.
    private final class TierServer: @unchecked Sendable {
        private let lock = NSLock()
        private let refusing: [String: Error]
        private var seen: [String?] = []

        init(refusing: [String: Error]) { self.refusing = refusing }

        var tiers: [String?] { lock.withLock { seen } }

        func send(_ config: GPTConfig) throws -> String {
            lock.withLock { seen.append(config.serviceTier) }
            if let tier = config.serviceTier, let error = refusing[tier] { throw error }
            return "ответ"
        }
    }

    private func runUltrafast(_ server: TierServer, refusal: FastRefusal) async throws -> String {
        var config = GPTConfig(mode: .codex)
        config.serviceTier = "ultrafast"
        return try await PostProcessor.fallingBackFromFast(config: config, refusal: refusal) { config in
            try server.send(config)
        }
    }

    /// Пока отказ действует, лишнего запроса с Fast не делаем.
    func testLatchedRefusalSkipsFast() async throws {
        let refusal = FastRefusal()
        refusal.refuse()
        let server = Server(fast: GPTClientError.http(400, "service_tier"))

        _ = try await run(server, refusal: refusal)

        XCTAssertEqual(server.tiers, [nil])
    }
}

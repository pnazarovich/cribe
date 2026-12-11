import XCTest
@testable import CribeCore

/// 401 на действующий токен: сервер мог отозвать его раньше срока. Проверяется решение
/// «обновить один раз и повторить» — без сети и без связки ключей.
final class CodexReauthTests: XCTestCase {

    /// Сценарий: ответы на каждый запрос по порядку и счёт обновлений.
    private final class Script: @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [Result<String, Error>]
        private(set) var sends = 0
        private(set) var refreshes = 0
        private(set) var marks = 0
        private let refreshError: Error?

        init(_ answers: [Result<String, Error>], refreshError: Error? = nil) {
            self.answers = answers
            self.refreshError = refreshError
        }

        func send() throws -> String {
            let next = lock.withLock { () -> Result<String, Error> in
                sends += 1
                return answers.removeFirst()
            }
            return try next.get()
        }

        func refresh() throws {
            lock.withLock { refreshes += 1 }
            if let refreshError { throw refreshError }
        }

        func run(enabled: Bool = true) async throws -> String {
            try await GPTProtocol.retryingOnceAfterReauth(enabled: enabled) {
                try send()
            } reauth: {
                try refresh()
            } rejectedAfterReauth: {
                lock.withLock { marks += 1 }
            }
        }
    }

    private let unauthorized = GPTClientError.http(401, "token revoked")

    /// Отозванный токен: одно обновление, один повтор — и диктовка чистится как обычно.
    func testRefreshesOnceAndRetries() async throws {
        let script = Script([.failure(unauthorized), .success("чисто")])
        let answer = try await script.run()
        XCTAssertEqual(answer, "чисто")
        XCTAssertEqual(script.sends, 2)
        XCTAssertEqual(script.refreshes, 1)
        XCTAssertEqual(script.marks, 0, "принятый токен помечать отвергнутым нельзя")
    }

    /// Обновили, а сервер снова 401 — цикла нет, человеку говорят «переавторизуйтесь».
    func testSecondUnauthorizedAsksToSignInAgain() async throws {
        let script = Script([.failure(unauthorized), .failure(unauthorized)])
        do {
            _ = try await script.run()
            XCTFail("второй 401 обязан дойти до вызывающего")
        } catch CodexAuthError.reauthRequired {
        } catch {
            XCTFail("ждали reauthRequired, пришло \(error)")
        }
        XCTAssertEqual(script.sends, 2)
        XCTAssertEqual(script.refreshes, 1)
        // Отметка нужна, чтобы следующая диктовка не гоняла обмен токена по кругу.
        XCTAssertEqual(script.marks, 1)
    }

    /// Обновить не вышло — наружу уходит ошибка обновления, повтора нет.
    func testRefreshFailureSurfaces() async throws {
        let script = Script([.failure(unauthorized)], refreshError: CodexAuthError.reauthRequired("HTTP 401"))
        do {
            _ = try await script.run()
            XCTFail("ошибка обновления обязана дойти до вызывающего")
        } catch CodexAuthError.reauthRequired {
        } catch {
            XCTFail("ждали reauthRequired, пришло \(error)")
        }
        XCTAssertEqual(script.sends, 1)
        XCTAssertEqual(script.marks, 0)
    }

    /// Прочие ошибки и путь с API-ключом токен не трогают.
    func testOtherErrorsAndAPIKeyModeDoNotRefresh() async throws {
        let busy = Script([.failure(GPTClientError.http(503, "busy"))])
        do { _ = try await busy.run() } catch {}
        XCTAssertEqual(busy.refreshes, 0)

        let apiKey = Script([.failure(unauthorized)])
        do {
            _ = try await apiKey.run(enabled: false)
            XCTFail("401 с API-ключом обязан дойти как есть")
        } catch GPTClientError.http(401, _) {
        } catch {
            XCTFail("\(error)")
        }
        XCTAssertEqual(apiKey.refreshes, 0)
    }
}

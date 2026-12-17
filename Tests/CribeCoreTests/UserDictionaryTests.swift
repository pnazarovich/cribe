import XCTest
@testable import CribeCore

final class UserDictionaryTests: XCTestCase {
    private var dir: URL!
    private var url: URL!

    override func setUpWithError() throws {
        dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("UserDictionaryTests-\(UUID().uuidString)")
        url = dir.appendingPathComponent("dictionary.json")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testDefaultURLPointsAtApplicationSupport() {
        let path = UserDictionary.defaultURL.path
        XCTAssertTrue(path.hasSuffix("/Application Support/Cribe/dictionary.json"), path)
    }

    func testCreatesFileWithDefaultEntriesWhenMissing() throws {
        let dict = UserDictionary(url: url)
        XCTAssertEqual(dict.entries, defaultEntries)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        let onDisk = try JSONDecoder().decode([DictionaryEntry].self, from: Data(contentsOf: url))
        XCTAssertEqual(onDisk, defaultEntries)
    }

    func testLoadsExistingFile() throws {
        let stored = [DictionaryEntry(canonical: "Kubernetes", variants: ["кубернетес"])]
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(stored).write(to: url)

        XCTAssertEqual(UserDictionary(url: url).entries, stored)
    }

    func testReplacePersistsAndNotifies() throws {
        let dict = UserDictionary(url: url)
        let notified = expectation(description: "onChange")
        dict.onChange = { notified.fulfill() }

        let updated = [DictionaryEntry(canonical: "Redis", variants: ["редис"])]
        dict.replace(entries: updated)

        XCTAssertEqual(dict.entries, updated)
        wait(for: [notified], timeout: 2)
        XCTAssertNil(dict.lastSaveError)
        XCTAssertEqual(UserDictionary(url: url).entries, updated)
    }

    func testFailedSaveIsReportedInLastSaveError() {
        // /dev/null — не каталог, создать в нём файл нельзя.
        let dict = UserDictionary(url: URL(fileURLWithPath: "/dev/null/nope/dictionary.json"))
        XCTAssertNotNil(dict.lastSaveError)
        XCTAssertEqual(dict.entries, defaultEntries)
    }

    func testExternalEditTriggersOnChange() throws {
        let dict = UserDictionary(url: url)
        let notified = expectation(description: "onChange")
        dict.onChange = { notified.fulfill() }

        let external = [DictionaryEntry(canonical: "Postgres", variants: ["постгрес"])]
        try JSONEncoder().encode(external).write(to: url, options: .atomic)

        wait(for: [notified], timeout: 5)
        XCTAssertEqual(dict.entries, external)
    }

    func testInPlaceEditTriggersOnChange() throws {
        let dict = UserDictionary(url: url)
        let notified = expectation(description: "onChange")
        dict.onChange = { notified.fulfill() }

        // Без .atomic — правка «на месте», каталог при этом не меняется.
        let external = [DictionaryEntry(canonical: "Kafka", variants: ["кафка"])]
        try JSONEncoder().encode(external).write(to: url)

        wait(for: [notified], timeout: 5)
        XCTAssertEqual(dict.entries, external)
    }

    func testCorruptedFileFallsBackToDefaultsWithoutOverwriting() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: url)

        XCTAssertEqual(UserDictionary(url: url).entries, defaultEntries)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "{ not json")
    }

    // MARK: - Ручные правки без id

    /// Запись, добавленная руками без `id`, раньше роняла декодирование всего файла:
    /// в памяти оказывался стартовый словарь, а первое сохранение из приложения затирало файл.
    func testHandWrittenEntryWithoutIDIsLoaded() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let json = """
        [
          {"id": "3F2504E0-4F89-41D3-9A0C-0305E82C3301", "canonical": "GitHub", "variants": ["гитхаб"], "stem": true},
          {"canonical": "Kafka", "variants": ["кафка"], "stem": false}
        ]
        """
        try Data(json.utf8).write(to: url)

        let entries = UserDictionary(url: url).entries
        XCTAssertEqual(entries.map(\.canonical), ["GitHub", "Kafka"])
        XCTAssertEqual(entries[0].id, UUID(uuidString: "3F2504E0-4F89-41D3-9A0C-0305E82C3301"))
        XCTAssertEqual(entries[1].variants, ["кафка"])
        XCTAssertFalse(entries[1].stem)
        XCTAssertNotEqual(entries[0].id, entries[1].id)
    }

    func testMissingStemAndVariantsTakeDefaults() throws {
        let json = #"[{"canonical": "Kafka"}, {"canonical": "Redis", "variants": ["редис"]}]"#
        let entries = try JSONDecoder().decode([DictionaryEntry].self, from: Data(json.utf8))

        XCTAssertEqual(entries[0].variants, [])
        XCTAssertTrue(entries[0].stem)
        XCTAssertTrue(entries[1].stem)
        // Каждой записи без id — свой, иначе редактор спутает строки.
        XCTAssertNotEqual(entries[0].id, entries[1].id)
    }

    func testMissingCanonicalStillFails() {
        let json = #"[{"variants": ["кафка"]}]"#
        XCTAssertThrowsError(try JSONDecoder().decode([DictionaryEntry].self, from: Data(json.utf8)))
    }

    func testRoundTripKeepsAllFields() throws {
        let entry = DictionaryEntry(canonical: "API", variants: ["апи"], stem: false)
        let decoded = try JSONDecoder().decode(DictionaryEntry.self, from: JSONEncoder().encode(entry))
        XCTAssertEqual(decoded, entry)
    }

    func testExternalEditWithoutIDIsPickedUp() throws {
        let dict = UserDictionary(url: url)
        let notified = expectation(description: "onChange")
        notified.assertForOverFulfill = false
        dict.onChange = { notified.fulfill() }

        try Data(#"[{"canonical": "Kafka", "variants": ["кафка"]}]"#.utf8).write(to: url, options: .atomic)

        wait(for: [notified], timeout: 5)
        XCTAssertEqual(dict.entries.map(\.canonical), ["Kafka"])
    }

    // MARK: - Резервная копия нечитаемого файла

    func testSaveOverUnreadableFileKeepsBackup() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: url)

        let dict = UserDictionary(url: url)
        let updated = [DictionaryEntry(canonical: "Redis", variants: ["редис"])]
        dict.replace(entries: updated)

        XCTAssertNil(dict.lastSaveError)
        XCTAssertEqual(UserDictionary(url: url).entries, updated)
        let backups = try backupFiles()
        XCTAssertEqual(backups.count, 1, "\(backups)")
        let backup = try XCTUnwrap(backups.first)
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), "{ not json")
    }

    func testSaveOverReadableFileMakesNoBackup() throws {
        let dict = UserDictionary(url: url)
        dict.replace(entries: [DictionaryEntry(canonical: "Redis", variants: ["редис"])])
        dict.replace(entries: [DictionaryEntry(canonical: "Kafka", variants: ["кафка"])])

        XCTAssertEqual(try backupFiles(), [])
    }

    func testRepeatedBreakageKeepsEveryBackup() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("первая поломка".utf8).write(to: url)
        let dict = UserDictionary(url: url)
        dict.replace(entries: [DictionaryEntry(canonical: "Redis", variants: ["редис"])])

        try Data("вторая поломка".utf8).write(to: url)
        dict.replace(entries: [DictionaryEntry(canonical: "Kafka", variants: ["кафка"])])

        let contents = try backupFiles().map { try String(contentsOf: $0, encoding: .utf8) }
        XCTAssertEqual(Set(contents), ["первая поломка", "вторая поломка"])
    }

    private func backupFiles() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent != "dictionary.json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

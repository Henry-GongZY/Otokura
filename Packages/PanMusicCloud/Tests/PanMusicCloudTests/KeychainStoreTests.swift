import XCTest
import PanMusicCore
@testable import PanMusicCloud

final class KeychainStoreTests: XCTestCase {
    private func makeStore() -> KeychainStore {
        KeychainStore(storage: InMemoryKeychainStorage())
    }

    func testSaveAndReadRoundTrip() throws {
        let store = makeStore()
        let accountID = UUID()
        try store.save("s3cret!", accountID: accountID, field: .password)

        let value = try store.read(accountID: accountID, field: .password)
        XCTAssertEqual(value, "s3cret!")
    }

    func testUTF8SecretsSurviveRoundTrip() throws {
        let store = makeStore()
        let accountID = UUID()
        try store.save("密码!🔐", accountID: accountID, field: .password)
        XCTAssertEqual(try store.read(accountID: accountID, field: .password), "密码!🔐")
    }

    func testFieldsAreIsolated() throws {
        let store = makeStore()
        let accountID = UUID()
        try store.save("access", accountID: accountID, field: .accessToken)
        try store.save("refresh", accountID: accountID, field: .refreshToken)

        XCTAssertEqual(try store.read(accountID: accountID, field: .accessToken), "access")
        XCTAssertEqual(try store.read(accountID: accountID, field: .refreshToken), "refresh")
    }

    func testAccountsAreIsolated() throws {
        let store = makeStore()
        let first = UUID()
        let second = UUID()
        try store.save("one", accountID: first, field: .password)
        try store.save("two", accountID: second, field: .password)

        XCTAssertEqual(try store.read(accountID: first, field: .password), "one")
        XCTAssertEqual(try store.read(accountID: second, field: .password), "two")
    }

    func testSaveOverwritesExistingValue() throws {
        let store = makeStore()
        let accountID = UUID()
        try store.save("old", accountID: accountID, field: .password)
        try store.save("new", accountID: accountID, field: .password)
        XCTAssertEqual(try store.read(accountID: accountID, field: .password), "new")
    }

    func testReadMissingReturnsNilAndDeleteIsTolerant() throws {
        let store = makeStore()
        let accountID = UUID()
        XCTAssertNil(try store.read(accountID: accountID, field: .password))
        try store.delete(accountID: accountID, field: .password)
        XCTAssertNil(try store.read(accountID: accountID, field: .password))
    }

    func testDeleteAllRemovesEveryField() throws {
        let store = makeStore()
        let accountID = UUID()
        for field in KeychainField.allCases {
            try store.save("value-\(field.rawValue)", accountID: accountID, field: field)
        }

        try store.deleteAll(accountID: accountID)

        for field in KeychainField.allCases {
            XCTAssertNil(try store.read(accountID: accountID, field: field))
        }
    }

    func testRealKeychainStorageRoundTripsWhenAvailable() throws {
        // Exercises the SecItem implementation; skipped when the test host
        // cannot access a writable keychain (CI sandbox, no UI prompt wanted).
        let storage = SecItemKeychainStorage(service: "com.panmusic.ios.tests")
        let account = "probe-\(UUID().uuidString)"
        do {
            try storage.set(data: Data("value".utf8), account: account)
        } catch {
            throw XCTSkip("Keychain unavailable in this environment: \(error)")
        }
        XCTAssertEqual(try storage.data(account: account), Data("value".utf8))
        try storage.delete(account: account)
        XCTAssertNil(try storage.data(account: account))
    }
}

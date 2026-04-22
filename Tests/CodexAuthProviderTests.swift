import Foundation
import XCTest

@testable import Vodex

final class CodexAuthProviderTests: XCTestCase {
    override func tearDown() {
        URLProtocolStub.requestHandler = nil
        super.tearDown()
    }

    func testLoadStoredCredentialsUsesExplicitAccountID() throws {
        let authURL = try self.makeAuthFile([
            "auth_mode": "chatgpt",
            "tokens": [
                "access_token": TestSupport.makeJWT(accountID: "acct_from_access"),
                "refresh_token": "refresh-token",
                "id_token": TestSupport.makeJWT(accountID: "acct_from_id"),
                "account_id": "acct_explicit",
            ],
        ])

        let provider = LocalCodexAuthProvider(authFileURL: authURL)
        let credentials = try provider.loadStoredCredentials()

        XCTAssertEqual(credentials.accountID, "acct_explicit")
        XCTAssertEqual(credentials.refreshToken, "refresh-token")
    }

    func testLoadStoredCredentialsFallsBackToIDTokenAccountID() throws {
        let authURL = try self.makeAuthFile([
            "auth_mode": "chatgpt",
            "tokens": [
                "access_token": TestSupport.makeJWT(),
                "refresh_token": "refresh-token",
                "id_token": TestSupport.makeJWT(accountID: "acct_from_id"),
            ],
        ])

        let provider = LocalCodexAuthProvider(authFileURL: authURL)
        let credentials = try provider.loadStoredCredentials()

        XCTAssertEqual(credentials.accountID, "acct_from_id")
    }

    func testLoadStoredCredentialsFallsBackToAccessTokenAccountID() throws {
        let authURL = try self.makeAuthFile([
            "auth_mode": "chatgpt",
            "tokens": [
                "access_token": TestSupport.makeJWT(accountID: "acct_from_access"),
                "refresh_token": "refresh-token",
            ],
        ])

        let provider = LocalCodexAuthProvider(authFileURL: authURL)
        let credentials = try provider.loadStoredCredentials()

        XCTAssertEqual(credentials.accountID, "acct_from_access")
    }

    func testLoadStoredCredentialsRejectsAPIKeyOnlyAuth() throws {
        let authURL = try self.makeAuthFile([
            "auth_mode": "chatgpt",
            "OPENAI_API_KEY": "sk-test",
        ])

        let provider = LocalCodexAuthProvider(authFileURL: authURL)

        XCTAssertThrowsError(try provider.loadStoredCredentials()) { error in
            XCTAssertEqual(
                error as? CodexAuthProviderError,
                .invalidAuth("API-key-only auth is not supported. Sign in through the Codex ChatGPT flow.")
            )
        }
    }

    func testLoadStoredCredentialsRejectsMalformedJSON() throws {
        let tempDirectory = try self.makeTempDirectory()
        let authURL = tempDirectory.appendingPathComponent("auth.json")
        try Data("{ not json".utf8).write(to: authURL, options: .atomic)

        let provider = LocalCodexAuthProvider(authFileURL: authURL)

        XCTAssertThrowsError(try provider.loadStoredCredentials()) { error in
            XCTAssertEqual(
                error as? CodexAuthProviderError,
                .missingAuth("Codex auth.json could not be parsed.")
            )
        }
    }

    func testValidCredentialsRefreshPersistsMergedTokensAndPermissions() async throws {
        let tempDirectory = try self.makeTempDirectory()
        let authURL = tempDirectory.appendingPathComponent("auth.json")
        try TestSupport.writeJSON([
            "auth_mode": "chatgpt",
            "custom_key": "preserve-me",
            "tokens": [
                "access_token": TestSupport.makeJWT(accountID: "acct_old", expiresAt: Date().addingTimeInterval(-60)),
                "refresh_token": "old-refresh-token",
                "id_token": TestSupport.makeJWT(accountID: "acct_old"),
                "account_id": "acct_old",
                "custom_token_key": "keep-me",
            ],
        ], to: authURL)

        let session = TestSupport.makeSession()
        URLProtocolStub.requestHandler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://auth.openai.com/oauth/token")
            XCTAssertEqual(request.httpMethod, "POST")

            let body = try XCTUnwrap(try TestSupport.requestBody(from: request))
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["refresh_token"] as? String, "old-refresh-token")
            XCTAssertEqual(json["client_id"] as? String, "app_EMoamEEZ73f0CkXaXp7hrann")

            let response = HTTPURLResponse(
                url: try XCTUnwrap(request.url),
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let refreshedPayload: [String: Any] = [
                "access_token": TestSupport.makeJWT(accountID: "acct_new"),
                "refresh_token": "new-refresh-token",
                "id_token": TestSupport.makeJWT(accountID: "acct_new"),
            ]
            let data = try JSONSerialization.data(withJSONObject: refreshedPayload, options: [.sortedKeys])
            return (response, data)
        }

        let provider = LocalCodexAuthProvider(session: session, authFileURL: authURL)
        let refreshed = try await provider.validCredentials(forceRefresh: false)

        XCTAssertEqual(refreshed.accountID, "acct_old")
        XCTAssertEqual(refreshed.refreshToken, "new-refresh-token")

        let persisted = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: authURL)) as? [String: Any])
        XCTAssertEqual(persisted["custom_key"] as? String, "preserve-me")
        XCTAssertNotNil(persisted["last_refresh"] as? String)

        let tokens = try XCTUnwrap(persisted["tokens"] as? [String: Any])
        XCTAssertEqual(tokens["refresh_token"] as? String, "new-refresh-token")
        XCTAssertEqual(tokens["custom_token_key"] as? String, "keep-me")
        XCTAssertEqual(tokens["account_id"] as? String, "acct_old")

        let attributes = try FileManager.default.attributesOfItem(atPath: authURL.path)
        let permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(permissions, 0o600)
    }

    private func makeAuthFile(_ json: [String: Any]) throws -> URL {
        let tempDirectory = try self.makeTempDirectory()
        let authURL = tempDirectory.appendingPathComponent("auth.json")
        try TestSupport.writeJSON(json, to: authURL)
        return authURL
    }

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

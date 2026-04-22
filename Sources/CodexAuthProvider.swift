import Foundation

final class LocalCodexAuthProvider: CodexAuthProviderProtocol, @unchecked Sendable {
    private let fileManager: FileManager
    private let session: URLSession
    private let authFileURLOverride: URL?
    private let logger = AppLogger.shared
    private let refreshEndpoint = URL(string: "https://auth.openai.com/oauth/token")!
    private let clientID = "app_EMoamEEZ73f0CkXaXp7hrann"

    init(
        fileManager: FileManager = .default,
        session: URLSession = .shared,
        authFileURL: URL? = nil
    ) {
        self.fileManager = fileManager
        self.session = session
        self.authFileURLOverride = authFileURL
    }

    func loadStoredCredentials() throws -> CodexCredentials {
        let json = try self.readAuthFile()

        guard (json["auth_mode"] as? String) == "chatgpt" else {
            throw CodexAuthProviderError.missingAuth("Codex login was not found. Run `codex` and sign in with ChatGPT.")
        }

        guard let tokens = json["tokens"] as? [String: Any] else {
            if let apiKey = json["OPENAI_API_KEY"] as? String, !apiKey.isEmpty {
                throw CodexAuthProviderError.invalidAuth("API-key-only auth is not supported. Sign in through the Codex ChatGPT flow.")
            }
            throw CodexAuthProviderError.missingAuth("Codex login tokens were not found. Run `codex` and sign in again.")
        }

        guard let accessToken = tokens["access_token"] as? String, !accessToken.isEmpty,
              let refreshToken = tokens["refresh_token"] as? String, !refreshToken.isEmpty
        else {
            throw CodexAuthProviderError.missingAuth("Codex login tokens are incomplete. Run `codex` and sign in again.")
        }

        let idToken = tokens["id_token"] as? String
        let accountID = (tokens["account_id"] as? String)
            ?? Self.accountID(fromJWT: idToken)
            ?? Self.accountID(fromJWT: accessToken)

        guard let accountID, !accountID.isEmpty else {
            throw CodexAuthProviderError.invalidAuth("The Codex account identifier could not be resolved from your login.")
        }

        return CodexCredentials(
            accessToken: accessToken,
            refreshToken: refreshToken,
            idToken: idToken,
            accountID: accountID,
            expiresAt: Self.expirationDate(fromJWT: accessToken)
        )
    }

    func validCredentials(forceRefresh: Bool) async throws -> CodexCredentials {
        let storedCredentials = try self.loadStoredCredentials()
        if !forceRefresh, !Self.needsRefresh(storedCredentials) {
            return storedCredentials
        }

        let refreshed = try await self.refreshCredentials(storedCredentials)
        do {
            try self.persistRefreshedCredentials(oldRefreshToken: storedCredentials.refreshToken, refreshed: refreshed)
        } catch {
            self.logger.log(.error, category: "Auth", "Failed to persist refreshed credentials: \(error.localizedDescription)")
        }
        return refreshed
    }

    private func refreshCredentials(_ credentials: CodexCredentials) async throws -> CodexCredentials {
        var request = URLRequest(url: self.refreshEndpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "client_id": self.clientID,
            "grant_type": "refresh_token",
            "refresh_token": credentials.refreshToken,
            "scope": "openid profile email",
        ])

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await self.session.data(for: request)
        } catch {
            throw CodexAuthProviderError.needsRelogin("Codex token refresh failed: \(error.localizedDescription)")
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw CodexAuthProviderError.needsRelogin("Codex token refresh returned an invalid response.")
        }

        if httpResponse.statusCode == 401 {
            throw CodexAuthProviderError.needsRelogin("Your Codex login expired. Run `codex` and sign in again.")
        }

        guard httpResponse.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = json["access_token"] as? String,
              !accessToken.isEmpty
        else {
            throw CodexAuthProviderError.needsRelogin("Codex token refresh returned an invalid payload.")
        }

        let refreshToken = (json["refresh_token"] as? String) ?? credentials.refreshToken
        let idToken = (json["id_token"] as? String) ?? credentials.idToken
        let accountID = credentials.accountID
            .nilIfEmpty
            ?? Self.accountID(fromJWT: idToken)
            ?? Self.accountID(fromJWT: accessToken)

        guard let accountID, !accountID.isEmpty else {
            throw CodexAuthProviderError.invalidAuth("The refreshed Codex login payload did not contain an account identifier.")
        }

        return CodexCredentials(
            accessToken: accessToken,
            refreshToken: refreshToken,
            idToken: idToken,
            accountID: accountID,
            expiresAt: Self.expirationDate(fromJWT: accessToken)
        )
    }

    private func persistRefreshedCredentials(oldRefreshToken: String, refreshed: CodexCredentials) throws {
        let url = self.authFileURL()
        var json = try self.readAuthFile()
        let diskTokens = (json["tokens"] as? [String: Any]) ?? [:]
        let currentRefreshToken = diskTokens["refresh_token"] as? String
        guard currentRefreshToken == oldRefreshToken else { return }

        var mergedTokens = diskTokens
        mergedTokens["access_token"] = refreshed.accessToken
        mergedTokens["refresh_token"] = refreshed.refreshToken
        if let idToken = refreshed.idToken {
            mergedTokens["id_token"] = idToken
        }
        mergedTokens["account_id"] = refreshed.accountID
        json["tokens"] = mergedTokens
        json["last_refresh"] = ISO8601DateFormatter().string(from: Date())

        let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
        let temporaryURL = url.appendingPathExtension("tmp")
        try data.write(to: temporaryURL, options: .atomic)
        if self.fileManager.fileExists(atPath: url.path) {
            try self.fileManager.removeItem(at: url)
        }
        try self.fileManager.moveItem(at: temporaryURL, to: url)
        try self.fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func readAuthFile() throws -> [String: Any] {
        let url = self.authFileURL()
        guard self.fileManager.fileExists(atPath: url.path) else {
            throw CodexAuthProviderError.missingAuth("Codex login was not found at ~/.codex/auth.json.")
        }
        let data = try Data(contentsOf: url)
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw CodexAuthProviderError.missingAuth("Codex auth.json could not be parsed.")
        }
        guard let json = object as? [String: Any] else {
            throw CodexAuthProviderError.missingAuth("Codex auth.json could not be parsed.")
        }
        return json
    }

    private func authFileURL() -> URL {
        if let authFileURLOverride {
            return authFileURLOverride
        }
        return self.fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex")
            .appendingPathComponent("auth.json")
    }

    private static func needsRefresh(_ credentials: CodexCredentials) -> Bool {
        guard let expiresAt = credentials.expiresAt else { return false }
        return expiresAt.timeIntervalSinceNow < 300
    }

    private static func accountID(fromJWT token: String?) -> String? {
        guard let payload = self.jwtPayload(from: token),
              let auth = payload["https://api.openai.com/auth"] as? [String: Any]
        else {
            return nil
        }
        return (auth["chatgpt_account_id"] as? String)?.nilIfEmpty
    }

    private static func expirationDate(fromJWT token: String?) -> Date? {
        guard let payload = self.jwtPayload(from: token),
              let exp = payload["exp"] as? Double ?? (payload["exp"] as? NSNumber)?.doubleValue
        else {
            return nil
        }
        return Date(timeIntervalSince1970: exp)
    }

    private static func jwtPayload(from token: String?) -> [String: Any]? {
        guard let token, !token.isEmpty else { return nil }
        let segments = token.split(separator: ".")
        guard segments.count >= 2 else { return nil }
        var payload = String(segments[1])
        payload = payload.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let padding = 4 - payload.count % 4
        if padding < 4 {
            payload += String(repeating: "=", count: padding)
        }
        guard let data = Data(base64Encoded: payload),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return nil
        }
        return json
    }
}

private extension String {
    var nilIfEmpty: String? {
        self.isEmpty ? nil : self
    }
}

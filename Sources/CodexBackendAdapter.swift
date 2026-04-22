import Foundation
import UniformTypeIdentifiers

actor PrivateCodexBackendAdapter: CodexBackendAdapterProtocol {
    private let authProvider: CodexAuthProviderProtocol
    private let session: URLSession
    private let logger = AppLogger.shared
    private let versionProvider: @Sendable () -> String
    private var mismatchCount = 0

    init(
        authProvider: CodexAuthProviderProtocol,
        session: URLSession = .shared,
        versionProvider: @escaping @Sendable () -> String = {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    }) {
        self.authProvider = authProvider
        self.session = session
        self.versionProvider = versionProvider
    }

    func preflight() async -> BackendPreflightResult {
        let credentials: CodexCredentials
        do {
            credentials = try await self.authProvider.validCredentials(forceRefresh: false)
        } catch let error as CodexAuthProviderError {
            let authStatus: AuthStatus
            switch error {
            case .missingAuth:
                authStatus = .missingAuth
            case .needsRelogin, .invalidAuth:
                authStatus = .needsRelogin
            }

            return BackendPreflightResult(
                authStatus: authStatus,
                compatibilityState: .healthy,
                message: error.localizedDescription
            )
        } catch {
            return BackendPreflightResult(
                authStatus: .missingAuth,
                compatibilityState: .healthy,
                message: error.localizedDescription
            )
        }

        do {
            let (data, response) = try await self.performAuthorizedRequest(
                credentials: credentials,
                url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!,
                method: "GET",
                body: nil,
                contentType: nil
            )

            if self.isHTMLResponse(data: data, response: response) {
                self.mismatchCount = 0
                return BackendPreflightResult(
                    authStatus: .backendUnavailable,
                    compatibilityState: .incompatible,
                    message: "Vodex is incompatible with the current Codex backend."
                )
            }

            let usage = try JSONDecoder().decode(CodexUsageResponse.self, from: data)
            self.mismatchCount = 0

            guard let rateLimit = usage.rateLimit else {
                return BackendPreflightResult(
                    authStatus: .noCodexEntitlement,
                    compatibilityState: .healthy,
                    message: "No usable Codex rate-limit data was returned for this account."
                )
            }

            let windows = [rateLimit.primaryWindow, rateLimit.secondaryWindow].compactMap { $0 }
            if !windows.isEmpty, windows.allSatisfy({ $0.usedPercent >= 100 }) {
                return BackendPreflightResult(
                    authStatus: .quotaExhausted,
                    compatibilityState: .healthy,
                    message: "Your Codex quota is currently exhausted."
                )
            }

            return BackendPreflightResult(authStatus: .healthy, compatibilityState: .healthy, message: nil)
        } catch let error as CodexBackendError {
            switch error {
            case .needsRelogin:
                return BackendPreflightResult(authStatus: .needsRelogin, compatibilityState: .healthy, message: error.localizedDescription)
            case .backendUnavailable:
                return BackendPreflightResult(authStatus: .backendUnavailable, compatibilityState: .serviceUnavailable, message: error.localizedDescription)
            case .incompatible:
                return BackendPreflightResult(authStatus: .backendUnavailable, compatibilityState: .incompatible, message: error.localizedDescription)
            case .uploadFailed, .invalidResponse:
                return BackendPreflightResult(authStatus: .backendUnavailable, compatibilityState: .incompatible, message: error.localizedDescription)
            }
        } catch {
            return BackendPreflightResult(authStatus: .backendUnavailable, compatibilityState: .serviceUnavailable, message: error.localizedDescription)
        }
    }

    func transcribe(fileURL: URL) async throws -> TranscriptionResult {
        let credentials = try await self.authProvider.validCredentials(forceRefresh: false)
        let request = try Self.makeMultipartRequest(
            fileURL: fileURL,
            credentials: credentials,
            userAgent: "Vodex/\(self.versionProvider()) (macOS)"
        )

        do {
            let (data, response) = try await self.performAuthorizedUpload(
                request: request,
                credentials: credentials,
                fileURL: fileURL
            )

            if self.isHTMLResponse(data: data, response: response) {
                throw CodexBackendError.incompatible("Vodex is incompatible with the current Codex backend.")
            }

            let payload = try JSONDecoder().decode(TranscribeResponse.self, from: data)
            self.mismatchCount = 0
            return TranscriptionResult(text: payload.text)
        } catch let error as CodexBackendError {
            throw error
        } catch {
            throw CodexBackendError.invalidResponse("The Codex transcription response was invalid.")
        }
    }

    private func performAuthorizedUpload(
        request: URLRequest,
        credentials: CodexCredentials,
        fileURL: URL
    ) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await self.send(request)
        } catch CodexBackendError.needsRelogin {
            let refreshed = try await self.authProvider.validCredentials(forceRefresh: true)
            let refreshedRequest = try Self.makeMultipartRequest(
                fileURL: fileURL,
                credentials: refreshed,
                userAgent: "Vodex/\(self.versionProvider()) (macOS)"
            )
            return try await self.send(refreshedRequest)
        }
    }

    private func performAuthorizedRequest(
        credentials: CodexCredentials,
        url: URL,
        method: String,
        body: Data?,
        contentType: String?
    ) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(credentials.accountID, forHTTPHeaderField: "ChatGPT-Account-Id")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Vodex/\(self.versionProvider()) (macOS)", forHTTPHeaderField: "User-Agent")
        if let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        request.httpBody = body

        do {
            return try await self.send(request)
        } catch CodexBackendError.needsRelogin {
            let refreshed = try await self.authProvider.validCredentials(forceRefresh: true)
            var retryRequest = request
            retryRequest.setValue("Bearer \(refreshed.accessToken)", forHTTPHeaderField: "Authorization")
            retryRequest.setValue(refreshed.accountID, forHTTPHeaderField: "ChatGPT-Account-Id")
            return try await self.send(retryRequest)
        }
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await self.session.data(for: request)
        } catch {
            throw CodexBackendError.backendUnavailable("The Codex backend is currently unavailable: \(error.localizedDescription)")
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw CodexBackendError.invalidResponse("The Codex backend returned an invalid HTTP response.")
        }

        switch httpResponse.statusCode {
        case 200 ... 299:
            return (data, httpResponse)
        case 401, 403:
            throw CodexBackendError.needsRelogin("Your Codex login is no longer valid.")
        case 404, 415, 422:
            self.mismatchCount += 1
            if self.mismatchCount >= 2 {
                throw CodexBackendError.incompatible("Vodex is incompatible with the current Codex backend.")
            }
            throw CodexBackendError.uploadFailed("The Codex backend rejected the audio upload.")
        case 500 ... 599:
            throw CodexBackendError.backendUnavailable("The Codex backend returned HTTP \(httpResponse.statusCode).")
        default:
            let text = String(data: data, encoding: .utf8) ?? "Unknown backend error."
            self.logger.log(.error, category: "Backend", "Request failed with HTTP \(httpResponse.statusCode)")
            throw CodexBackendError.uploadFailed(text)
        }
    }

    private func isHTMLResponse(data: Data, response: HTTPURLResponse) -> Bool {
        if let contentType = response.value(forHTTPHeaderField: "Content-Type"),
           contentType.localizedCaseInsensitiveContains("text/html")
        {
            return true
        }
        guard let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        return text.hasPrefix("<!DOCTYPE html") || text.hasPrefix("<html")
    }

    static func makeMultipartRequest(fileURL: URL, credentials: CodexCredentials, userAgent: String) throws -> URLRequest {
        let boundary = "----Vodex-\(UUID().uuidString)"
        let body = try MultipartBody.make(fileURL: fileURL, boundary: boundary)
        var request = URLRequest(url: URL(string: "https://chatgpt.com/backend-api/transcribe")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(credentials.accountID, forHTTPHeaderField: "ChatGPT-Account-Id")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = body
        return request
    }
}

private struct CodexUsageResponse: Decodable {
    let rateLimit: RateLimit?

    enum CodingKeys: String, CodingKey {
        case rateLimit = "rate_limit"
    }

    struct RateLimit: Decodable {
        let primaryWindow: Window?
        let secondaryWindow: Window?

        enum CodingKeys: String, CodingKey {
            case primaryWindow = "primary_window"
            case secondaryWindow = "secondary_window"
        }
    }

    struct Window: Decodable {
        let usedPercent: Int

        enum CodingKeys: String, CodingKey {
            case usedPercent = "used_percent"
        }
    }
}

private struct TranscribeResponse: Decodable {
    let text: String
}

enum MultipartBody {
    static func make(fileURL: URL, boundary: String) throws -> Data {
        let fileData = try Data(contentsOf: fileURL)
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(fileURL.lastPathComponent)\"\r\n".utf8))
        body.append(Data("Content-Type: \(self.contentType(for: fileURL))\r\n\r\n".utf8))
        body.append(fileData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
    }

    private static func contentType(for fileURL: URL) -> String {
        if let type = UTType(filenameExtension: fileURL.pathExtension) {
            if type.conforms(to: .wav) {
                return "audio/wav"
            }
            if type.conforms(to: .mp3) {
                return "audio/mpeg"
            }
            if type.conforms(to: .audio) {
                return type.preferredMIMEType ?? "application/octet-stream"
            }
        }
        return "application/octet-stream"
    }
}

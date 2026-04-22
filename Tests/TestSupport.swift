import Foundation
import XCTest

@testable import Vodex

final class URLProtocolStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        _ = request
        return true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.requestHandler else {
            XCTFail("Missing URLProtocolStub.requestHandler")
            return
        }

        do {
            let (response, data) = try handler(self.request)
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: data)
            self.client?.urlProtocolDidFinishLoading(self)
        } catch {
            self.client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

struct MockAuthProvider: CodexAuthProviderProtocol {
    let storedCredentials: CodexCredentials?
    let validCredentialsResult: Result<CodexCredentials, Error>

    init(credentials: CodexCredentials) {
        self.storedCredentials = credentials
        self.validCredentialsResult = .success(credentials)
    }

    init(error: Error) {
        self.storedCredentials = nil
        self.validCredentialsResult = .failure(error)
    }

    func loadStoredCredentials() throws -> CodexCredentials {
        if let storedCredentials {
            return storedCredentials
        }
        switch self.validCredentialsResult {
        case let .success(credentials):
            return credentials
        case let .failure(error):
            throw error
        }
    }

    func validCredentials(forceRefresh: Bool) async throws -> CodexCredentials {
        _ = forceRefresh
        return try self.validCredentialsResult.get()
    }
}

enum TestSupport {
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocolStub.self]
        return URLSession(configuration: configuration)
    }

    static func makeCredentials(
        accessToken: String = makeJWT(accountID: "acct_test", expiresAt: Date().addingTimeInterval(3600)),
        refreshToken: String = "refresh-token",
        idToken: String? = nil,
        accountID: String = "acct_test",
        expiresAt: Date? = Date().addingTimeInterval(3600)
    ) -> CodexCredentials {
        CodexCredentials(
            accessToken: accessToken,
            refreshToken: refreshToken,
            idToken: idToken,
            accountID: accountID,
            expiresAt: expiresAt
        )
    }

    static func makeJWT(
        accountID: String? = nil,
        expiresAt: Date = Date().addingTimeInterval(3600)
    ) -> String {
        var payload: [String: Any] = [
            "exp": Int(expiresAt.timeIntervalSince1970),
        ]
        if let accountID {
            payload["https://api.openai.com/auth"] = [
                "chatgpt_account_id": accountID,
            ]
        }

        let header = ["alg": "none", "typ": "JWT"]
        return [
            base64URLEncode(jsonObject: header),
            base64URLEncode(jsonObject: payload),
            "signature",
        ].joined(separator: ".")
    }

    static func fixtureData(named name: String, testCase: XCTestCase) throws -> Data {
        let bundle = Bundle(for: type(of: testCase))
        let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: "json"))
        return try Data(contentsOf: url)
    }

    static func writeJSON(_ object: Any, to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    static func requestBody(from request: URLRequest) throws -> Data? {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else {
            return nil
        }

        stream.open()
        defer { stream.close() }

        var data = Data()
        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }

        while stream.hasBytesAvailable {
            let count = stream.read(buffer, maxLength: bufferSize)
            if count < 0 {
                throw stream.streamError ?? URLError(.cannotDecodeRawData)
            }
            if count == 0 {
                break
            }
            data.append(buffer, count: count)
        }

        return data
    }

    private static func base64URLEncode(jsonObject: Any) -> String {
        let data = try! JSONSerialization.data(withJSONObject: jsonObject, options: [.sortedKeys])
        return data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

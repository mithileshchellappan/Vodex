import Foundation
import XCTest

@testable import Vodex

final class CodexBackendAdapterTests: XCTestCase {
    private let credentials = TestSupport.makeCredentials()

    override func tearDown() {
        URLProtocolStub.requestHandler = nil
        super.tearDown()
    }

    func testPreflightClassifiesHealthyPayload() async throws {
        let session = TestSupport.makeSession()
        let fixture = try TestSupport.fixtureData(named: "wham-healthy", testCase: self)
        URLProtocolStub.requestHandler = { request in
            try self.assertPreflightRequest(request)
            return (
                HTTPURLResponse(
                    url: try XCTUnwrap(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                fixture
            )
        }

        let adapter = PrivateCodexBackendAdapter(
            authProvider: MockAuthProvider(credentials: self.credentials),
            session: session,
            versionProvider: { "1.2.3" }
        )

        let result = await adapter.preflight()

        XCTAssertEqual(result.authStatus, .healthy)
        XCTAssertEqual(result.compatibilityState, .healthy)
        XCTAssertNil(result.message)
    }

    func testPreflightClassifiesNoCodexEntitlementPayload() async throws {
        let session = TestSupport.makeSession()
        let fixture = try TestSupport.fixtureData(named: "wham-no-entitlement", testCase: self)
        URLProtocolStub.requestHandler = { request in
            try self.assertPreflightRequest(request)
            return (
                HTTPURLResponse(
                    url: try XCTUnwrap(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                fixture
            )
        }

        let adapter = PrivateCodexBackendAdapter(
            authProvider: MockAuthProvider(credentials: self.credentials),
            session: session
        )

        let result = await adapter.preflight()

        XCTAssertEqual(result.authStatus, .noCodexEntitlement)
        XCTAssertEqual(result.compatibilityState, .healthy)
    }

    func testPreflightClassifiesQuotaExhaustedPayload() async throws {
        let session = TestSupport.makeSession()
        let fixture = try TestSupport.fixtureData(named: "wham-quota-exhausted", testCase: self)
        URLProtocolStub.requestHandler = { request in
            try self.assertPreflightRequest(request)
            return (
                HTTPURLResponse(
                    url: try XCTUnwrap(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                fixture
            )
        }

        let adapter = PrivateCodexBackendAdapter(
            authProvider: MockAuthProvider(credentials: self.credentials),
            session: session
        )

        let result = await adapter.preflight()

        XCTAssertEqual(result.authStatus, .quotaExhausted)
        XCTAssertEqual(result.compatibilityState, .healthy)
    }

    func testPreflightTreatsHTMLAsIncompatible() async {
        let session = TestSupport.makeSession()
        URLProtocolStub.requestHandler = { request in
            try self.assertPreflightRequest(request)
            return (
                HTTPURLResponse(
                    url: try XCTUnwrap(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "text/html"]
                )!,
                Data("<html>login</html>".utf8)
            )
        }

        let adapter = PrivateCodexBackendAdapter(
            authProvider: MockAuthProvider(credentials: self.credentials),
            session: session
        )

        let result = await adapter.preflight()

        XCTAssertEqual(result.authStatus, .backendUnavailable)
        XCTAssertEqual(result.compatibilityState, .incompatible)
    }

    func testTranscribeBuildsMultipartUploadAndParsesResponse() async throws {
        let session = TestSupport.makeSession()
        let fixture = try TestSupport.fixtureData(named: "transcribe-success", testCase: self)
        let fileURL = try self.makeTemporaryWAV()

        URLProtocolStub.requestHandler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://chatgpt.com/backend-api/transcribe")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(self.credentials.accessToken)")
            XCTAssertEqual(request.value(forHTTPHeaderField: "ChatGPT-Account-Id"), self.credentials.accountID)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "Vodex/9.9.9 (macOS)")

            let contentType = try XCTUnwrap(request.value(forHTTPHeaderField: "Content-Type"))
            XCTAssertTrue(contentType.contains("multipart/form-data; boundary="))

            let body = try XCTUnwrap(try TestSupport.requestBody(from: request))
            let bodyText = try XCTUnwrap(String(data: body, encoding: .utf8))
            XCTAssertTrue(bodyText.contains("Content-Disposition: form-data; name=\"file\"; filename=\"sample.wav\""))
            XCTAssertTrue(bodyText.contains("Content-Type: audio/wav"))
            XCTAssertTrue(body.starts(with: Data("--".utf8)))
            XCTAssertTrue(bodyText.contains("RIFF"))

            return (
                HTTPURLResponse(
                    url: try XCTUnwrap(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                fixture
            )
        }

        let adapter = PrivateCodexBackendAdapter(
            authProvider: MockAuthProvider(credentials: self.credentials),
            session: session,
            versionProvider: { "9.9.9" }
        )

        let result = try await adapter.transcribe(fileURL: fileURL)

        XCTAssertEqual(result.text, "hello from fixture")
    }

    func testMultipartRequestUsesMimeTypeMatchingFileExtension() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("sample.mp3")
        try Data("fake mp3".utf8).write(to: fileURL, options: .atomic)

        let request = try PrivateCodexBackendAdapter.makeMultipartRequest(
            fileURL: fileURL,
            credentials: self.credentials,
            userAgent: "Vodex/9.9.9 (macOS)"
        )

        let body = try XCTUnwrap(try TestSupport.requestBody(from: request))
        let bodyText = try XCTUnwrap(String(data: body, encoding: .utf8))
        XCTAssertTrue(bodyText.contains("Content-Disposition: form-data; name=\"file\"; filename=\"sample.mp3\""))
        XCTAssertTrue(bodyText.contains("Content-Type: audio/mpeg"))
    }

    private func assertPreflightRequest(_ request: URLRequest) throws {
        XCTAssertEqual(request.url?.absoluteString, "https://chatgpt.com/backend-api/wham/usage")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(self.credentials.accessToken)")
        XCTAssertEqual(request.value(forHTTPHeaderField: "ChatGPT-Account-Id"), self.credentials.accountID)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
        XCTAssertNotNil(request.value(forHTTPHeaderField: "User-Agent"))
    }

    private func makeTemporaryWAV() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("sample.wav")
        let bytes = Data("RIFFfakeWAVEfmt ".utf8)
        try bytes.write(to: fileURL, options: .atomic)
        return fileURL
    }
}

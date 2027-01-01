import CadenceCore
import CryptoKit
import Foundation
import Testing

// MARK: - Deterministic URLProtocol Mock

private final class MockUpdateURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)

    private static let lock = NSLock()
    private static var handlers: [String: Handler] = [:]

    static func register(host: String, handler: @escaping Handler) {
        lock.lock()
        handlers[host] = handler
        lock.unlock()
    }

    static func unregister(host: String) {
        lock.lock()
        handlers.removeValue(forKey: host)
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let host = request.url?.host else { return false }
        lock.lock()
        let matched = handlers[host] != nil
        lock.unlock()
        return matched
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let host = request.url?.host else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        Self.lock.lock()
        let handler = Self.handlers[host]
        Self.lock.unlock()
        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !data.isEmpty {
                client?.urlProtocol(self, didLoad: data)
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

// MARK: - Tests

@Suite struct UpdateClientTests {
    private func makeMockSession(host: String, handler: @escaping MockUpdateURLProtocol.Handler) -> URLSession {
        MockUpdateURLProtocol.register(host: host, handler: handler)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockUpdateURLProtocol.self]
        return URLSession(configuration: config)
    }

    @Test func testSemanticVersionComparison() {
        #expect(AppVersion.isVersion("2.10.0", newerThan: "2.9.3"))
        #expect(AppVersion.isVersion("v2.0.1", newerThan: "2.0.0"))
        #expect(AppVersion.isVersion("V3", newerThan: "2.99.9"))
        #expect(!AppVersion.isVersion("2.0", newerThan: "2.0.0"))
        // Reject downgrades, pre-releases, and non-numeric strings.
        #expect(!AppVersion.isVersion("1.9.9", newerThan: "2.0.0"))
        #expect(!AppVersion.isVersion("2.1.0-beta.1", newerThan: "2.0.0"))
        #expect(!AppVersion.isVersion("2.1.0", newerThan: "dev"))
        #expect(!AppVersion.isVersion("", newerThan: "2.0.0"))
    }

    @Test func testReleaseParsesBasicGitHubResponse() throws {
        let json = #"""
            {
              "tag_name": "v2.0.0",
              "html_url": "https://github.com/pixelpsyche/Typeless-Rev/releases/tag/v2.0.0",
              "assets": [
                {"name": "notes.txt", "browser_download_url": "https://github.com/pixelpsyche/Typeless-Rev/releases/download/v2.0.0/notes.txt"},
                {"name": "Cadence.dmg", "browser_download_url": "https://github.com/pixelpsyche/Typeless-Rev/releases/download/v2.0.0/Cadence.dmg"}
              ]
            }
            """#
        let parsed = try UpdateClient.release(from: Data(json.utf8))
        #expect(
            parsed
                == UpdateClient.Release(
                    version: "2.0.0",
                    download: URL(
                        string: "https://github.com/pixelpsyche/Typeless-Rev/releases/download/v2.0.0/Cadence.dmg")!,
                    page: URL(string: "https://github.com/pixelpsyche/Typeless-Rev/releases/tag/v2.0.0")!))
    }

    @Test func testReleasePrefersVersionedDMGWithChecksumAndNotes() throws {
        let json = #"""
            {
              "tag_name": "v2.1.0",
              "html_url": "https://github.com/pixelpsyche/Typeless-Rev/releases/tag/v2.1.0",
              "body": "  - Auto-updates from GitHub Releases\n- Apple notarized DMG  ",
              "published_at": "2026-12-31T14:00:00Z",
              "draft": false,
              "prerelease": false,
              "assets": [
                {"name": "Cadence.dmg", "browser_download_url": "https://github.com/pixelpsyche/Typeless-Rev/releases/download/v2.1.0/Cadence.dmg"},
                {"name": "Cadence-2.1.0.dmg", "browser_download_url": "https://github.com/pixelpsyche/Typeless-Rev/releases/download/v2.1.0/Cadence-2.1.0.dmg"},
                {"name": "Cadence-2.1.0.dmg.sha256", "browser_download_url": "https://github.com/pixelpsyche/Typeless-Rev/releases/download/v2.1.0/Cadence-2.1.0.dmg.sha256"}
              ]
            }
            """#
        let parsed = try #require(try UpdateClient.release(from: Data(json.utf8)))
        #expect(parsed.version == "2.1.0")
        #expect(parsed.download.lastPathComponent == "Cadence-2.1.0.dmg")
        #expect(parsed.checksumURL?.lastPathComponent == "Cadence-2.1.0.dmg.sha256")
        #expect(parsed.notes == "- Auto-updates from GitHub Releases\n- Apple notarized DMG")
        #expect(parsed.publishedAt != nil)
    }

    @Test func testDraftPrereleaseAndInvalidAssetsAreIgnored() throws {
        let draft =
            #"{"tag_name":"v2.2.0","html_url":"https://github.com/x/y","draft":true,"assets":[{"name":"Cadence.dmg","browser_download_url":"https://example.com/Cadence.dmg"}]}"#
        let prerelease =
            #"{"tag_name":"v2.2.0","html_url":"https://github.com/x/y","prerelease":true,"assets":[{"name":"Cadence.dmg","browser_download_url":"https://example.com/Cadence.dmg"}]}"#
        let noDMG = #"{"tag_name":"v2.2.0","html_url":"https://github.com/x/y","assets":[]}"#
        let insecureHTTP =
            #"{"tag_name":"v2.2.0","html_url":"https://github.com/x/y","assets":[{"name":"Cadence.dmg","browser_download_url":"http://example.com/Cadence.dmg"}]}"#

        #expect(try UpdateClient.release(from: Data(draft.utf8)) == nil)
        #expect(try UpdateClient.release(from: Data(prerelease.utf8)) == nil)
        #expect(try UpdateClient.release(from: Data(noDMG.utf8)) == nil)
        #expect(try UpdateClient.release(from: Data(insecureHTTP.utf8)) == nil)
    }

    @Test func testSHA256ParsingAndStreamingFileHash() throws {
        let digest = String(repeating: "a1b2c3d4", count: 8)
        let other = String(repeating: "00112233", count: 8)
        let multi = """
            \(other)  Cadence.dmg
            \(digest.uppercased())  Cadence-2.1.0.dmg
            """
        #expect(UpdateClient.parseSHA256(from: multi, expectedFileName: "Cadence-2.1.0.dmg") == digest)
        #expect(UpdateClient.parseSHA256(from: "  \(digest)  \n") == digest)
        #expect(UpdateClient.parseSHA256(from: "not-a-valid-hash") == nil)

        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("cadence-sha-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: temp) }
        let bytes = Data("Cadence notarized auto-update payload".utf8)
        try bytes.write(to: temp)
        let expected = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        #expect(try UpdateClient.sha256Hex(of: temp) == expected)
    }

    @Test func testPreflightRejectsTranslocationAndAcceptsWritableDir() throws {
        let translocated = URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/ABC/d/Cadence.app")
        #expect(throws: UpdateClient.UpdateError.translocated) {
            try UpdateClient.preflightInstall(over: translocated)
        }

        let writableDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "cadence-preflight-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: writableDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: writableDir) }
        try UpdateClient.preflightInstall(over: writableDir.appendingPathComponent("Cadence.app"))
    }

    @Test func testRelaunchArgumentsRefreshIMERegistration() {
        let args = UpdateClient.relaunchArguments(pid: 4242, appPath: "/Users/test/Library/Input Methods/Cadence.app")
        #expect(args.count == 4)
        #expect(args[0] == "-c")
        #expect(args[1].contains("--register"))
        #expect(!args[1].contains("/usr/bin/open"))
        #expect(args[2] == "4242")
        #expect(args[3] == "/Users/test/Library/Input Methods/Cadence.app")
    }

    @Test func testConditionalETag404AndRateLimitHandling() async throws {
        let host = "mock-\(UUID().uuidString.lowercased()).example.test"
        defer { MockUpdateURLProtocol.unregister(host: host) }
        let url = URL(string: "https://\(host)/releases/latest")!
        let payload = Data(
            #"""
            {"tag_name":"v2.1.0","html_url":"https://github.com/pixelpsyche/Typeless-Rev/releases/tag/v2.1.0","assets":[
              {"name":"Cadence-2.1.0.dmg","browser_download_url":"https://github.com/pixelpsyche/Typeless-Rev/releases/download/v2.1.0/Cadence-2.1.0.dmg"}]}
            """#.utf8)

        let session = makeMockSession(host: host) { request in
            if request.value(forHTTPHeaderField: "If-None-Match") == "\"etag-210\"" {
                return (
                    HTTPURLResponse(
                        url: url, statusCode: 304, httpVersion: nil, headerFields: ["ETag": "\"etag-210\""])!,
                    Data()
                )
            }
            if request.value(forHTTPHeaderField: "If-None-Match") == "\"rate-limit\"" {
                return (
                    HTTPURLResponse(
                        url: url, statusCode: 403, httpVersion: nil,
                        headerFields: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1800000000"])!,
                    Data()
                )
            }
            if request.value(forHTTPHeaderField: "If-None-Match") == "\"not-found\"" {
                return (
                    HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!,
                    Data()
                )
            }
            return (
                HTTPURLResponse(
                    url: url, statusCode: 200, httpVersion: nil, headerFields: ["ETag": "\"etag-210\""])!,
                payload
            )
        }

        let client = UpdateClient(latestRelease: url, session: session)
        let first = try await client.checkForUpdate(currentVersion: "2.0.0")
        guard case .updateAvailable(let release, let etag) = first else {
            Issue.record("expected updateAvailable, got \(first)")
            return
        }
        #expect(release.version == "2.1.0")
        #expect(etag == "\"etag-210\"")

        let cached = try await client.checkForUpdate(currentVersion: "2.1.0", etag: "\"etag-210\"")
        #expect(cached == .notModified)

        let empty = try await client.checkForUpdate(currentVersion: "2.0.0", etag: "\"not-found\"")
        #expect(empty == .upToDate(etag: nil))

        do {
            _ = try await client.checkForUpdate(currentVersion: "2.0.0", etag: "\"rate-limit\"")
            Issue.record("expected rateLimited error")
        } catch let error as UpdateClient.UpdateError {
            #expect(error == .rateLimited(resetAt: Date(timeIntervalSince1970: 1_800_000_000)))
        }
    }

    @Test func testInstallFailsFastOnSHA256MismatchBeforeMounting() async throws {
        let host = "mock-dl-\(UUID().uuidString.lowercased()).example.test"
        defer { MockUpdateURLProtocol.unregister(host: host) }
        let dmgURL = URL(string: "https://\(host)/Cadence-2.1.0.dmg")!
        let shaURL = URL(string: "https://\(host)/Cadence-2.1.0.dmg.sha256")!
        let badDigest = String(repeating: "0", count: 64)

        let session = makeMockSession(host: host) { request in
            if request.url == dmgURL {
                return (
                    HTTPURLResponse(url: dmgURL, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                    Data("corrupted-dmg-bytes".utf8)
                )
            }
            return (
                HTTPURLResponse(url: shaURL, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                Data("\(badDigest)  Cadence-2.1.0.dmg\n".utf8)
            )
        }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            "cadence-update-target-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fakeApp = folder.appendingPathComponent("Cadence.app")

        let client = UpdateClient(latestRelease: dmgURL, session: session)
        let release = UpdateClient.Release(
            version: "2.1.0",
            download: dmgURL,
            page: URL(string: "https://github.com/pixelpsyche/Typeless-Rev/releases/tag/v2.1.0")!,
            checksumURL: shaURL)

        do {
            try await client.install(release, over: fakeApp)
            Issue.record("expected checksumMismatch error")
        } catch let error as UpdateClient.UpdateError {
            if case .checksumMismatch(let expected, _) = error {
                #expect(expected == badDigest)
            } else {
                Issue.record("unexpected UpdateError: \(error)")
            }
        }
    }
}

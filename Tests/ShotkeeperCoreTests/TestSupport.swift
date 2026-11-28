import Foundation
import XCTest
@testable import ShotkeeperCore

/// A fresh temp directory per test, removed afterwards (only ever our own files).
final class TempDir {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("shotkeeper-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func file(_ name: String, contents: String = "content", in subfolder: String? = nil) throws -> URL {
        var dir = url
        if let subfolder {
            dir = url.appendingPathComponent(subfolder, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let file = dir.appendingPathComponent(name)
        try Data(contents.utf8).write(to: file)
        return file
    }

    func names(in subfolder: String? = nil) throws -> [String] {
        let dir = subfolder.map { url.appendingPathComponent($0) } ?? url
        return try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
    }
}

func read(_ url: URL) -> String? {
    FileManager.default.contents(atPath: url.path).flatMap { String(data: $0, encoding: .utf8) }
}

/// Mutable value shared with @Sendable closures.
final class Locked<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()
    init(_ value: Value) { self.value = value }
    var get: Value { lock.withLock { value } }
    func set(_ newValue: Value) { lock.withLock { value = newValue } }
    func mutate<T>(_ body: (inout Value) -> T) -> T { lock.withLock { body(&value) } }
}

/// Clock whose sleeps return at once and advance time; records every sleep.
final class FakeClock: QueueClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    private var recorded: [Double] = []

    init(start: Date = Date(timeIntervalSince1970: 1_800_000_000)) { current = start }

    var sleeps: [Double] { lock.withLock { recorded } }
    func now() -> Date { lock.withLock { current } }
    func sleep(seconds: Double) async throws {
        lock.withLock {
            recorded.append(seconds)
            current = current.addingTimeInterval(seconds)
        }
        await Task.yield()
    }
}

/// Returns queued results in order; the last one repeats.
final class StubAnalyzer: ScreenshotAnalyzer, @unchecked Sendable {
    let backendID = "stub"
    private let results: Locked<[Result<ScreenshotAnalysis, AnalyzerError>]>
    let calls = Locked<[AnalysisContext]>([])

    init(_ results: [Result<ScreenshotAnalysis, AnalyzerError>]) { self.results = Locked(results) }
    convenience init(_ analysis: ScreenshotAnalysis) { self.init([.success(analysis)]) }

    func analyze(_ image: ImagePayload, context: AnalysisContext) async throws -> ScreenshotAnalysis {
        calls.mutate { $0.append(context) }
        let next = results.mutate { $0.count > 1 ? $0.removeFirst() : $0[0] }
        return try next.get()
    }
}

/// In-memory xattrs.
final class RecordingMetadataWriter: FileMetadataWriter, @unchecked Sendable {
    let attributes = Locked<[String: [String: Data]]>([:])

    func readExtendedAttribute(_ name: String, of url: URL) throws -> Data? {
        attributes.get[url.standardizedFileURL.path]?[name]
    }

    func writeExtendedAttribute(_ name: String, data: Data, to url: URL) throws {
        attributes.mutate { $0[url.standardizedFileURL.path, default: [:]][name] = data }
    }
}

func analysis(title: String?, confidence: Double = 0.9, tags: [String] = ["invoice", "acme"],
              description: String? = "An invoice from Acme Corp", tokens: Int? = 640) -> ScreenshotAnalysis {
    ScreenshotAnalysis(title: title, titleConfidence: confidence, sourceAppOrSite: "Mail", contentType: .receipt,
                       description: description, tags: tags, keyText: "Total 42.00 EUR", dateMentioned: "2026-01-13",
                       producedBy: "stub", billedInputTokens: tokens)
}

/// Lets queued Tasks run. Only for checking that something did *not* happen: yields do not guarantee that another
/// task ran (under CPU load it may not have), so never use this to wait for something to happen. Wait for the event
/// itself instead (`CallGate`, a status stream, `waitUntilIdle`).
func settle(_ rounds: Int = 200) async {
    for _ in 0..<rounds { await Task.yield() }
}

/// Awaits `operation`. If it has not finished after `seconds` of wall time, records a failure naming `waitingFor` and
/// returns nil, so a lost wakeup fails the test instead of hanging the whole run (2026-11-28: one hung for 40 min,
/// until the run's time limit). Only a backstop: a passing test never gets near the limit, and no test may depend
/// on it. The operation is left suspended after a timeout, which is fine because the test has already failed.
@discardableResult
func awaitOrFail<T: Sendable>(within seconds: Double = 60, _ waitingFor: String,
                              file: StaticString = #filePath, line: UInt = #line,
                              _ operation: @escaping @Sendable () async -> T) async -> T? {
    let timer = Locked<Task<Void, Never>?>(nil)
    let value: T? = await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
        let pending = Locked<CheckedContinuation<T?, Never>?>(continuation)
        let finish: @Sendable (T?) -> Void = { value in
            pending.mutate { slot -> CheckedContinuation<T?, Never>? in
                defer { slot = nil }
                return slot
            }?.resume(returning: value)
        }
        Task { finish(await operation()) }
        timer.set(Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            finish(nil)
        })
    }
    timer.get?.cancel()
    if value == nil { XCTFail("still waiting after \(Int(seconds)) s: \(waitingFor)", file: file, line: line) }
    return value
}

private enum CollectOutcome<Element: Sendable>: Sendable {
    case collected([Element])
    case timedOut
    case timerCancelled
}

/// Reads `stream` until `done` returns true for everything read so far (checked after each element) or the stream
/// finishes, and returns everything read. If that takes more than `seconds` of wall time, records a failure naming
/// `waitingFor` and returns nil. The read is then cancelled, which finishes an `AsyncStream`. Cancelling the calling
/// task also ends the read, and returns what was read until then.
///
/// The only place in `Tests/` that iterates an async sequence (`scripts/lint.sh`, rule `test-await-loop`): on
/// 2026-11-28 (PR 45) a bare `for await` over the index change feed waited for a change that no longer came, and hung
/// the run instead of failing. Like `awaitOrFail`, the limit is a backstop that a passing test never gets near.
@discardableResult
func collectOrFail<Element: Sendable>(_ stream: AsyncStream<Element>, within seconds: Double = 60,
                                      _ waitingFor: String, file: StaticString = #filePath, line: UInt = #line,
                                      until done: @escaping @Sendable ([Element]) -> Bool = { _ in false }) async -> [Element]? {
    let outcome = await withTaskGroup(of: CollectOutcome<Element>.self) { group -> CollectOutcome<Element> in
        group.addTask {
            var seen: [Element] = []
            for await element in stream {
                seen.append(element)
                if done(seen) { break }
            }
            return .collected(seen)
        }
        group.addTask {
            do { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) } catch { return .timerCancelled }
            return .timedOut
        }
        var result = CollectOutcome<Element>.timerCancelled
        for await next in group {
            if case .timerCancelled = next { continue } // the caller was cancelled: take what the read returns
            result = next
            break
        }
        group.cancelAll()
        return result
    }
    switch outcome {
    case .collected(let seen): return seen
    case .timedOut, .timerCancelled:
        XCTFail("still waiting after \(Int(seconds)) s: \(waitingFor)", file: file, line: line)
        return nil
    }
}

/// A handler stand-in that holds each call until the test releases it, so a test knows exactly which job is running
/// instead of guessing after some number of yields. Calls are released oldest first.
actor CallGate {
    /// Every call so far, in order (held or released).
    private(set) var arrivals: [URL] = []
    private var held: [CheckedContinuation<Void, Never>] = []
    private var arrivalWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    /// Call from the handler: records the call and returns once the test calls `releaseOldest()`.
    func enter(_ url: URL) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            held.append(continuation)
            arrivals.append(url)
            let reached = arrivals.count
            let ready = arrivalWaiters.filter { $0.count <= reached }
            arrivalWaiters.removeAll { $0.count <= reached }
            ready.forEach { $0.continuation.resume() }
        }
    }

    /// Returns once `count` calls have arrived in total. Wrap it in `awaitOrFail` so a call that never comes fails.
    func waitForArrivals(_ count: Int) async {
        guard arrivals.count < count else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            arrivalWaiters.append((count, continuation))
        }
    }

    /// Lets the oldest held call return. Returns false when no call is held (the test released one it never saw).
    @discardableResult
    func releaseOldest() -> Bool {
        guard !held.isEmpty else { return false }
        held.removeFirst().resume()
        return true
    }
}

extension AppSettings {
    /// Test shorthand: Cloudflare allowed since `.distantPast` (an upgraded or long-configured user).
    static let cloudflareSinceEver = UploadGrant(destination: .cloudflare, grantedAt: .distantPast)
}

extension IndexedScreenshot {
    /// Test row builder: a `done` row at `path` with placeholder file fields (`Screenshot.png`, hash `h-<path>`).
    /// Set anything else in `configure`, so a new column never needs a new parameter here.
    static func testRow(_ path: String, _ configure: (inout IndexedScreenshot) -> Void = { _ in }) -> IndexedScreenshot {
        var row = IndexedScreenshot(path: path, originalFilename: "Screenshot.png", contentHash: "h-\(path)", status: .done)
        configure(&row)
        return row
    }
}

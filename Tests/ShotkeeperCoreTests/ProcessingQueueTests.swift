import XCTest
@testable import ShotkeeperCore

final class QueuePrimitivesTests: XCTestCase {
    func testBackoffGrowsCapsAndJitters() {
        let policy = BackoffPolicy(initialDelay: 2, multiplier: 2, maxDelay: 10, jitter: 0.2)
        XCTAssertEqual(policy.delay(forAttempt: 1, random: 0.5), 2)
        XCTAssertEqual(policy.delay(forAttempt: 2, random: 0.5), 4)
        XCTAssertEqual(policy.delay(forAttempt: 3, random: 0.5), 8)
        XCTAssertEqual(policy.delay(forAttempt: 4, random: 0.5), 10)
        XCTAssertEqual(policy.delay(forAttempt: 9, random: 0.5), 10)
        XCTAssertEqual(policy.delay(forAttempt: 1, random: 0), 1.6, accuracy: 1e-9)
        XCTAssertEqual(policy.delay(forAttempt: 1, random: 1), 2.4, accuracy: 1e-9)
    }

    func testTokenBucket() {
        let t0 = Date(timeIntervalSince1970: 0)
        var bucket = TokenBucket(requestsPerMinute: 60, burst: 2)
        XCTAssertEqual(bucket.reserve(at: t0), 0)
        XCTAssertEqual(bucket.reserve(at: t0), 0)
        XCTAssertEqual(bucket.reserve(at: t0), 1, accuracy: 1e-9)
        XCTAssertEqual(bucket.reserve(at: t0), 2, accuracy: 1e-9, "waiters queue up")
        XCTAssertEqual(bucket.reserve(at: t0.addingTimeInterval(10)), 0, "refilled (capped at burst)")
        XCTAssertEqual(bucket.reserve(at: t0.addingTimeInterval(10)), 0)
        XCTAssertEqual(bucket.reserve(at: t0.addingTimeInterval(10)), 1, accuracy: 1e-9)

        var unlimited = TokenBucket(requestsPerMinute: 0)
        for _ in 0..<100 { XCTAssertEqual(unlimited.reserve(at: t0), 0) }
    }
}

final class ProcessingQueueTests: XCTestCase {
    let a = URL(fileURLWithPath: "/shots/a.png")
    let b = URL(fileURLWithPath: "/shots/b.png")
    let c = URL(fileURLWithPath: "/shots/c.png")

    /// Handler that throws the scripted errors in order, then succeeds.
    private func scripted(_ errors: [Error]) -> (handler: ProcessingQueue.Handler, calls: Locked<[URL]>) {
        let script = Locked(errors)
        let calls = Locked<[URL]>([])
        return ({ url in
            calls.mutate { $0.append(url) }
            if let error = script.mutate({ $0.isEmpty ? nil : $0.removeFirst() }) { throw error }
        }, calls)
    }

    private func makeQueue(_ handler: @escaping ProcessingQueue.Handler, clock: FakeClock, maxAttempts: Int = 5,
                           rpm: Int = 0, burst: Int = 3, probe: (@Sendable () async -> Bool)? = nil) -> ProcessingQueue {
        ProcessingQueue(configuration: .init(maxAttempts: maxAttempts, requestsPerMinute: rpm, burst: burst),
                        clock: clock, random: { 0.5 }, probe: probe, handler: handler)
    }

    /// Waits, without polling, until the queue publishes a status that matches (`statusUpdates()` starts with the
    /// current status and yields every change), and fails the test if that never happens. This used to be 2000
    /// `Task.yield()`s that then returned whatever status it saw. Under CPU load the yields ran out first, and the test
    /// carried on as if the status had been reached (2026-11-28, 16 workers: a failure, and a 40 min hang).
    private func waitForStatus(_ queue: ProcessingQueue, file: StaticString = #filePath, line: UInt = #line,
                               _ predicate: @escaping @Sendable (QueueStatus) -> Bool) async -> QueueStatus {
        let updates = await queue.statusUpdates()
        let matched = await awaitOrFail("the queue never published the expected status", file: file, line: line) {
            for await status in updates where predicate(status) { return Optional(status) }
            return nil // the queue never finishes a status stream
        }
        if let status = matched ?? nil { return status }
        return await queue.status
    }

    func testProcessesInOrderAndDeduplicates() async {
        let (handler, calls) = scripted([])
        let queue = makeQueue(handler, clock: FakeClock())
        await queue.pause()  // keep jobs queued so the duplicate arrives while `a` is still pending
        await queue.enqueue(a)
        await queue.enqueue(b)
        await queue.enqueue(a)
        let queued = await queue.queuedCount
        XCTAssertEqual(queued, 2)
        await queue.resume()
        await queue.waitUntilIdle()
        XCTAssertEqual(calls.get, [a, b])
        let status = await queue.status
        XCTAssertEqual(status, .idle)
        let succeeded = await queue.succeededCount
        XCTAssertEqual(succeeded, 2)
    }

    func testRetryableErrorsBackOffExponentially() async {
        let clock = FakeClock()
        let (handler, calls) = scripted([AnalyzerError.serverError(status: 503, message: "busy"),
                                         AnalyzerError.serverError(status: 500, message: "oops")])
        let queue = makeQueue(handler, clock: clock)
        await queue.enqueue(a)
        await queue.waitUntilIdle()
        XCTAssertEqual(calls.get.count, 3)
        XCTAssertEqual(clock.sleeps, [2, 4])
        let failed = await queue.failedCount
        XCTAssertEqual(failed, 0)
    }

    func testRateLimitedRespectsRetryAfter() async {
        let clock = FakeClock()
        let (handler, calls) = scripted([AnalyzerError.rateLimited(retryAfter: 7), AnalyzerError.rateLimited(retryAfter: nil)])
        let queue = makeQueue(handler, clock: clock)
        await queue.enqueue(a)
        await queue.waitUntilIdle()
        XCTAssertEqual(calls.get.count, 3)
        XCTAssertEqual(clock.sleeps, [7, 4], "retryAfter used as-is, then backoff for attempt 2")
    }

    func testGivesUpAfterMaxAttempts() async {
        let clock = FakeClock()
        let (handler, calls) = scripted(Array(repeating: AnalyzerError.serverError(status: 500, message: "x"), count: 10))
        let queue = makeQueue(handler, clock: clock, maxAttempts: 3)
        await queue.enqueue(a)
        await queue.enqueue(b)
        await queue.waitUntilIdle()
        XCTAssertEqual(calls.get, [a, a, a, b, b, b])
        let failed = await queue.failedCount
        XCTAssertEqual(failed, 2)
        let lastFailure = await queue.lastFailure
        XCTAssertEqual(lastFailure?.url, b)
    }

    func testPermanentErrorsFailImmediately() async {
        let clock = FakeClock()
        let (handler, calls) = scripted([AnalyzerError.badRequest(status: 400, message: "no"),
                                         AnalyzerError.invalidResponse("junk"), CocoaError(.fileNoSuchFile)])
        let queue = makeQueue(handler, clock: clock)
        for url in [a, b, c] { await queue.enqueue(url) }
        await queue.waitUntilIdle()
        XCTAssertEqual(calls.get, [a, b, c])
        XCTAssertEqual(clock.sleeps, [])
        let failed = await queue.failedCount
        XCTAssertEqual(failed, 3)
    }

    func testTokenBucketSpacesRequests() async {
        let clock = FakeClock()
        let (handler, calls) = scripted([])
        let queue = makeQueue(handler, clock: clock, rpm: 60, burst: 1)
        for url in [a, b, c] { await queue.enqueue(url) }
        await queue.waitUntilIdle()
        XCTAssertEqual(calls.get.count, 3)
        XCTAssertEqual(clock.sleeps, [1, 1])
    }

    func testPauseHoldsUntilResume() async {
        let (handler, calls) = scripted([])
        let queue = makeQueue(handler, clock: FakeClock())
        await queue.pause()
        await queue.enqueue(a)
        await queue.enqueue(b)
        await settle()
        XCTAssertEqual(calls.get, [])
        let status = await queue.status
        XCTAssertEqual(status, .paused(until: nil))
        await queue.resume()
        await queue.waitUntilIdle()
        XCTAssertEqual(calls.get, [a, b])
    }

    func testTimedPauseResumesByItself() async {
        let clock = FakeClock()
        let (handler, calls) = scripted([])
        let queue = makeQueue(handler, clock: clock)
        await queue.pause(until: clock.now().addingTimeInterval(600))
        await queue.enqueue(a)
        await queue.waitUntilIdle()
        XCTAssertEqual(calls.get, [a])
        XCTAssertEqual(clock.sleeps, [600])
    }

    func testOfflineHoldsWithoutUsingAttempts() async {
        let clock = FakeClock()
        let (handler, calls) = scripted([AnalyzerError.unreachable("refused"), AnalyzerError.unreachable("refused")])
        let queue = makeQueue(handler, clock: clock, maxAttempts: 1)
        let updates = await queue.statusUpdates()
        // Read the stream until the job is over, rather than cancelling the reader after a few yields. Cancelling
        // throws away whatever it has not read yet, so under CPU load it saw [] (2026-11-28).
        let watcher = Task { () -> [QueueStatus] in
            var seen: [QueueStatus] = []
            for await status in updates {
                seen.append(status)
                if status == .idle, seen.contains(.offline) { break }
            }
            return seen
        }
        await queue.enqueue(a)
        await awaitOrFail("the queue never became idle") { await queue.waitUntilIdle() }
        let seen = await awaitOrFail("no .idle status after .offline") { await watcher.value } ?? []
        XCTAssertEqual(calls.get.count, 3, "offline retries do not count against maxAttempts=1")
        XCTAssertEqual(clock.sleeps, [5, 10], "offline backoff")
        let failed = await queue.failedCount
        XCTAssertEqual(failed, 0)
        XCTAssertTrue(seen.contains(.offline), "\(seen)")
        XCTAssertEqual(seen.first, .idle)
        XCTAssertEqual(seen.last, .idle)
    }

    func testOfflineProbesBeforeRetrying() async {
        let clock = FakeClock()
        let probes = Locked([false, false, true])
        let (handler, calls) = scripted([AnalyzerError.unreachable("down")])
        let queue = makeQueue(handler, clock: clock, probe: { probes.mutate { $0.removeFirst() } })
        await queue.enqueue(a)
        await queue.waitUntilIdle()
        XCTAssertEqual(calls.get.count, 2, "the job is retried only once the probe succeeds")
        XCTAssertEqual(clock.sleeps, [5, 10, 20])
    }

    func testUnauthorizedHoldsInErrorUntilResume() async {
        let (handler, calls) = scripted([AnalyzerError.unauthorized("HTTP 401: {\"errors\":[{\"message\":\"bad token\"}]}")])
        let queue = makeQueue(handler, clock: FakeClock())
        await queue.enqueue(a)
        await queue.enqueue(b)
        let held = QueueStatus.error("the model backend rejected the token")
        let status = await waitForStatus(queue) { $0 == held }
        XCTAssertEqual(status, held, "the menu shows readable text, never the server's response body")
        await settle()
        XCTAssertEqual(calls.get, [a], "held: nothing else runs")
        await queue.resume()
        await queue.waitUntilIdle()
        XCTAssertEqual(calls.get, [a, a, b])
        let failed = await queue.failedCount
        XCTAssertEqual(failed, 0)
    }

    /// Out of credits / a spending limit (OpenRouter 402 without Retry-After, 403 budget): an account state the user
    /// fixes on the provider's site. The queue holds with Shotkeeper's own text and Resume continues.
    func testAccountStateHoldsUntilResume() async {
        for text in [OpenRouterBackend.outOfCreditsText, OpenRouterBackend.spendingLimitText] {
            let (handler, calls) = scripted([AnalyzerError.accountState(text)])
            let queue = makeQueue(handler, clock: FakeClock())
            await queue.enqueue(a)
            await queue.enqueue(b)
            let held = QueueStatus.error(text)
            let status = await waitForStatus(queue) { $0 == held }
            XCTAssertEqual(status, held)
            await settle()
            XCTAssertEqual(calls.get, [a], "held: nothing else runs, nothing is marked failed")
            await queue.resume()
            await queue.waitUntilIdle()
            XCTAssertEqual(calls.get, [a, a, b])
            let failed = await queue.failedCount
            XCTAssertEqual(failed, 0)
        }
        XCTAssertEqual(OpenRouterBackend.outOfCreditsText, "OpenRouter is out of credits. Add credits, then choose Resume")
    }

    /// Changing the rate must not drop or release queued jobs: a paused queue stays paused with its jobs.
    func testSetRequestsPerMinuteKeepsPauseAndJobsAndAppliesTheNewRate() async {
        let (handler, calls) = scripted([])
        let clock = FakeClock()
        let queue = makeQueue(handler, clock: clock, rpm: 60, burst: 1)
        await queue.pause()
        await queue.enqueue(a)
        await queue.enqueue(b)
        await queue.setRequestsPerMinute(6)
        await settle()
        XCTAssertEqual(calls.get, [], "still paused")
        let status = await queue.status
        XCTAssertEqual(status, .paused(until: nil))
        let rate = await queue.configuration.requestsPerMinute
        XCTAssertEqual(rate, 6)
        let queued = await queue.queuedCount
        XCTAssertEqual(queued, 2)
        await queue.resume()
        await queue.waitUntilIdle()
        XCTAssertEqual(calls.get, [a, b])
        XCTAssertTrue(clock.sleeps.contains { abs($0 - 10) < 0.01 }, "6/min, burst 1: second job waits 10 s; \(clock.sleeps)")
    }

    func testProcessingStatusReportsRemaining() async {
        let gate = CallGate()
        let queue = ProcessingQueue(configuration: .init(requestsPerMinute: 0), clock: FakeClock()) { url in
            await gate.enter(url)
        }
        await queue.enqueue(a)
        await queue.enqueue(b)
        // Wait for the handler call itself. This used to poll a fixed number of yields. When that ran out first, the
        // test released nothing, and the job it never released hung the run for 40 min (2026-11-28).
        await awaitOrFail("job a never reached the handler") { await gate.waitForArrivals(1) }
        let status = await queue.status
        XCTAssertEqual(status, .processing(current: a, remaining: 1))
        await gate.releaseOldest()
        await awaitOrFail("job b never reached the handler") { await gate.waitForArrivals(2) }
        let second = await queue.status
        XCTAssertEqual(second, .processing(current: b, remaining: 0))
        await gate.releaseOldest()
        await awaitOrFail("the queue never became idle") { await queue.waitUntilIdle() }
        let arrivals = await gate.arrivals
        XCTAssertEqual(arrivals, [a, b])
    }

    /// Rendezvous instead of timing: the first job waits until a second job is running at the same time. If jobs do
    /// not run in parallel, the first job is never released and `awaitOrFail` fails the test. (Was `settle(50)`, which
    /// was flaky on a 2-core CI runner: the first job could finish its yields before the second worker started. Then
    /// it was a 5 s fallback timer, which could release the first job before a CPU-starved second worker started.)
    func testConcurrencyRunsJobsInParallel() async {
        struct Rendezvous { var arrived = 0; var waiter: CheckedContinuation<Void, Never>?; var released = false }
        let running = Locked(0)
        let peak = Locked(0)
        let state = Locked(Rendezvous())
        @Sendable func release() {
            state.mutate { s -> CheckedContinuation<Void, Never>? in
                s.released = true
                defer { s.waiter = nil }
                return s.waiter
            }?.resume()
        }
        let queue = ProcessingQueue(configuration: .init(concurrency: 2, requestsPerMinute: 0), clock: FakeClock()) { _ in
            let now = running.mutate { $0 += 1; return $0 }
            peak.mutate { $0 = max($0, now) }
            let arrival = state.mutate { $0.arrived += 1; return $0.arrived }
            if arrival == 1 {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    let releasedAlready = state.mutate { s -> Bool in
                        if s.released { return true }
                        s.waiter = continuation
                        return false
                    }
                    if releasedAlready { continuation.resume() }
                }
            } else if arrival == 2 {
                release()
            }
            running.mutate { $0 -= 1 }
        }
        for url in [a, b, c] { await queue.enqueue(url) }
        await awaitOrFail("the first job never saw a second job running beside it") { await queue.waitUntilIdle() }
        XCTAssertEqual(peak.get, 2)
    }

    // MARK: Process Existing requests carried by jobs (review 4 S1, S2)

    func testARequestIsGivenToEveryAttemptOfItsJobAndDroppedAfterIt() async throws {
        let request = ProcessExistingRequest(authorization: .init(target: .cloudflare), generation: 0)
        let seen = Locked<[ProcessExistingRequest?]>([])
        let failures = Locked(2)
        let queue = ProcessingQueue(configuration: .init(requestsPerMinute: 0), clock: FakeClock(), random: { 0.5 },
                                    jobHandler: { _, carried in
            seen.mutate { $0.append(carried) }
            if failures.mutate({ $0 -= 1; return $0 >= 0 }) { throw AnalyzerError.serverError(status: 503, message: "busy") }
        })
        await queue.enqueue(a, processExisting: request)
        await queue.waitUntilIdle()
        XCTAssertEqual(seen.get, [request, request, request])
        let carried = await queue.carriedRequestCount
        XCTAssertEqual(carried, 0)
        await queue.enqueue(a) // a later file event for the same path
        await queue.waitUntilIdle()
        XCTAssertEqual(seen.get.last, .some(nil), "nothing left for a later job")
    }

    /// Review 4 S2: Process Existing twice while the file is in flight left a request behind for a later run.
    func testARequestForARunningJobIsNotKeptForLater() async throws {
        let request = ProcessExistingRequest(authorization: .init(target: .cloudflare), generation: 0)
        let seen = Locked<[ProcessExistingRequest?]>([])
        let gate = CallGate() // was a 2 s real-time poll, which a CPU-starved worker could outlast
        let queue = ProcessingQueue(configuration: .init(requestsPerMinute: 0), clock: FakeClock(), random: { 0.5 },
                                    jobHandler: { url, carried in
            seen.mutate { $0.append(carried) }
            await gate.enter(url)
        })
        await queue.enqueue(a, processExisting: request)
        await awaitOrFail("the job never reached the handler") { await gate.waitForArrivals(1) }
        await queue.enqueue(a, processExisting: request) // the second Process Existing while in flight
        let carriedWhileRunning = await queue.carriedRequestCount
        XCTAssertEqual(carriedWhileRunning, 1, "only the running job's own request")
        await gate.releaseOldest()
        await awaitOrFail("the queue never became idle") { await queue.waitUntilIdle() }
        let carried = await queue.carriedRequestCount
        XCTAssertEqual(carried, 0, "nothing stale")
        await queue.enqueue(a)
        await awaitOrFail("the later run never reached the handler") { await gate.waitForArrivals(2) }
        await gate.releaseOldest()
        await awaitOrFail("the queue never became idle") { await queue.waitUntilIdle() }
        XCTAssertEqual(seen.get, [request, nil], "a later run gets the normal time rule")
    }

    func testAWaitingJobTakesOnALaterRequest() async throws {
        let request = ProcessExistingRequest(authorization: .init(target: .cloudflare), generation: 0)
        let seen = Locked<[ProcessExistingRequest?]>([])
        let queue = ProcessingQueue(configuration: .init(requestsPerMinute: 0), clock: FakeClock(), random: { 0.5 },
                                    jobHandler: { _, carried in seen.mutate { $0.append(carried) } })
        await queue.pause()
        await queue.enqueue(a) // the watcher
        await queue.enqueue(a, processExisting: request) // then Process Existing, before it ran
        await queue.resume()
        await queue.waitUntilIdle()
        XCTAssertEqual(seen.get, [request])
    }
}

import XCTest
@testable import ShotkeeperCore

/// "Read Text in Existing Screenshots…" (wave 1 ticket 08) through seam 3: `ReadExistingText` and the
/// `TextRecognitionRunner` with a stub `TextRecognizer`, over a real index.
final class ReadExistingTextTests: XCTestCase {
    var dir: TempDir!
    var index: ScreenshotIndex!

    override func setUpWithError() throws {
        dir = try TempDir()
        index = try ScreenshotIndex.inMemory()
    }

    override func tearDown() { dir = nil }

    /// An analysed (`done`) row for a real file in the temp folder, with the given text state.
    @discardableResult
    private func row(_ name: String, text status: TextStatus?, takenAt seconds: TimeInterval = 1_800_000_000,
                     _ configure: (inout IndexedScreenshot) -> Void = { _ in }) throws -> IndexedScreenshot {
        let url = try dir.file(name, contents: "png bytes of \(name)")
        var row = IndexedScreenshot.testRow(url.path) {
            $0.textStatus = status
            $0.capturedAt = Date(timeIntervalSince1970: seconds)
            if status == .failed {
                $0.textError = "could not read the text (com.apple.Vision 9)"
                $0.textRecognizedBy = "vision-r3-accurate-h1/32-lc0"
            }
            if status == .done { $0.recognizedText = "Total 42.00" }
        }
        configure(&row)
        row.id = try index.save(row)
        return row
    }

    // MARK: Which rows

    func testCountsAnalysedRowsNeverReadOrFailed() throws {
        try row("never.png", text: nil)
        try row("failed.png", text: .failed)
        try row("done.png", text: .done)
        try row("none.png", text: .noText)
        try row("queued.png", text: .pending)
        try row("not-analysed.png", text: nil) { $0.status = .failed }
        try row("skipped.png", text: nil) { $0.status = .skipped }

        XCTAssertEqual(try index.existingTextToReadCount(), 2)
    }

    func testStartQueuesThemReportsTheCountAndTheRunnerReadsThemNewestFirst() async throws {
        let old = try row("old.png", text: nil, takenAt: 1_000)
        let failed = try row("failed.png", text: .failed, takenAt: 2_000)
        let new = try row("new.png", text: nil, takenAt: 3_000)
        let done = try row("done.png", text: .done, takenAt: 4_000)
        let reading = ReadExistingText(index: index)

        let queued = try await reading.start()

        XCTAssertEqual(queued, 3)
        for path in [old.path, failed.path, new.path] {
            XCTAssertEqual(try index.lookup(byPath: path)?.textStatus, .pending, path)
        }
        XCTAssertEqual(try index.existingTextToReadCount(), 0, "nothing is left to ask for")
        XCTAssertEqual(try index.lookup(byPath: old.path)?.textStatusBeforeRun, .notRequested)
        let failedQueued = try XCTUnwrap(index.lookup(byPath: failed.path))
        XCTAssertEqual(failedQueued.textStatusBeforeRun, .failed)
        XCTAssertEqual(failedQueued.textError, failed.textError, "`text_error` keeps the old reason while queued")
        let recognizer = StubTextRecognizer([.success([line("Invoice")])])
        await TextRecognitionRunner(index: index, recognizer: recognizer).drain()
        XCTAssertEqual(recognizer.reads.get.map(\.lastPathComponent), ["new.png", "failed.png", "old.png"])
        for path in [old.path, failed.path, new.path] {
            let after = try XCTUnwrap(index.lookup(byPath: path))
            XCTAssertEqual(after.textStatus, .done, path)
            XCTAssertEqual(after.recognizedText, "Invoice", path)
            XCTAssertNil(after.textError, path)
            XCTAssertNil(after.textStatusBeforeRun, "\(path): a read row is no longer the run's")
        }
        XCTAssertEqual(try index.lookup(byPath: done.path)?.recognizedText, "Total 42.00", "a read row is not read again")
    }

    // MARK: Progress (stories 40, 43, 44)

    func testProgressCountsDownAndFailuresDoNotStopTheRun() async throws {
        let missing = try row("missing.png", text: nil, takenAt: 4_000)
        try FileManager.default.removeItem(atPath: missing.path)  // moved away after it was indexed (story 44)
        try row("broken.png", text: .failed, takenAt: 3_000)
        try row("receipt.png", text: nil, takenAt: 2_000)
        try row("blank.png", text: nil, takenAt: 1_000)
        let reading = ReadExistingText(index: index)
        let updates = reading.updates

        try await reading.start()
        let started = await reading.progress
        XCTAssertEqual(started, ReadExistingTextProgress(phase: .reading, left: 4, read: 0, failed: 0))
        let recognizer = StubTextRecognizer([.failure(NSError(domain: "com.apple.Vision", code: 9)),
                                             .success([line("Total")]), .success([])])
        await TextRecognitionRunner(index: index, recognizer: recognizer).drain()

        let seen = await collect(updates, until: { $0.phase != .reading })
        XCTAssertEqual(seen.first, started)
        XCTAssertEqual(seen.map(\.left), [4, 3, 2, 1, 0], "one step per row")
        XCTAssertEqual(seen.last, ReadExistingTextProgress(phase: .finished, left: 0, read: 2, failed: 2),
                       "no text counts as read; a missing file and a Vision error as could not be read")
        let after = await reading.progress
        XCTAssertNil(after, "no run any more")
        XCTAssertEqual(try index.existingTextToReadCount(), 2, "the failed ones are offered again")
    }

    func testStopReportsHowManyWereRead() async throws {
        try row("a.png", text: nil, takenAt: 3_000)
        try row("b.png", text: nil, takenAt: 2_000)
        try row("c.png", text: .failed, takenAt: 1_000)
        let reading = ReadExistingText(index: index)
        let updates = reading.updates
        try await reading.start()
        let recognizer = StubTextRecognizer([.success([line("Total")])])
        let runner = TextRecognitionRunner(index: index, recognizer: recognizer)
        recognizer.whileReading.set { await runner.stop() }  // one row, then the runner stops
        await runner.drain()

        try await reading.stop()

        let seen = await collect(updates, until: { $0.phase != .reading })
        XCTAssertEqual(seen.last, ReadExistingTextProgress(phase: .stopped, left: 0, read: 1, failed: 0))
        let after = await reading.progress
        XCTAssertNil(after)
    }

    /// Updates until one matches `done` (included), or what came within 5 s.
    private func collect(_ updates: AsyncStream<ReadExistingTextProgress>,
                         until done: @escaping @Sendable (ReadExistingTextProgress) -> Bool) async -> [ReadExistingTextProgress] {
        await withTaskGroup(of: [ReadExistingTextProgress]?.self) { group in
            group.addTask {
                var seen: [ReadExistingTextProgress] = []
                for await update in updates {
                    seen.append(update)
                    if done(update) { break }
                }
                return seen
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? []
        }
    }

    // MARK: Quit and relaunch (story 41)

    func testQueuedRowsSurviveAReopenAndCanStillBeReadOrPutBack() async throws {
        let file = dir.url.appendingPathComponent("support/index.sqlite")
        index = try ScreenshotIndex(fileURL: file)
        let never = try row("never.png", text: nil, takenAt: 1_000)
        let failed = try row("failed.png", text: .failed, takenAt: 2_000)
        try await ReadExistingText(index: index).start()
        index = nil  // quit

        index = try ScreenshotIndex(fileURL: file)
        XCTAssertEqual(Set(try index.queuedExistingTextIDs()), [never.id, failed.id])
        XCTAssertEqual(try index.lookup(byPath: failed.path)?.textStatus, .pending)
        let recognizer = StubTextRecognizer([.success([line("Total")])])
        let runner = TextRecognitionRunner(index: index, recognizer: recognizer)
        // Read one, then stop the run from the reopened index: the other goes back as it was.
        recognizer.whileReading.set { await runner.stop() }
        await runner.drain()
        try await ReadExistingText(index: index).stop()

        XCTAssertEqual(try index.lookup(byPath: failed.path)?.textStatus, .done, "the newest was read")
        let neverAfter = try XCTUnwrap(index.lookup(byPath: never.path))
        XCTAssertNil(neverAfter.textStatus)
        XCTAssertNil(neverAfter.textError)
        XCTAssertEqual(try index.queuedExistingTextIDs(), [])
    }

    func testARelaunchContinuesTheRunWithItsCounts() async throws {
        let file = dir.url.appendingPathComponent("support/index.sqlite")
        let state = dir.url.appendingPathComponent("support/read-existing-text.json")
        index = try ScreenshotIndex(fileURL: file)
        try row("new.png", text: nil, takenAt: 3_000)
        try row("old.png", text: nil, takenAt: 1_000)
        try FileManager.default.removeItem(atPath: try row("gone.png", text: nil, takenAt: 2_000).path)
        var reading: ReadExistingText? = ReadExistingText(index: index, stateFile: state)
        let updates = try XCTUnwrap(reading).updates
        try await reading?.start()
        let recognizer = StubTextRecognizer([.success([line("Total")])])
        var runner: TextRecognitionRunner? = TextRecognitionRunner(index: index, recognizer: recognizer)
        // new.png is read, then the app quits: gone.png (missing) and old.png are still queued.
        recognizer.whileReading.set { [runner] in await runner?.stop() }
        await runner?.drain()
        _ = await collect(updates, until: { $0.left == 2 })
        reading = nil  // quit
        runner = nil
        index = nil

        index = try ScreenshotIndex(fileURL: file)
        let relaunched = ReadExistingText(index: index, stateFile: state)
        let afterRelaunch = relaunched.updates
        try await relaunched.resume()
        let resumed = await relaunched.progress
        XCTAssertEqual(resumed, ReadExistingTextProgress(phase: .reading, left: 2, read: 1, failed: 0))
        await TextRecognitionRunner(index: index, recognizer: StubTextRecognizer([.success([line("Total")])])).drain()
        let seen = await collect(afterRelaunch, until: { $0.phase != .reading })
        XCTAssertEqual(seen.last, ReadExistingTextProgress(phase: .finished, left: 0, read: 2, failed: 1))
    }

    func testResumeWithoutARunDoesNothing() async throws {
        try row("never.png", text: nil)
        let state = dir.url.appendingPathComponent("read-existing-text.json")
        try Data(#"{"read":5,"failed":1}"#.utf8).write(to: state)  // left by an earlier, finished run
        let reading = ReadExistingText(index: index, stateFile: state)

        try await reading.resume()

        let progress = await reading.progress
        XCTAssertNil(progress)
        XCTAssertNil(try index.lookup(byPath: dir.url.appendingPathComponent("never.png").path)?.textStatus)
        try await reading.start()
        let started = await reading.progress
        XCTAssertEqual(started, ReadExistingTextProgress(phase: .reading, left: 1, read: 0, failed: 0),
                       "a new run counts from zero")
    }

    // MARK: Stop

    func testStopPutsUnreadRowsBackAsTheyWereAndLeavesNewScreenshotsQueued() async throws {
        let never = try row("never.png", text: nil, takenAt: 1_000)
        let failed = try row("failed.png", text: .failed, takenAt: 2_000)
        let readFirst = try row("read.png", text: nil, takenAt: 3_000)
        let reading = ReadExistingText(index: index)
        try await reading.start()
        // A new screenshot analysed during the run: the processor queues it (a fresh entry, `pending`).
        let newScreenshot = try row("new.png", text: .pending, takenAt: 5_000)
        try index.setRecognizedText(.text("Order #A-20417"), recognizedBy: StubTextRecognizer.id, id: readFirst.id,
                                    ifContentHash: readFirst.contentHash, ifPath: readFirst.path)

        try await reading.stop()

        let neverAfter = try XCTUnwrap(index.lookup(byPath: never.path))
        XCTAssertNil(neverAfter.textStatus, "back to never requested")
        XCTAssertNil(neverAfter.textError)
        XCTAssertNil(neverAfter.textRecognizedBy)
        let failedAfter = try XCTUnwrap(index.lookup(byPath: failed.path))
        XCTAssertEqual(failedAfter.textStatus, .failed)
        XCTAssertEqual(failedAfter.textError, failed.textError, "the old reason is back")
        XCTAssertEqual(failedAfter.textRecognizedBy, failed.textRecognizedBy)
        XCTAssertNil(failedAfter.textStatusBeforeRun)
        XCTAssertNil(neverAfter.textStatusBeforeRun)
        XCTAssertEqual(try index.lookup(byPath: readFirst.path)?.recognizedText, "Order #A-20417", "a read row keeps its text")
        XCTAssertEqual(try index.lookup(byPath: newScreenshot.path)?.textStatus, .pending, "new screenshots stay queued")
        XCTAssertEqual(try index.existingTextToReadCount(), 2, "the menu offers them again")
    }

    func testStopDuringAReadPutsThatRowBackAndDropsItsLateResult() async throws {
        let failed = try row("failed.png", text: .failed)
        let reading = ReadExistingText(index: index)
        try await reading.start()
        let recognizer = StubTextRecognizer([.success([line("Total")])])
        recognizer.whileReading.set { try? await reading.stop() }  // the user stops while Vision reads it

        await TextRecognitionRunner(index: index, recognizer: recognizer).drain()

        let after = try XCTUnwrap(index.lookup(byPath: failed.path))
        XCTAssertEqual(recognizer.reads.get.count, 1)
        XCTAssertEqual(after.textStatus, .failed)
        XCTAssertEqual(after.textError, failed.textError)
        XCTAssertNil(after.recognizedText)
    }

    // MARK: Rows the user asks for during a run (index)

    /// `requestText` on a row the run queued keeps it `pending` and clears its run column, so neither Stop nor a
    /// relaunch's `resume()` treats it as the run's.
    func testRequestTextTakesARunRowOutOfTheRun() async throws {
        let failed = try row("failed.png", text: .failed)
        try await ReadExistingText(index: index).start()
        let changes = index.changes()

        XCTAssertTrue(try index.requestText(id: failed.id))

        let after = try XCTUnwrap(index.lookup(byPath: failed.path))
        XCTAssertEqual(after.textStatus, .pending)
        XCTAssertNil(after.textStatusBeforeRun)
        XCTAssertEqual(after.textError, failed.textError, "the reason stays until the read writes over it")
        XCTAssertEqual(try index.queuedExistingTextIDs(), [])
        var iterator = changes.makeAsyncIterator()
        let change = await iterator.next()
        XCTAssertEqual(change, IndexChange(.updated, id: failed.id, path: failed.path), "the run hears it")
        XCTAssertTrue(try index.requestText(id: failed.id), "asked again: still pending")
        XCTAssertEqual(try index.unqueueExistingText(), [])
    }

    // MARK: Rows the user asks for during a run (ticket 07 meets ticket 08; PR #37 review blocker)

    /// "Read text" from search (`readNow`) on a row the run queued takes it out of the run: Stop leaves it `pending`,
    /// and the runner reads it.
    func testARowAskedForDuringTheRunStaysQueuedOnStopAndIsRead() async throws {
        let asked = try row("asked.png", text: nil, takenAt: 1_000)
        let other = try row("other.png", text: .failed, takenAt: 2_000)
        let reading = ReadExistingText(index: index)
        let updates = reading.updates
        try await reading.start()
        let recognizer = StubTextRecognizer([.success([line("Receipt 2024")])])
        let runner = TextRecognitionRunner(index: index, recognizer: recognizer)

        let queued = try await runner.readNow(id: asked.id)
        XCTAssertTrue(queued)
        let left = await collect(updates, until: { $0.left == 1 })
        XCTAssertEqual(left.last?.left, 1, "the asked-for row is no longer this run's")
        try await reading.stop()

        XCTAssertEqual(try index.lookup(byPath: asked.path)?.textStatus, .pending, "Stop leaves a row the user asked for")
        XCTAssertEqual(try index.lookup(byPath: other.path)?.textStatus, .failed, "the run's other row is put back")
        await runner.drain()
        XCTAssertEqual(recognizer.reads.get.map(\.lastPathComponent), ["asked.png"])
        XCTAssertEqual(try index.lookup(byPath: asked.path)?.recognizedText, "Receipt 2024")
    }

    /// ⇧⌘C on a row the run queued (`.wait`) reads it now (story 36), as the app does; Stop then leaves it, and the
    /// waiting copy happens when the text arrives. Before the fix, Stop put the row back to never read and the copy
    /// waited for a read that never came.
    func testCopyTextWaitingOnARunRowSurvivesStopAndCopies() async throws {
        let shown = try row("shown.png", text: nil) { $0.title = "Receipt" }
        let reading = ReadExistingText(index: index)
        try await reading.start()
        var state = SearchWindowState()
        XCTAssertTrue(state.apply(try index.search(state.query), for: state.query))
        state.select(0)
        XCTAssertEqual(state.selected?.id, shown.id)
        let outcome = state.requestCopyText(pasteboardChangeCount: 41)
        XCTAssertEqual(outcome, .wait(id: shown.id))
        let runner = TextRecognitionRunner(index: index, recognizer: StubTextRecognizer([.success([line("Total 9.99")])]))
        guard case .wait(let id) = outcome else { return XCTFail("\(outcome)") }
        let marked = try await runner.readNow(id: id)  // what the app does for `.wait` (SearchResultActions)
        XCTAssertTrue(marked)

        try await reading.stop()
        XCTAssertTrue(state.apply(try index.search(state.query), for: state.query))
        XCTAssertEqual(state.resolveWaitingTextCopy(pasteboardChangeCount: 41), .waiting, "still being read")
        await runner.drain()
        XCTAssertTrue(state.apply(try index.search(state.query), for: state.query))
        XCTAssertEqual(state.resolveWaitingTextCopy(pasteboardChangeCount: 41), .perform(.copy("Total 9.99")))
    }

    /// The backstop: Stop returns the rows it put back, so the app drops a Copy Text still waiting for one of them
    /// (its read request had not reached the index yet, or failed).
    func testStopReturnsTheRowsItPutBack() async throws {
        let never = try row("never.png", text: nil, takenAt: 1_000)
        let failed = try row("failed.png", text: .failed, takenAt: 2_000)
        let asked = try row("asked.png", text: nil, takenAt: 3_000)
        let reading = ReadExistingText(index: index)
        try await reading.start()
        XCTAssertTrue(try index.requestText(id: asked.id))

        let restored = try await reading.stop()

        XCTAssertEqual(Set(restored), [never.id, failed.id])
        var state = SearchWindowState()
        XCTAssertTrue(state.apply(try index.search(state.query), for: state.query))
        let position = try XCTUnwrap(state.items.firstIndex { $0.id == never.id })
        state.select(position)
        XCTAssertEqual(state.requestCopyText(pasteboardChangeCount: 41), .readFirst(id: never.id))
        for id in restored { state.cancelWaitingTextCopy(id: id) }
        XCTAssertNil(state.waitingTextCopy)
    }

    func testARunWhoseRowsAllLeftItFinishesWithNothingCounted() async throws {
        let asked = try row("asked.png", text: nil)
        let reading = ReadExistingText(index: index)
        let updates = reading.updates
        try await reading.start()

        XCTAssertTrue(try index.requestText(id: asked.id))

        let seen = await collect(updates, until: { $0.phase != .reading })
        XCTAssertEqual(seen.last, ReadExistingTextProgress(phase: .finished, left: 0, read: 0, failed: 0))
        XCTAssertEqual(seen.last.flatMap(MenuText.readExistingTextResult), "Finished reading text.")
    }

    // MARK: Counts file

    /// The counts file never keeps an ended run's counts (a new run also writes zeros before it queues, so a crash
    /// between queueing and the first update resumes from zero).
    func testAnEndedRunLeavesZeroCounts() async throws {
        let state = dir.url.appendingPathComponent("read-existing-text.json")
        try row("a.png", text: nil, takenAt: 2_000)
        try row("b.png", text: nil, takenAt: 1_000)
        let reading = ReadExistingText(index: index, stateFile: state)
        let updates = reading.updates
        try await reading.start()
        await TextRecognitionRunner(index: index, recognizer: StubTextRecognizer([.success([line("Total")])])).drain()
        let seen = await collect(updates, until: { $0.phase != .reading })
        XCTAssertEqual(seen.last?.read, 2)

        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: state)) as? [String: Int]
        XCTAssertEqual(saved, ["read": 0, "failed": 0])
    }

    func testARowAnalysedAgainDuringTheRunStaysQueuedOnStop() async throws {
        let reanalysed = try row("again.png", text: nil)
        let reading = ReadExistingText(index: index)
        try await reading.start()
        // Its file changed: the processor saves a fresh entry, `pending` again, for the new content.
        try row("again.png", text: .pending) { $0.contentHash = "new content" }

        try await reading.stop()

        XCTAssertEqual(try index.lookup(byPath: reanalysed.path)?.textStatus, .pending)
    }
}

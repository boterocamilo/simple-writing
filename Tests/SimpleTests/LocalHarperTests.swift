#if canImport(HarperKit)
import Foundation
import Testing
import SimpleCore
@testable import Simple

/// harper-core in process (LocalHarper): the Mac app's default checker. One engine is shared by the suite, because
/// building and warming one takes most of a second and ~100 MB.
@Suite(.serialized) struct LocalHarperTests {
    static let support = FileManager.default.temporaryDirectory.appendingPathComponent("simple-local-harper-\(UUID().uuidString)", isDirectory: true)
    static let engine: LocalHarper = {
        let engine = LocalHarper(support: support, dialect: .american)
        _ = engine.start(timeout: 30)
        return engine
    }()

    private func pass(_ text: String) throws -> (suggestions: [WritingSuggestion], complete: Bool) {
        try #require(Self.engine.lintPass(text, deadline: Date(timeIntervalSinceNow: 10), waitForLock: true))
    }

    @Test func startsAndIsTheDefaultBackend() {
        #expect(Self.engine.isRunning)
        #expect(Harper.isLinked)
        if ProcessInfo.processInfo.environment["SIMPLE_ENGINE"] == nil {
            #expect(HarperEngine.selection.backend == .harper)
            #expect(Harper.shared is LocalHarper)
        }
    }

    @Test func findsSpellingWithTheSidecarsShape() throws {
        let text = "I wanted to recieve your feedback."
        let found = try pass(text).suggestions
        let spelling = try #require(found.first { $0.original == "recieve" })
        #expect(spelling.isSpelling)
        #expect(spelling.title == "Spell Check (Harper)")
        #expect(spelling.replacement == "receive")
        #expect(spelling.kind == .correctness)
        #expect((text as NSString).substring(with: spelling.range) == "recieve")
        #expect(!spelling.explanation.contains("`"))
    }

    @Test func shortTyposGetTheCommonWord() throws {
        let found = try pass("Can wi meet on Thursday?").suggestions
        #expect(found.first { $0.original == "wi" }?.replacement == "we")
    }

    @Test func rangesStayRightAfterEmojiAndAcrossChunks() throws {
        // Astral characters count two UTF-16 units; NSRange is UTF-16.
        let lead = "👋🏽 Hi team 🎉\n"
        let filler = String(repeating: "This line is fine and has no mistakes in it at all.\n", count: 30) + "\n"
        let text = lead + filler + "We should recieve it tomorow."
        let found = try pass(text).suggestions
        for word in ["recieve", "tomorow"] {
            let hit = try #require(found.first { $0.original == word })
            #expect((text as NSString).substring(with: hit.range) == word)
        }
        #expect(HarperEngine.chunks(of: text as NSString).count > 1)
    }

    @Test func aKeystrokeOnlyRelintsItsChunk() throws {
        let paragraphs = (0..<6).map { "Paragraph \($0) has a mistake: we was there and it were fine. " + String(repeating: "Plain words follow here. ", count: 40) }
        let text = paragraphs.joined(separator: "\n\n")
        _ = try pass(text)
        let before = Self.engine.cachedChunkCount
        let edited = text + "x"
        let result = try pass(edited)
        #expect(result.complete)
        // Only the last chunk changed, so exactly one new chunk entered the cache.
        #expect(Self.engine.cachedChunkCount == before + 1)
    }

    @Test func aBusyEngineTurnsTheMainThreadAwayAtOnce() throws {
        // `waitForLock: false` must never block: hold the lock with a long pass on another thread.
        let long = String(repeating: "Ths sentense has erors in evry line of it.\n", count: 400) + UUID().uuidString
        let started = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            started.signal()
            _ = Self.engine.lintPass(long, deadline: Date(timeIntervalSinceNow: 30), waitForLock: true)
            finished.signal()
        }
        started.wait()
        usleep(2_000)
        let clock = ContinuousClock()
        let elapsed = clock.measure { _ = Self.engine.lintPass("Another field.", deadline: Date(timeIntervalSinceNow: 1), waitForLock: false) }
        #expect(elapsed < .milliseconds(50))
        finished.wait()
    }

    @Test func aPassThatMissesItsDeadlineIsPartialAndCatchesUp() throws {
        let text = (0..<8).map { "Fresh chunk \($0) \(UUID().uuidString) with a typo: recieve. " + String(repeating: "More text here. ", count: 70) }.joined(separator: "\n\n")
        let partial = try #require(Self.engine.lintPass(text, deadline: Date(timeIntervalSinceNow: -1), waitForLock: true))
        #expect(!partial.complete)
        let caughtUp = Locked(false)
        let observer = NotificationCenter.default.addObserver(forName: HarperEngine.didCatchUp, object: Self.engine, queue: nil) { note in
            if (note.userInfo?[HarperEngine.caughtUpTextKey] as? String).map({ HarperEngine.same(text, $0) }) == true { caughtUp.set(true) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        Self.engine.catchUp(text)
        let deadline = Date(timeIntervalSinceNow: 20)
        while !caughtUp.get(), Date() < deadline { usleep(10_000) }
        #expect(caughtUp.get())
        let full = try pass(text)
        #expect(full.complete)
        #expect(full.suggestions.filter { $0.original == "recieve" }.count == 8)
    }

    @Test func addedWordsAreAcceptedAndSaved() throws {
        let word = "Zorblatt"
        #expect(try pass("Meet \(word) today.").suggestions.contains { $0.original == word })
        Self.engine.addToDictionary(word)
        #expect(!(try pass("Meet \(word) today.").suggestions.contains { $0.original == word }))
        let saved = try String(contentsOf: Self.support.appendingPathComponent("dictionary.txt"), encoding: .utf8)
        #expect(saved.split(separator: "\n").contains(Substring(word)))
        // A fresh engine reads the file back.
        #expect(LocalHarper(support: Self.support).userWordCountForTests == 1)
    }

    @Test func analyzeUsesHarperWithinTheMainThreadBudget() throws {
        let text = "Hello team,\n\nI wanted to recieve your feedback on the proposal. We utilize the new workflow.\n\nThank you"
        _ = MacWritingEngine.analyze(text, harper: Self.engine, budget: 5)
        let clock = ContinuousClock()
        var analysis: WritingAnalysis?
        let elapsed = clock.measure { analysis = MacWritingEngine.analyze(text + " ", harper: Self.engine, budget: MacWritingEngine.mainThreadBudget) }
        #expect(Self.engine.lastLintSucceeded)
        #expect(analysis?.suggestions.contains { $0.original == "recieve" && $0.title.hasSuffix("(Harper)") } == true)
        #expect(elapsed < .milliseconds(150))
    }

    /// Keystrokes in a ~1,000-character field, each a cache miss for its chunk. The budget in docs/PLAN.md is engine
    /// ≤ 15 ms of the 50 ms keystroke-to-underline target. Alone this runs p50 ~13 ms / p95 ~16–19 ms (M3, debug);
    /// inside the full parallel suite the spell service and CPU are shared and single samples spike past 100 ms. So the
    /// strict tail gate runs in benchmark runs (`SIMPLE_BENCH=1 swift test --filter keystrokeLatency`), and every run
    /// gates the median, which contention barely moves.
    @Test func keystrokeLatency() throws {
        var text = String(repeating: "We was going to the meeting but their was a problem with the agenda. ", count: 14)
        _ = try pass(text)
        let clock = ContinuousClock()
        var times: [Double] = []
        for index in 0..<40 {
            text += index % 5 == 4 ? " " : "k"
            let elapsed = clock.measure { _ = MacWritingEngine.analyze(text, harper: Self.engine, budget: MacWritingEngine.mainThreadBudget) }
            times.append(Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1_000)
        }
        times.sort()
        let p50 = times[times.count / 2], p95 = times[Int(Double(times.count - 1) * 0.95)]
        print("local_harper_keystroke chars=\((text as NSString).length) analyze_p50_ms=\(String(format: "%.1f", p50)) analyze_p95_ms=\(String(format: "%.1f", p95))")
        // Alone (SIMPLE_BENCH=1, as CI and scripts/bench-compare.sh run it) the budget is strict. Inside the full
        // parallel test run other suites compete for the CPU, so only a gross regression fails there.
        if ProcessInfo.processInfo.environment["SIMPLE_BENCH"] == "1" {
            #expect(p50 < 50, "the typical keystroke is over budget")
            #expect(p95 < 100)
        } else {
            #expect(p50 < 150, "the typical keystroke is far over budget even on a busy machine")
        }
    }
}

#endif

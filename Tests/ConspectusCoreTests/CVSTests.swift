import XCTest
@testable import ConspectusCore

/// Tests for CVS working-copy detection and the offline status (CVS.swift).
final class CVSTests: XCTestCase {
    /// Scratch area for the test; recreated per test, removed afterwards.
    private var tmp: String = ""

    override func setUpWithError() throws {
        tmp = NSTemporaryDirectory() + "conspectus-cvs-tests-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: tmp + "/CVS", withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(atPath: tmp)
    }

    private func markAsCheckout() throws {
        try ":ext:host:/cvsroot\n".write(toFile: tmp + "/CVS/Root", atomically: true, encoding: .utf8)
    }

    func testDirectoryWithRootMarkerIsItsOwnWorkingDir() throws {
        try markAsCheckout()
        XCTAssertEqual(cvsWorkingDir(for: tmp), tmp)
    }

    func testFileResolvesToItsParentCheckout() throws {
        try markAsCheckout()
        let file = tmp + "/paper.tex"
        try "x".write(toFile: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(cvsWorkingDir(for: file), tmp)
    }

    func testCVSDirWithoutRootIsNotACheckout() {
        XCTAssertNil(cvsWorkingDir(for: tmp), "a bare CVS/ folder without Root is not a checkout")
    }

    func testMissingPathIsNotACheckout() {
        XCTAssertNil(cvsWorkingDir(for: tmp + "/nope/deeper"))
    }

    // MARK: lazycvs arguments

    func testLazycvsArguments() {
        XCTAssertEqual(lazycvsArguments(item: "/r/wc/a.tex", followFIFO: nil, action: nil), ["/r/wc/a.tex"])
        XCTAssertEqual(lazycvsArguments(item: "/r/wc", followFIFO: "/tmp/f", action: nil),
                       ["-follow", "/tmp/f", "/r/wc"])
        // The item stays last: lazycvs reads the first non-flag argument as the path.
        XCTAssertEqual(lazycvsArguments(item: "/r/wc", followFIFO: "/tmp/f", action: .update),
                       ["-follow", "/tmp/f", "-action", "update", "/r/wc"])
        XCTAssertEqual(lazycvsArguments(item: "/r/wc", followFIFO: nil, action: .forceUpdate),
                       ["-action", "force-update", "/r/wc"])
    }

    // MARK: Entries parsing

    func testParsesFileAndDirLinesAndSkipsLoneD() {
        let f = parseCVSEntries("""
        /a.txt/1.4/Sun Feb 18 19:33:43 2024//
        /pic.png/1.1/Mon Mar  4 09:05:00 2024/-kb/
        D/sub////
        D
        """)
        XCTAssertEqual(f.entries["a.txt"], CVSEntry(name: "a.txt", isDir: false, revision: "1.4",
                                                    timestamp: "Sun Feb 18 19:33:43 2024"))
        XCTAssertEqual(f.entries["pic.png"]?.timestamp, "Mon Mar  4 09:05:00 2024")
        XCTAssertEqual(f.entries["sub"], CVSEntry(name: "sub", isDir: true))
        XCTAssertEqual(f.entries.count, 3)
        XCTAssertEqual(f.malformed, [])
    }

    func testEntriesLogAddsAndRemoves() {
        let f = parseCVSEntries("/a.txt/1.1/x//\n/b.txt/1.1/x//\n",
                                log: "A /c.txt/0/dummy timestamp//\nR /a.txt/1.1/x//\n")
        XCTAssertEqual(Set(f.entries.keys), ["b.txt", "c.txt"])
        XCTAssertEqual(f.entries["c.txt"]?.revision, "0")
    }

    func testMalformedLinesAreReportedNotGuessed() {
        let f = parseCVSEntries("garbage\n/a.txt/1.1/x//\n", log: "X /b.txt/1.1/x//\n")
        XCTAssertEqual(f.malformed, ["garbage", "X /b.txt/1.1/x//"])
        XCTAssertEqual(Set(f.entries.keys), ["a.txt"])
    }

    // MARK: Timestamp and per-file status

    /// 2024-03-04 09:05:00 UTC.
    private let march4 = Date(timeIntervalSince1970: 1_709_543_100)

    func testTimestampIsAsctimeUTCWithSpacePaddedDay() {
        XCTAssertEqual(cvsTimestamp(march4), "Mon Mar  4 09:05:00 2024")
        XCTAssertEqual(cvsTimestamp(march4.addingTimeInterval(0.9)), "Mon Mar  4 09:05:00 2024",
                       "sub-second mtime parts are dropped, as CVS stores whole seconds")
    }

    private func entry(rev: String = "1.1", ts: String) -> CVSEntry {
        CVSEntry(name: "f", isDir: false, revision: rev, timestamp: ts)
    }

    func testFileStatusFromRevisionAndTimestamp() {
        let ts = "Mon Mar  4 09:05:00 2024"
        let never: () -> Bool = { XCTFail("markers read without a conflicted merge"); return false }
        XCTAssertEqual(cvsFileStatus(entry(ts: ts), mtime: march4, hasConflictMarkers: never), .clean)
        XCTAssertEqual(cvsFileStatus(entry(ts: ts), mtime: march4 + 1, hasConflictMarkers: never), .modified)
        XCTAssertEqual(cvsFileStatus(entry(ts: "Result of merge"), mtime: march4, hasConflictMarkers: never),
                       .modified)
        XCTAssertEqual(cvsFileStatus(entry(rev: "0", ts: "Initial f"), mtime: march4, hasConflictMarkers: never),
                       .added)
        XCTAssertEqual(cvsFileStatus(entry(rev: "-1.3", ts: ts), mtime: march4, hasConflictMarkers: never),
                       .removed)
    }

    func testConflictedMergeStaysConflictWhileMarkersRemain() {
        let e = entry(ts: "Result of merge+Mon Mar  4 09:05:00 2024")
        XCTAssertEqual(cvsFileStatus(e, mtime: march4, hasConflictMarkers: { false }), .conflict,
                       "untouched since the merge")
        XCTAssertEqual(cvsFileStatus(e, mtime: march4 + 60, hasConflictMarkers: { true }), .conflict)
        XCTAssertEqual(cvsFileStatus(e, mtime: march4 + 60, hasConflictMarkers: { false }), .modified)
    }

    func testConflictMarkerDetection() {
        XCTAssertTrue(containsConflictMarkers("a\n<<<<<<< f.txt\nx\n=======\ny\n>>>>>>> 1.2\n"))
        XCTAssertTrue(containsConflictMarkers("a\n=======\nb"))
        XCTAssertFalse(containsConflictMarkers("Title\n======= \n"), "setext underline with trailing space")
        XCTAssertFalse(containsConflictMarkers("a <<<<<<< b\n"), "only at line start")
    }

    // MARK: Ignore patterns

    func testIgnoreListOrderAndBangReset() {
        XCTAssertEqual(cvsIgnorePatterns(home: nil, env: nil, dir: nil), cvsDefaultIgnore)
        XCTAssertEqual(cvsIgnorePatterns(home: "*.log\n", env: "*.aux  *.bbl", dir: "out"),
                       cvsDefaultIgnore + ["*.log", "*.aux", "*.bbl", "out"])
        XCTAssertEqual(cvsIgnorePatterns(home: "*.log", env: nil, dir: "! *.pdf"), ["*.pdf"])
    }

    func testIgnoreMatchesGlobs() {
        XCTAssertTrue(cvsIgnored("x.o", patterns: cvsDefaultIgnore))
        XCTAssertTrue(cvsIgnored("._paper.tex", patterns: cvsDefaultIgnore))
        XCTAssertTrue(cvsIgnored("CVS", patterns: cvsDefaultIgnore))
        XCTAssertFalse(cvsIgnored("paper.tex", patterns: cvsDefaultIgnore))
    }

    // MARK: Directory statuses

    func testStatusesClassifyEveryEntryOnDisk() {
        let ts = "Mon Mar  4 09:05:00 2024"
        let entries = parseCVSEntries("/a.tex/1.1/\(ts)//\n/b.tex/1.1/\(ts)//\n/gone.tex/1.1/\(ts)//\nD/sub////\n")
        let disk = [DirEntry(name: "a.tex", isDir: false, modified: march4),
                    DirEntry(name: "b.tex", isDir: false, modified: march4 + 5),
                    DirEntry(name: "sub", isDir: true),
                    DirEntry(name: "old", isDir: true),
                    DirEntry(name: "new", isDir: true),
                    DirEntry(name: "notes.md", isDir: false, modified: march4),
                    DirEntry(name: "x.o", isDir: false, modified: march4)]
        let st = cvsStatuses(entries: entries, onDisk: disk, checkedOutSubdirs: ["old"],
                             ignore: cvsDefaultIgnore, hasConflictMarkers: { _ in false })
        XCTAssertEqual(st, ["a.tex": .clean, "b.tex": .modified, "sub": .clean, "old": .clean,
                            "new": .unknown, "notes.md": .unknown, "x.o": .ignored],
                       "gone.tex has no file, so nothing lists it")
    }

    func testReadStatusesNilOutsideACheckout() {
        XCTAssertNil(readCVSStatuses(in: tmp), "a CVS/ folder without Entries is no checkout")
    }

    func testReadStatusesFromDisk() throws {
        let file = tmp + "/a.tex"
        try "x".write(toFile: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: march4], ofItemAtPath: file)
        try "y".write(toFile: tmp + "/b.tex", atomically: true, encoding: .utf8)
        try "*.tex\n".write(toFile: tmp + "/.cvsignore", atomically: true, encoding: .utf8)
        try "/a.tex/1.1/Mon Mar  4 09:05:00 2024//\n/.cvsignore/1.1/x//\nbad\n"
            .write(toFile: tmp + "/CVS/Entries", atomically: true, encoding: .utf8)
        let read = try XCTUnwrap(readCVSStatuses(in: tmp))
        XCTAssertEqual(read.statuses["a.tex"], .clean)
        XCTAssertEqual(read.statuses["b.tex"], .ignored, "the directory's .cvsignore applies")
        XCTAssertEqual(read.statuses[".cvsignore"], .modified, "hidden files are included")
        XCTAssertEqual(read.statuses["CVS"], .ignored)
        XCTAssertEqual(read.malformed, ["bad"])
    }

    func testReadStatusesThroughASymlinkToTheCheckout() throws {
        try "x".write(toFile: tmp + "/a.tex", atomically: true, encoding: .utf8)
        try "/a.tex/1.1/Mon Mar  4 09:05:00 2024//\n"
            .write(toFile: tmp + "/CVS/Entries", atomically: true, encoding: .utf8)
        let link = NSTemporaryDirectory() + "conspectus-cvs-link-" + UUID().uuidString
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: tmp)
        defer { try? FileManager.default.removeItem(atPath: link) }
        let read = try XCTUnwrap(readCVSStatuses(in: link), "a symlink to a checkout is that checkout")
        XCTAssertEqual(read.statuses["a.tex"], .modified, "the directory behind the link is enumerated")
    }

    // MARK: Server side

    func testDryRunParserTakesOnlyUpdateAndPatchLines() {
        let out = "M a.txt\nU c.txt\nP sub dir.tex\nC b.txt\n? new\nA n.txt\nU\n"
        XCTAssertEqual(parseCVSDryRun(out), ["c.txt", "sub dir.tex"])
        XCTAssertEqual(parseCVSDryRun(""), [])
    }

    func testRemoteResultRoundTripsAndRejectsDamage() {
        let r = CVSRemoteResult(checked: march4, needsUpdate: ["b.tex", "a.tex"])
        XCTAssertEqual(r.serialized(), "checked\t1709543100\nneeds-update\ta.tex\nneeds-update\tb.tex\n")
        XCTAssertEqual(CVSRemoteResult.parse(r.serialized()), r)
        let e = CVSRemoteResult(checked: march4, needsUpdate: [], error: "ssh: connect timed out")
        XCTAssertEqual(CVSRemoteResult.parse(e.serialized()), e)
        XCTAssertNil(CVSRemoteResult.parse(""), "no checked line")
        XCTAssertNil(CVSRemoteResult.parse("needs-update\tx\n"), "checked line missing")
        XCTAssertNil(CVSRemoteResult.parse("checked\t1\nbogus\ty\n"), "unknown field")
        XCTAssertNil(CVSRemoteResult.parse("checked\tsoon\n"), "bad timestamp")
    }

    func testRemoteFreshnessUsesShortTTLForErrors() {
        let ok = CVSRemoteResult(checked: march4, needsUpdate: [])
        let bad = CVSRemoteResult(checked: march4, needsUpdate: [], error: "x")
        XCTAssertTrue(ok.isFresh(now: march4 + 299, ttl: 300, errorTTL: 60))
        XCTAssertFalse(ok.isFresh(now: march4 + 300, ttl: 300, errorTTL: 60))
        XCTAssertTrue(bad.isFresh(now: march4 + 59, ttl: 300, errorTTL: 60))
        XCTAssertFalse(bad.isFresh(now: march4 + 60, ttl: 300, errorTTL: 60))
    }

    func testRemoteCacheRoundTripIsKeyedByDirectory() throws {
        let cache = tmp + "/cache"
        let r = CVSRemoteResult(checked: march4, needsUpdate: ["a.tex"])
        try writeCVSRemoteCache(r, for: "/some/dir", cacheDir: cache)
        XCTAssertEqual(readCVSRemoteCache(for: "/some/dir", cacheDir: cache), r)
        XCTAssertNil(readCVSRemoteCache(for: "/other/dir", cacheDir: cache))
        XCTAssertNotEqual(cvsRemoteCachePath(for: "/a", cacheDir: cache), cvsRemoteCachePath(for: "/b", cacheDir: cache))
        // A file under the right name but for another path (hash collision,
        // or a hand-edited file) is treated as absent.
        try ("dir\t/not/this\n" + r.serialized()).write(toFile: cvsRemoteCachePath(for: "/some/dir", cacheDir: cache),
                                                        atomically: true, encoding: .utf8)
        XCTAssertNil(readCVSRemoteCache(for: "/some/dir", cacheDir: cache))
    }

    func testRemoteCheckIsSupersededByALaterEntriesWrite() {
        XCTAssertFalse(cvsRemoteCheckIsSuperseded(checked: march4, entriesModified: nil))
        XCTAssertFalse(cvsRemoteCheckIsSuperseded(checked: march4, entriesModified: march4 - 1))
        XCTAssertFalse(cvsRemoteCheckIsSuperseded(checked: march4, entriesModified: march4))
        XCTAssertTrue(cvsRemoteCheckIsSuperseded(checked: march4, entriesModified: march4 + 1))
        // The cache keeps whole seconds: a rewrite later in the check's own
        // second counts as later.
        XCTAssertTrue(cvsRemoteCheckIsSuperseded(checked: march4, entriesModified: march4 + 0.4))
    }

    func testRemoteCacheIsDroppedOnceEntriesChangeAfterTheCheck() throws {
        let cache = tmp + "/cache", dir = tmp + "/checkout", fm = FileManager.default
        try fm.createDirectory(atPath: dir + "/CVS", withIntermediateDirectories: true)
        try "/a.tex/1.4/Mon Mar  4 09:05:00 2024//\n".write(toFile: dir + "/CVS/Entries", atomically: true, encoding: .utf8)
        let r = CVSRemoteResult(checked: march4, needsUpdate: ["a.tex"])
        try writeCVSRemoteCache(r, for: dir, cacheDir: cache)

        // Entries older than the check: the answer stands.
        try fm.setAttributes([.modificationDate: march4 - 60], ofItemAtPath: dir + "/CVS/Entries")
        XCTAssertEqual(cvsEntriesModified(in: dir), march4 - 60)
        XCTAssertEqual(readCVSRemoteCache(for: dir, cacheDir: cache), r)

        // An update rewrote Entries after the check: no answer, ask again.
        try fm.setAttributes([.modificationDate: march4 + 60], ofItemAtPath: dir + "/CVS/Entries")
        XCTAssertNil(readCVSRemoteCache(for: dir, cacheDir: cache))

        // Pending changes in Entries.Log count the same way.
        try fm.setAttributes([.modificationDate: march4 - 60], ofItemAtPath: dir + "/CVS/Entries")
        try "A /b.tex/1.1/Mon Mar  4 09:06:00 2024//\n".write(toFile: dir + "/CVS/Entries.Log", atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: march4 + 60], ofItemAtPath: dir + "/CVS/Entries.Log")
        XCTAssertEqual(cvsEntriesModified(in: dir), march4 + 60)
        XCTAssertNil(readCVSRemoteCache(for: dir, cacheDir: cache))

        XCTAssertNil(cvsEntriesModified(in: tmp + "/no-checkout"))
    }

    // MARK: The preview's line

    private func line(_ local: CVSFileStatus, remote: CVSRemoteResult?, enabled: Bool = true,
                      revision: String? = "1.4") -> VCSFileLine {
        cvsFileLine(CVSFileState(name: "paper.tex", revision: revision, local: local, remote: remote,
                                 remoteEnabled: enabled), now: march4 + 3600, timeZone: TimeZone(identifier: "UTC")!)
    }

    func testLineSaysCurrentOnlyWithAGoodServerCheck() {
        let ok = CVSRemoteResult(checked: march4, needsUpdate: [])
        XCTAssertEqual(line(.clean, remote: ok),
                       VCSFileLine(head: "paper.tex  1.4", verdict: "current (checked today 09:05)", status: .clean))
        XCTAssertEqual(line(.clean, remote: nil).verdict, "unchanged locally; server not checked yet")
        XCTAssertEqual(line(.clean, remote: nil, enabled: false).verdict,
                       "unchanged locally; server not asked (CONSPECTUS_CVS_REMOTE=off)")
        let bad = CVSRemoteResult(checked: march4, needsUpdate: [], error: "ssh: timed out")
        XCTAssertEqual(line(.clean, remote: bad).verdict,
                       "unchanged locally; server check failed (checked today 09:05: ssh: timed out)")
    }

    func testLineLocalStateOutranksServer() {
        let ok = CVSRemoteResult(checked: march4, needsUpdate: ["paper.tex"])
        XCTAssertEqual(line(.needsUpdate, remote: ok).verdict, "newer on the server (checked today 09:05)")
        XCTAssertEqual(line(.modified, remote: CVSRemoteResult(checked: march4, needsUpdate: [])).verdict,
                       "modified locally, not committed · server has nothing newer (checked today 09:05)")
        XCTAssertEqual(line(.modified, remote: nil).verdict, "modified locally, not committed")
        XCTAssertEqual(line(.conflict, remote: ok).status, .conflict)
        XCTAssertEqual(line(.unknown, remote: ok, revision: nil),
                       VCSFileLine(head: "paper.tex", verdict: "not in CVS", status: .unknown))
        XCTAssertEqual(line(.added, remote: nil, revision: "0").head, "paper.tex  0")
    }
}

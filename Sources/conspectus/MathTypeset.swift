import Cocoa
import Quartz
import ConspectusCore

// Typeset formulas for the rendered markdown view. All formulas a note
// still lacks go through ONE `pdflatex` run (ConspectusCore.mathDocument:
// one tight page per formula); each page is kept as its own small PDF, on
// disk and in memory, under a name made from everything that decides its
// look (`mathCacheKey`). The renderer draws that PDF as an image on the
// text's baseline. `pdflatex` is optional, like `bat`: without it formulas
// stay source.

/// Formula typesetting on/off (CONSPECTUS_MD_MATH, default on). Off, `$…$`
/// in a rendered note is ordinary text and no TeX ever runs.
let markdownMathEnabled = boolEnv("CONSPECTUS_MD_MATH", default: true)

/// Where typeset formulas are kept between runs.
let mathCacheDir = (cacheDir as NSString).appendingPathComponent("math")

/// Longest wait for one `pdflatex` run. A run takes about a third of a
/// second whether it sets 5 formulas or 40 (measured with TeX Live 2024 on
/// the author's machine); the limit is for a formula that sends TeX into a
/// loop, which must not hold a render thread for good.
private let mathRunTimeout: TimeInterval = 15

/// Cached formulas not used for this long are removed at startup. A note
/// being written leaves one entry per saved state of each formula; a
/// formula still in use is set again in a third of a second.
private let mathCacheMaxAge: TimeInterval = 60 * 24 * 3600

/// A formula as TeX set it: a one-page PDF and its extent above (`height`)
/// and below (`depth`) the baseline and its `width`, in PDF points at
/// `mathDocumentFontSize`. Or TeX's reason for not setting it: `pdf` nil,
/// `error` set — cached as well, so a broken formula is not sent to TeX
/// again on every save of the note.
struct TypesetFormula: Codable {
    let pdf: Data?
    let height: Double
    let depth: Double
    let width: Double
    let error: String?

    static func failed(_ why: String) -> TypesetFormula {
        TypesetFormula(pdf: nil, height: 0, depth: 0, width: 0, error: why)
    }
}

/// Why a `pdflatex` run delivered nothing at all.
private enum MathRunFailure: Error {
    /// The program could not be started, or its working directory not set
    /// up — nothing about the formulas, so nothing is cached.
    case unavailable(String)
    /// The run did not finish in `mathRunTimeout`.
    case timedOut
}

/// Used from the main thread (lookup of `pdflatex`), the preview's render
/// queue and the print path at once. `@unchecked Sendable`: every mutable
/// field below is read and written under `lock` only.
final class MathTypesetter: @unchecked Sendable {
    private let directory: String
    private let lock = NSLock()
    private var memory: [String: TypesetFormula] = [:]
    private var pdflatexPath: String?
    private var warnedUnavailable = false

    /// Side effects: none; the cache directory is created on first write.
    init(directory: String) {
        self.directory = directory
    }

    /// The `pdflatex` to run: an absolute path, or a bare name to be found
    /// on PATH. nil until the app has resolved it — until then only cached
    /// formulas are available. Thread-safe.
    var pdflatex: String? {
        get { lock.lock(); defer { lock.unlock() }; return pdflatexPath }
        set { lock.lock(); pdflatexPath = newValue; lock.unlock() }
    }

    /// The typeset `formula` in text colour `colorHex` if it is cached, in
    /// memory or on disk; nil if it has not been set yet. Thread-safe.
    /// Side effects: may read one cache file.
    func cached(_ formula: MathFormula, colorHex: String) -> TypesetFormula? {
        let key = mathCacheKey(formula, colorHex: colorHex)
        lock.lock()
        let inMemory = memory[key]
        lock.unlock()
        if let inMemory = inMemory { return inMemory }
        // Deliberate `try?`: no file is the normal case (not set yet), and an
        // unreadable one is treated the same — the formula is set again.
        guard let data = FileManager.default.contents(atPath: cachePath(key)),
              let stored = try? PropertyListDecoder().decode(TypesetFormula.self, from: data) else { return nil }
        lock.lock()
        memory[key] = stored
        lock.unlock()
        return stored
    }

    /// Set every formula of `formulas` that is not cached yet and cache the
    /// results, failures included. Blocking — call off the main thread.
    /// 1. All uncached formulas go through one run.
    /// 2. If that run held more than one formula, each one that failed or
    ///    got no page is run again alone: one broken formula can spoil the
    ///    ones after it, and only alone is its verdict its own.
    /// 3. What still has no page is cached as failed with TeX's message.
    /// Ends early, caching nothing: silently while `pdflatex` is not known
    /// (whoever looks it up warns when there is none; until the lookup has
    /// answered, "not found" would be a wrong claim), with one warning when
    /// it cannot be started.
    /// Side effects: runs `pdflatex` in a temporary directory; writes the
    /// cache.
    func typeset(_ formulas: [MathFormula], colorHex: String) {
        var seen = Set<MathFormula>()
        let missing = formulas.filter { seen.insert($0).inserted && cached($0, colorHex: colorHex) == nil }
        guard !missing.isEmpty else { return }
        guard let program = pdflatex else { return }
        do {
            var results = try runOrEmptyOnTimeout(missing, colorHex: colorHex, program: program)   // 1
            if missing.count > 1 {                                                                  // 2
                for formula in missing where results[formula]?.pdf == nil {
                    results[formula] = try runOrEmptyOnTimeout([formula], colorHex: colorHex, program: program)[formula]
                }
            }
            for formula in missing {                                                                // 3
                store(results[formula] ?? .failed("TeX produced no page for this formula (see `pdflatex` on it)"),
                      key: mathCacheKey(formula, colorHex: colorHex))
            }
        } catch MathRunFailure.unavailable(let why) {
            warnUnavailable(why)
        } catch {
            warn("conspectus: formula typesetting failed: \(error)")
        }
    }

    /// One run, with a timeout answered as "no formula got a page" — the
    /// caller's retry and its failure message take it from there.
    private func runOrEmptyOnTimeout(_ formulas: [MathFormula], colorHex: String,
                                     program: String) throws -> [MathFormula: TypesetFormula] {
        do {
            return try run(formulas, colorHex: colorHex, program: program)
        } catch MathRunFailure.timedOut {
            logEvent("math: pdflatex timed out on \(formulas.count) formula(s)")
            return [:]
        }
    }

    /// Run `pdflatex` once on `formulas` and return what it made of each:
    /// its page and size, or its error. A formula the log does not mention
    /// is missing from the result. TeX's exit status is not consulted — it
    /// is non-zero whenever any formula has an error, while the other pages
    /// are fine; the log and the PDF are the answer.
    /// Side effects: creates and removes a temporary directory; spawns
    /// `pdflatex` (no shell escape).
    private func run(_ formulas: [MathFormula], colorHex: String,
                     program: String) throws -> [MathFormula: TypesetFormula] {
        let fm = FileManager.default
        let dir = (NSTemporaryDirectory() as NSString).appendingPathComponent("conspectus-math-\(UUID().uuidString)")
        do {
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try mathDocument(formulas, colorHex: colorHex)
                .write(toFile: (dir as NSString).appendingPathComponent("formulas.tex"), atomically: false, encoding: .utf8)
        } catch {
            throw MathRunFailure.unavailable("cannot prepare \(dir): \(error.localizedDescription)")
        }
        defer {
            do { try fm.removeItem(atPath: dir) } catch {
                warn("conspectus: cannot remove \(dir): \(error.localizedDescription)")
            }
        }
        do {
            _ = try runCommand([program, "-no-shell-escape", "-interaction=nonstopmode", "formulas.tex"],
                               in: dir, timeout: mathRunTimeout)
        } catch CommandFailure.timedOut {
            throw MathRunFailure.timedOut
        } catch {
            throw MathRunFailure.unavailable("cannot run \(program): \(error)")
        }
        // `env` (which runCommand starts) exits 127 without a log when the
        // program is not there — told apart from a TeX failure by the log.
        guard let logData = fm.contents(atPath: (dir as NSString).appendingPathComponent("formulas.log")) else {
            throw MathRunFailure.unavailable("\(program) wrote no log")
        }
        let pages = PDFDocument(url: URL(fileURLWithPath: (dir as NSString).appendingPathComponent("formulas.pdf")))
        var results: [MathFormula: TypesetFormula] = [:]
        for snippet in parsePreviewLog(decodeText(logData)) where snippet.number >= 1 && snippet.number <= formulas.count {
            let formula = formulas[snippet.number - 1]
            if let error = snippet.error {
                results[formula] = .failed(error)
            } else if let page = pages?.page(at: snippet.page)?.dataRepresentation {
                results[formula] = TypesetFormula(pdf: page, height: snippet.height, depth: snippet.depth,
                                                  width: snippet.width, error: nil)
            }
        }
        logEvent("math: pdflatex set \(results.values.filter { $0.pdf != nil }.count) of \(formulas.count) formula(s)")
        return results
    }

    /// Keep `result` under `key`, in memory and on disk. A failed disk write
    /// warns and costs only the next session a new run.
    /// Side effects: creates the cache directory; writes one file (atomic).
    private func store(_ result: TypesetFormula, key: String) {
        lock.lock()
        memory[key] = result
        lock.unlock()
        do {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try encoder.encode(result).write(to: URL(fileURLWithPath: cachePath(key)), options: .atomic)
        } catch {
            warn("conspectus: cannot cache a typeset formula in \(directory): \(error.localizedDescription)")
        }
    }

    private func cachePath(_ key: String) -> String {
        (directory as NSString).appendingPathComponent(key + ".plist")
    }

    private func warnUnavailable(_ why: String) {
        lock.lock()
        let first = !warnedUnavailable
        warnedUnavailable = true
        lock.unlock()
        if first { warn("conspectus: formulas in markdown stay source — \(why) (it comes with a TeX distribution)") }
    }

    /// Remove cached formulas older than `mathCacheMaxAge`. Run once at
    /// startup, off the main thread.
    /// Side effects: deletes files in the cache directory.
    func pruneCache(now: Date = Date()) {
        let fm = FileManager.default
        // Deliberate `try?`: no directory yet means nothing to prune.
        guard let names = try? fm.contentsOfDirectory(atPath: directory) else { return }
        for name in names where name.hasSuffix(".plist") {
            let path = (directory as NSString).appendingPathComponent(name)
            guard let modified = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
                  now.timeIntervalSince(modified) > mathCacheMaxAge else { continue }
            do { try fm.removeItem(atPath: path) } catch {
                warn("conspectus: cannot remove old formula \(path): \(error.localizedDescription)")
            }
        }
    }
}

import Foundation
import ConspectusCore

// Everything that runs cvs or git: the server checks behind the `U` signs
// and the line above a file, their settings, and the one function per tool
// that answers from the cache or asks the server. The parsing and the cache
// format live in ConspectusCore (`CVS.swift`, `Git.swift`, `RemoteCache.swift`).

/// Server check of a checkout directory for the `U` signs: how long a result
/// is reused before the server is asked again (CONSPECTUS_CVS_REMOTE,
/// seconds, default 300; `off` never asks the server — the signs then stay
/// local). The dry run takes ~0.25 s over a kept-alive ssh connection, so a
/// short TTL is affordable; the TTL is what keeps a folder you hop in and
/// out of from being asked every time.
let cvsRemoteTTL: TimeInterval? = remoteTTL(env: "CONSPECTUS_CVS_REMOTE")
/// How long a failed server check — CVS or git — is reused before the
/// server is asked again: a minute, so a dropped VPN heals by itself.
let remoteErrorTTL: TimeInterval = 60
/// Longest wait for one `cvs -n -q update -l`: a server that does not
/// answer (VPN down, ssh asking for a password nobody can type) must not
/// block yazi's fetcher thread for good. Generous, because the first call
/// of a session also opens the ssh connection.
let cvsRemoteTimeout: TimeInterval = 20
let cvsRemoteCacheDir = (cacheDir as NSString).appendingPathComponent("cvs-remote")

/// The git twin: how long one `git fetch` of a repository answers the line
/// above its files (CONSPECTUS_GIT_REMOTE, seconds, default 300; `off`
/// never fetches). One fetch per repository, not per folder — the cache is
/// keyed by the repository root.
let gitRemoteTTL: TimeInterval? = remoteTTL(env: "CONSPECTUS_GIT_REMOTE")
let gitRemoteTimeout: TimeInterval = 20
let gitRemoteCacheDir = (cacheDir as NSString).appendingPathComponent("git-remote")
/// git with no way to wait for a human: no credential prompt
/// (GIT_TERMINAL_PROMPT), no ssh passphrase prompt (BatchMode) — a
/// repository that needs one fails fast and the line says so.
let gitBatchEnvironment = ["GIT_TERMINAL_PROMPT": "0", "GIT_SSH_COMMAND": "ssh -oBatchMode=yes"]

/// A server-check TTL from the environment: seconds, `off` for nil (never
/// ask), default 300; a bad value warns once and falls back to 300.
func remoteTTL(env name: String) -> TimeInterval? {
    let raw = ProcessInfo.processInfo.environment[name] ?? "300"
    if raw.lowercased() == "off" { return nil }
    guard let secs = Int(raw), secs >= 0 else {
        warn("conspectus: \(name) must be a non-negative integer (seconds) or off (got '\(raw)') — using 300")
        return 300
    }
    return TimeInterval(secs)
}

/// Run `cvs -n -q update -l` in `dir` and parse the `U`/`P` lines. Any
/// failure — no cvs, timeout, `[update aborted]`, non-zero exit without
/// output — becomes the result's `error`, never an exception: the fetcher
/// shows it. Exit 1 with output is cvs's "something would conflict", not a
/// failure. Side effects: spawns cvs, which talks to the CVS server.
func runCVSDryRun(in dir: String) -> CVSRemoteResult {
    let started = Date()
    let r: CommandResult
    do {
        r = try runCommand(["cvs", "-n", "-q", "update", "-l"], in: dir, timeout: cvsRemoteTimeout)
    } catch {
        return CVSRemoteResult(checked: started, needsUpdate: [], error: "cvs: \(error)")
    }
    if r.stderr.contains("aborted]") || (r.status != 0 && r.stdout.isEmpty) {
        return CVSRemoteResult(checked: started, needsUpdate: [], error: lastLine(of: r, tool: "cvs"))
    }
    return CVSRemoteResult(checked: started, needsUpdate: parseCVSDryRun(r.stdout))
}

/// Server check of a git repository at `root`: `git fetch`, then the
/// ahead/behind counts against the upstream branch and the files it has
/// newer content for (`git diff --name-only HEAD...@{u}`). Every failure —
/// no upstream, fetch refused, timeout — is the result's `error`, never an
/// exception. Side effects: spawns git, which talks to the remote.
func runGitRemoteCheck(in root: String) -> GitRemoteResult {
    let started = Date()
    func fail(_ why: String) -> GitRemoteResult {
        GitRemoteResult(checked: started, upstream: nil, ahead: 0, behind: 0, changed: [], error: why)
    }
    do {
        let up = try runCommand(["git", "rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"], in: root, timeout: 5)
        guard up.status == 0 else { return fail("no upstream branch") }
        let upstream = up.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let fetch = try runCommand(["git", "fetch", "--quiet"], in: root, timeout: gitRemoteTimeout,
                                   extraEnvironment: gitBatchEnvironment)
        guard fetch.status == 0 else { return fail(lastLine(of: fetch, tool: "git fetch")) }
        let counts = try runCommand(["git", "rev-list", "--left-right", "--count", "HEAD...@{u}"], in: root, timeout: 5)
        guard counts.status == 0, let ab = parseGitAheadBehind(counts.stdout) else {
            return fail(lastLine(of: counts, tool: "git rev-list"))
        }
        let diff = try runCommand(["git", "diff", "--name-only", "HEAD...@{u}"], in: root, timeout: 10)
        guard diff.status == 0 else { return fail(lastLine(of: diff, tool: "git diff")) }
        let changed = Set(diff.stdout.split(separator: "\n").map(String.init))
        return GitRemoteResult(checked: started, upstream: upstream, ahead: ab.ahead, behind: ab.behind, changed: changed)
    } catch {
        return fail("git: \(error)")
    }
}

/// What the working copy says about one file in a git repository: its
/// repo-relative path, porcelain status and last commit — the local half of
/// `GitFileState`. nil (with a warning) when git itself cannot run; a
/// non-zero status is answered as "unknown", the honest default. Side
/// effects: spawns git three times (short, local).
func readGitFileLocal(dir: String, name: String) -> (repoPath: String, local: CVSFileStatus, commit: GitCommitStamp?)? {
    do {
        let prefix = try runCommand(["git", "rev-parse", "--show-prefix"], in: dir, timeout: 5)
        guard prefix.status == 0 else { warn("conspectus: git rev-parse in \(dir): \(lastLine(of: prefix, tool: "git"))"); return nil }
        let repoPath = prefix.stdout.trimmingCharacters(in: .whitespacesAndNewlines) + name
        let status = try runCommand(["git", "status", "--porcelain=v1", "--ignored", "--", name], in: dir, timeout: 10)
        let local = status.status == 0 ? parseGitPorcelainStatus(status.stdout) : .unknown
        let log = try runCommand(["git", "log", "-1", "--format=%h%x09%ct", "--", name], in: dir, timeout: 10)
        return (repoPath, local, log.status == 0 ? GitCommitStamp.parse(log.stdout) : nil)
    } catch {
        warn("conspectus: git in \(dir): \(error)")
        return nil
    }
}

/// A directory's server check: from the cache while fresh, else from a
/// fresh `cvs -n -q update -l`, which is then cached. The one place that
/// decides between the two — the `--cvs-remote` command and the preview's
/// line both come here. Blocks while cvs runs — call off main. Side effects:
/// may spawn cvs and write the cache file (a write failure warns).
func cvsRemoteResult(for dir: String, ttl: TimeInterval) -> CVSRemoteResult {
    if let cached = readCVSRemoteCache(for: dir, cacheDir: cvsRemoteCacheDir),
       cached.isFresh(now: Date(), ttl: ttl, errorTTL: remoteErrorTTL) { return cached }
    let result = runCVSDryRun(in: dir)
    do {
        try writeCVSRemoteCache(result, for: dir, cacheDir: cvsRemoteCacheDir)
    } catch {
        warn("conspectus: cannot write \(cvsRemoteCacheDir): \(error.localizedDescription)")
    }
    return result
}

/// The git twin of `cvsRemoteResult`, keyed by the repository root. Side
/// effects: may spawn git (which talks to the remote) and write the cache.
func gitRemoteResult(for root: String, ttl: TimeInterval) -> GitRemoteResult {
    if let cached = readGitRemoteCache(for: root, cacheDir: gitRemoteCacheDir),
       cached.isFresh(now: Date(), ttl: ttl, errorTTL: remoteErrorTTL) { return cached }
    let result = runGitRemoteCheck(in: root)
    do {
        try writeGitRemoteCache(result, for: root, cacheDir: gitRemoteCacheDir)
    } catch {
        warn("conspectus: cannot write \(gitRemoteCacheDir): \(error.localizedDescription)")
    }
    return result
}

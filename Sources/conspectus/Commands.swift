import Foundation

// Running a command and collecting what it said: the one way the app waits
// for a child process. Three starts stay outside on purpose:
// `mountResponds` (no pipes — an `ls` hung in the kernel must not hold
// reader threads), `publishToYazi` (fire and forget, the exit is reported
// by a termination handler) and the shell SwiftTerm runs in the terminal.

/// What one finished command left behind.
struct CommandResult {
    let status: Int32
    let stdout: String
    /// Trimmed.
    let stderr: String
}

/// Why `runProcess` could not deliver a result: the process never started,
/// or it did not finish within the timeout (and was terminated).
enum CommandFailure: Error, CustomStringConvertible {
    case cannotRun(String)
    case timedOut(TimeInterval)

    var description: String {
        switch self {
        case .cannotRun(let why): return "cannot run: \(why)"
        case .timedOut(let secs): return "no answer within \(Int(secs)) s"
        }
    }
}

/// Run `executable` with `args` and wait for it: in `dir` (nil: ours), with
/// `environment` (nil: ours), `input` on stdin (nil: stdin closed — never a
/// prompt that waits). Both output pipes are drained while waiting, and the
/// input is written from another thread, so a chatty command cannot stall on
/// a full pipe. `timeout` nil waits as long as the command takes. A non-zero
/// exit is a result, not an error; the caller reads `status`. Blocks — call
/// off main. Side effects: spawns the process; terminates it on timeout.
func runProcess(_ executable: String, _ args: [String], in dir: String? = nil,
                environment: [String: String]? = nil, input: Data? = nil,
                timeout: TimeInterval?) throws -> CommandResult {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: executable)
    p.arguments = args
    if let dir = dir { p.currentDirectoryURL = URL(fileURLWithPath: dir, isDirectory: true) }
    if let environment = environment { p.environment = environment }
    let out = Pipe(), err = Pipe()
    p.standardOutput = out; p.standardError = err
    let inPipe = input == nil ? nil : Pipe()
    if let inPipe = inPipe { p.standardInput = inPipe } else { p.standardInput = FileHandle.nullDevice }
    do { try p.run() } catch { throw CommandFailure.cannotRun(error.localizedDescription) }
    if let inPipe = inPipe, let input = input { feed(input, to: inPipe.fileHandleForWriting, of: executable) }
    let done = DispatchGroup()
    done.enter()
    DispatchQueue.global().async { p.waitUntilExit(); done.leave() }
    let stdoutData = Locked(Data()), stderrData = Locked(Data())
    let readers = DispatchGroup()
    readers.enter(); DispatchQueue.global().async { stdoutData.value = out.fileHandleForReading.readDataToEndOfFile(); readers.leave() }
    readers.enter(); DispatchQueue.global().async { stderrData.value = err.fileHandleForReading.readDataToEndOfFile(); readers.leave() }
    if let timeout = timeout {
        if done.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            throw CommandFailure.timedOut(timeout)
        }
    } else {
        done.wait()
    }
    readers.wait()
    return CommandResult(status: p.terminationStatus,
                         stdout: String(decoding: stdoutData.value, as: UTF8.self),
                         stderr: String(decoding: stderrData.value, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
}

/// Write `input` to a child's stdin from another thread and close it.
/// F_SETNOSIGPIPE: a child that exits before reading everything makes the
/// write fail with EPIPE instead of SIGPIPE killing the app; the child's exit
/// status then decides, so the failed write is only logged. Side effects:
/// writes to and closes `writer`.
private func feed(_ input: Data, to writer: FileHandle, of executable: String) {
    _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
    DispatchQueue.global(qos: .userInitiated).async {
        do {
            try writer.write(contentsOf: input)
            try writer.close()
        } catch {
            logEvent("stdin write to \(executable) failed: \(error)")
        }
    }
}

/// `runProcess` through `/usr/bin/env`, so the tool is found on PATH (the
/// login shell's, when yazi or the launcher started us), in `dir`, with
/// `extraEnvironment` on top of ours. Side effects: as `runProcess`.
func runCommand(_ args: [String], in dir: String, timeout: TimeInterval,
                extraEnvironment: [String: String] = [:]) throws -> CommandResult {
    let env = extraEnvironment.isEmpty
        ? nil : ProcessInfo.processInfo.environment.merging(extraEnvironment) { $1 }
    return try runProcess("/usr/bin/env", args, in: dir, environment: env, timeout: timeout)
}

/// The last line of a command's stderr, or a generic exit note — the one
/// line a verdict has room for.
func lastLine(of r: CommandResult, tool: String) -> String {
    r.stderr.split(separator: "\n").last.map(String.init) ?? "\(tool) exit \(r.status)"
}

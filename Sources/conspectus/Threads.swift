import Foundation

// The two ways state crosses a thread boundary in this app, each with a
// type, so the compiler's data-race checks see what the comments used to
// promise. Everything else is either a value type (copied) or lives on the
// main thread (`Panel` and the views).

/// A value several threads read and write, behind a lock. Every access goes
/// through `value` or `withValue`, so no caller can forget the lock.
/// `@unchecked`: the compiler cannot see that the lock guards `stored`; this
/// type is the proof.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    /// A copy of the value (read), or a replacement of it (write).
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); defer { lock.unlock() }; stored = newValue }
    }

    /// Read and change the value in one step that no other thread can
    /// interleave with (`value += 1` through the property would be two).
    func withValue<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.lock(); defer { lock.unlock() }
        return body(&stored)
    }
}

/// An object built on one thread and handed to another exactly once — an
/// attributed string rendered off the main thread and shown on it, a font
/// read on main and used by the renderer. The builder must not touch it
/// after the handover; that is the caller's promise, which the compiler
/// cannot check (`@unchecked`).
struct Handover<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

import Foundation

/// True for the first caller only: one result per continuation, whichever of answer, error and deadline comes first.
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

/// A yes/no that any thread may set and read (once set it stays set).
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

/// Runs async work one item after another, in the order `enqueue` was called (an actor alone does not keep that order
/// across awaits): IR keys reach the bridge, and volume steps the TV, in the order they were pressed.
final class SerialQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var last: Task<Void, Never> = Task {}

    @discardableResult
    func enqueue<T>(_ work: @escaping () async throws -> T) -> Task<T, Error> {
        lock.lock()
        defer { lock.unlock() }
        let previous = last
        let task = Task { () async throws -> T in
            await previous.value
            return try await work()
        }
        last = Task { _ = try? await task.value }
        return task
    }
}

/// Fires once; `wait()` returns when it has (or at once if it already did).
final class OneShot: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    private var continuation: CheckedContinuation<Void, Never>?

    func wait() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            lock.lock()
            if fired { lock.unlock(); c.resume() } else { continuation = c; lock.unlock() }
        }
    }

    func fire() {
        lock.lock()
        fired = true
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume()
    }
}

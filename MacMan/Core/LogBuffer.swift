import Foundation
import Combine

/// Collects streamed log lines from a background process and publishes them to
/// SwiftUI on the main actor.
///
/// Tool output arrives line-by-line on a background pipe queue. Spawning a fresh
/// `Task { @MainActor }` per line gave no ordering guarantee and flooded the main
/// actor on chatty tools. `LogBuffer` funnels every line through one lock-protected
/// buffer (preserving order) and coalesces bursts into a single main-actor flush.
@MainActor
final class LogBuffer: ObservableObject {
    @Published private(set) var lines: [String] = []

    private let lock = NSLock()
    private nonisolated(unsafe) var pending: [String] = []
    private nonisolated(unsafe) var flushScheduled = false

    /// Safe to call from any thread.
    nonisolated func append(_ line: String) {
        let shouldSchedule: Bool = lock.withLock {
            pending.append(line)
            if flushScheduled { return false }
            flushScheduled = true
            return true
        }
        if shouldSchedule {
            Task { @MainActor in self.flush() }
        }
    }

    func clear() {
        lock.withLock {
            pending.removeAll()
            flushScheduled = false
        }
        lines.removeAll()
    }

    private func flush() {
        let batch: [String] = lock.withLock {
            flushScheduled = false
            let b = pending
            pending.removeAll()
            return b
        }
        if !batch.isEmpty { lines.append(contentsOf: batch) }
    }
}

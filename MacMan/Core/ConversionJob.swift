import Foundation
import Combine

enum JobStatus {
    case queued
    case running(progress: Double)
    case done
    case failed(String)

    var label: String {
        switch self {
        case .queued: return "Queued"
        case .running(let p): return p > 0 ? "\(Int(p * 100))%" : "Running…"
        case .done: return "Done"
        case .failed: return "Failed"
        }
    }

    var isFinished: Bool {
        switch self { case .done, .failed: return true; default: return false }
    }
}

@MainActor
final class ConversionJob: ObservableObject, Identifiable {
    let id = UUID()
    let inputURL: URL
    let outputURL: URL
    let toolID: String
    let description: String

    @Published var status: JobStatus = .queued
    @Published var log: [String] = []

    init(inputURL: URL, outputURL: URL, toolID: String, description: String) {
        self.inputURL = inputURL
        self.outputURL = outputURL
        self.toolID = toolID
        self.description = description
    }

    func appendLog(_ line: String) {
        log.append(line)
    }
}

@MainActor
final class JobQueue: ObservableObject {
    @Published private(set) var jobs: [ConversionJob] = []
    private var isProcessing = false

    func enqueue(_ job: ConversionJob) {
        jobs.append(job)
        processNext()
    }

    func clear() {
        jobs.removeAll { $0.status.isFinished }
    }

    private func processNext() {
        guard !isProcessing else { return }
        guard let next = jobs.first(where: { if case .queued = $0.status { return true }; return false }) else { return }
        isProcessing = true
        Task {
            await run(job: next)
            isProcessing = false
            processNext()
        }
    }

    private func run(job: ConversionJob) async {
        // Jobs execute their own async work; the queue just signals running state.
        // Individual tool wrappers update the job directly.
        job.status = .running(progress: 0)
    }
}

import Foundation

// Pin asynchronous bitmap and tile rendering to one persistent pthread so
// RichCoreTextLayout's secondary thread slot stays hot across scroll bursts,
// while letting onscreen work preempt queued prefetch tiles.
final class RichDisplayWorker: @unchecked Sendable {
    enum Priority {
        case visible
        case prefetch
    }

    static let shared = RichDisplayWorker(name: "io.github.felikslv01.rich-text-view.display")

    private struct Job {
        var work: () -> Void
        var isStillVisible: (() -> Bool)?
    }

    private final class State: @unchecked Sendable {
        let condition = NSCondition()
        var visibleJobs: [Job] = []
        var visibleHead = 0
        var prefetchJobs: [Job] = []
        var prefetchHead = 0

        func dequeueNextLocked() -> (() -> Void)? {
            while visibleHead < visibleJobs.count {
                let job = visibleJobs[visibleHead]
                visibleJobs[visibleHead] = Job(work: {}, isStillVisible: nil)
                visibleHead += 1
                compactVisibleIfNeededLocked()
                if let check = job.isStillVisible, !check() {
                    prefetchJobs.append(Job(work: job.work, isStillVisible: check))
                    continue
                }
                return job.work
            }
            visibleJobs.removeAll(keepingCapacity: true)
            visibleHead = 0
            if prefetchHead < prefetchJobs.count {
                if let promotedIndex = (prefetchHead..<prefetchJobs.count).first(where: {
                    prefetchJobs[$0].isStillVisible?() == true
                }) {
                    let job = prefetchJobs.remove(at: promotedIndex)
                    compactPrefetchIfNeededLocked()
                    return job.work
                }
                let job = prefetchJobs[prefetchHead]
                prefetchJobs[prefetchHead] = Job(work: {}, isStillVisible: nil)
                prefetchHead += 1
                compactPrefetchIfNeededLocked()
                return job.work
            }
            prefetchJobs.removeAll(keepingCapacity: true)
            prefetchHead = 0
            return nil
        }

        private func compactVisibleIfNeededLocked() {
            if visibleHead > 64, visibleHead * 2 >= visibleJobs.count {
                visibleJobs.removeFirst(visibleHead)
                visibleHead = 0
            }
        }

        private func compactPrefetchIfNeededLocked() {
            if prefetchHead > 64, prefetchHead * 2 >= prefetchJobs.count {
                prefetchJobs.removeFirst(prefetchHead)
                prefetchHead = 0
            }
        }
    }

    private let state = State()

    init(name: String) {
        let state = state
        let thread = Thread {
            while true {
                state.condition.lock()
                var next = state.dequeueNextLocked()
                while next == nil {
                    state.condition.wait()
                    next = state.dequeueNextLocked()
                }
                state.condition.unlock()
                if let next {
                    autoreleasepool(invoking: next)
                }
            }
        }
        thread.name = name
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    func async(
        priority: Priority = .visible,
        isStillVisible: (() -> Bool)? = nil,
        _ job: @escaping () -> Void
    ) {
        state.condition.lock()
        switch priority {
        case .visible:
            state.visibleJobs.append(Job(work: job, isStillVisible: isStillVisible))
        case .prefetch:
            state.prefetchJobs.append(Job(work: job, isStillVisible: isStillVisible))
        }
        state.condition.signal()
        state.condition.unlock()
    }
}

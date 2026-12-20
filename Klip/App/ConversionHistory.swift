import Foundation
import Observation

@MainActor
@Observable
final class ConversionHistory {
    private(set) var items: [FixSummary] = []
    private let capacity: Int

    init(capacity: Int = 50) {
        self.capacity = max(1, capacity)
    }

    func record(_ report: EngineReport, frontmostAppName: String?) {
        switch report {
        case .autoFixed(var summary), .manualConverted(var summary):
            if summary.appName == nil {
                summary = FixSummary(
                    id: summary.id,
                    timestamp: summary.timestamp,
                    original: summary.original,
                    replacement: summary.replacement,
                    sourceLayout: summary.sourceLayout,
                    targetLayout: summary.targetLayout,
                    origin: summary.origin,
                    kind: summary.kind,
                    reverted: summary.reverted,
                    ignoreChange: summary.ignoreChange,
                    appName: frontmostAppName,
                    explanation: summary.explanation
                )
            }
            insert(summary)

        case .reverted(let summary):
            if let idx = items.firstIndex(where: {
                $0.replacement == summary.original && $0.original == summary.replacement && !$0.reverted
            }) {
                items[idx].reverted = true
                items[idx].ignoreChange = summary.ignoreChange
            } else {
                insert(summary)
            }

        case .suspended:
            break
        }
    }

    func recordSelection(_ summary: FixSummary) {
        insert(summary)
    }

    func clear() {
        items.removeAll()
    }

    private func insert(_ summary: FixSummary) {
        items.insert(summary, at: 0)
        if items.count > capacity {
            items.removeLast(items.count - capacity)
        }
    }
}

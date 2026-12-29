import Foundation
import Models

extension TimelineGap {
  // Mastodon returns both directions newest first. Only move the edge we read from.
  nonisolated func filling(
    with page: [Status], direction: Direction, limit: Int
  ) -> [TimelineItem] {
    var seen = Set<String>()
    let statuses = page.filter { status in
      status.id.compare(maxId, options: .numeric) == .orderedAscending
        && (sinceId.isEmpty || status.id.compare(sinceId, options: .numeric) == .orderedDescending)
        && seen.insert(status.id).inserted
    }
    var result = statuses.map(TimelineItem.status)
    guard page.count >= limit, let newest = statuses.first, let oldest = statuses.last else {
      return result
    }
    switch direction {
    case .newer:
      result.insert(.gap(TimelineGap(sinceId: newest.id, maxId: maxId)), at: 0)
    case .older:
      result.append(.gap(TimelineGap(sinceId: sinceId, maxId: oldest.id)))
    }
    return result
  }
}

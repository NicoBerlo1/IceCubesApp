import Models
import NetworkClient

@testable import Timeline

actor MockTimelineStatusFetcher: TimelineStatusFetching {
  private let firstPage: [Status]
  private let nextPages: [[Status]]
  private var nextPageCalls: Int = 0

  init(firstPage: [Status], nextPages: [[Status]]) {
    self.firstPage = firstPage
    self.nextPages = nextPages
  }

  func fetchPage(
    client: MastodonClient?, timeline: TimelineFilter, gap: TimelineGap?,
    direction: TimelineGap.Direction, limit: Int
  ) async throws -> [Status] {
    if let gap {
      return try await fetchNextPage(
        client: client, timeline: timeline, lastId: gap.maxId, offset: 0)
    }
    return firstPage
  }

  func fetchNewPages(
    client: MastodonClient?,
    timeline: TimelineFilter,
    minId: String,
    maxPages: Int
  ) async throws -> [Status] {
    []
  }

  func fetchNextPage(
    client: MastodonClient?,
    timeline: TimelineFilter,
    lastId: String,
    offset: Int
  ) async throws -> [Status] {
    defer { nextPageCalls += 1 }
    guard nextPageCalls < nextPages.count else { return [] }
    return nextPages[nextPageCalls]
  }

  func nextPageCallCount() -> Int {
    nextPageCalls
  }
}

import Env
import Foundation
import Models

actor TimelineDatasource {
  private var items: [TimelineItem] = []
  private var filterContext: Filter.Context?

  var isEmpty: Bool {
    items.isEmpty
  }

  func get() -> [Status] {
    items.compactMap { item in
      if case .status(let status) = item {
        return status
      }
      return nil
    }
  }

  func getItems() -> [TimelineItem] {
    items
  }

  func getFiltered() async -> [Status] {
    let contentFilter = await TimelineContentFilter.shared
    let snapshot = await contentFilter.snapshot()
    var filtered: [Status] = []
    for item in items {
      guard case .status(let status) = item else { continue }
      if shouldShowStatus(status, filter: snapshot) {
        filtered.append(status)
      }
    }
    return filtered
  }

  func getFilteredItems() async -> [TimelineItem] {
    let contentFilter = await TimelineContentFilter.shared
    let snapshot = await contentFilter.snapshot()
    var filtered: [TimelineItem] = []
    for item in items {
      switch item {
      case .gap:
        filtered.append(item)
      case .status(let status):
        if shouldShowStatus(status, filter: snapshot) {
          filtered.append(item)
        }
      }
    }
    return filtered
  }

  func getFiltered(using snapshot: TimelineContentFilter.Snapshot) -> [Status] {
    var filtered: [Status] = []
    for item in items {
      guard case .status(let status) = item else { continue }
      if shouldShowStatus(status, filter: snapshot) {
        filtered.append(status)
      }
    }
    return filtered
  }

  func count() -> Int {
    items.count
  }

  func reset() {
    items = []
  }

  func setFilterContext(_ context: Filter.Context?) {
    filterContext = context
  }

  // MARK: - Status Finding Helpers

  private func findStatusIndex(id: String) -> Int? {
    items.firstIndex(where: { item in
      if case .status(let status) = item {
        return status.id == id
      }
      return false
    })
  }

  private func findGapIndex(id: String) -> Int? {
    items.firstIndex(where: { item in
      if case .gap(let gap) = item {
        return gap.id == id
      }
      return false
    })
  }

  // MARK: - Status Operations

  func indexOf(statusId: String) -> Int? {
    findStatusIndex(id: statusId)
  }

  func contains(statusId: String) -> Bool {
    findStatusIndex(id: statusId) != nil
  }

  func set(_ statuses: [Status]) {
    self.items = statuses.map { .status($0) }
  }

  func setItems(_ items: [TimelineItem]) {
    self.items = items
  }

  func append(_ status: Status) {
    items.append(.status(status))
  }

  func append(contentOf statuses: [Status]) {
    items.append(contentsOf: statuses.map { .status($0) })
  }

  func appendPage(_ statuses: [Status], after lastId: String) -> Bool {
    guard items.last?.id == lastId else { return false }
    append(contentOf: statuses)
    return true
  }

  func insert(_ status: Status, at index: Int) {
    items.insert(.status(status), at: index)
  }

  func remove(after status: Status, safeOffset: Int) {
    guard let index = findStatusIndex(id: status.id) else { return }
    let safeIndex = index + safeOffset
    if items.count > safeIndex {
      items.removeSubrange(safeIndex..<items.endIndex)
    }
  }

  func replace(_ status: Status, at index: Int) {
    items[index] = .status(status)
  }

  func remove(_ statusId: String) -> Status? {
    guard let index = findStatusIndex(id: statusId),
      case .status(let status) = items.remove(at: index)
    else {
      return nil
    }
    return status
  }

  // MARK: - Gap Operations

  func prepend(_ newItems: [TimelineItem], above latestId: String) -> Bool {
    guard items.first(where: { $0.status != nil })?.id == latestId else { return false }
    items.insert(contentsOf: newItems, at: 0)
    return true
  }

  func replaceGap(id: String, with replacement: [TimelineItem]) -> Bool {
    guard let index = findGapIndex(id: id), case .gap(let gap) = items[index],
      gap.isLoading
    else { return false }
    items.replaceSubrange(index...index, with: replacement)
    return true
  }

  @discardableResult
  func updateGapLoadingState(id: String, isLoading: Bool) -> Bool {
    guard let gapIndex = findGapIndex(id: id),
      case .gap(var gap) = items[gapIndex], gap.isLoading != isLoading
    else { return false }
    gap.isLoading = isLoading
    items[gapIndex] = .gap(gap)
    return true
  }

  // MARK: - Private Helpers

  private func shouldShowStatus(_ status: Status, filter: TimelineContentFilter.Snapshot) -> Bool {
    let isHidden = if let filterContext {
      status.isHidden(in: filterContext)
    } else {
      status.isHidden
    }
    let showReplies = filter.showReplies
    let showBoosts = filter.showBoosts
    let showThreads = filter.showThreads
    let showQuotePosts = filter.showQuotePosts
    let hasQuote = status.quote?.quotedStatusId != nil
      || status.quote?.quotedStatus != nil
      || status.reblog?.quote?.quotedStatusId != nil
      || status.reblog?.quote?.quotedStatus != nil
    let hasLegacyQuoteLink = !status.content.statusesURLs.isEmpty
      || !(status.reblog?.content.statusesURLs.isEmpty ?? true)

    let isBotAuthored = status.reblog?.account.bot ?? status.account.bot

    return !isHidden
      && (showReplies || status.inReplyToId == nil
        || status.inReplyToAccountId == status.account.id)
      && (showBoosts || status.reblog == nil)
      && (showThreads || status.inReplyToAccountId != status.account.id)
      && (showQuotePosts || (!hasQuote && !hasLegacyQuoteLink))
      && (!filter.hidePostsWithMedia || status.mediaAttachments.isEmpty)
      && !(filter.hidePostsFromBots && isBotAuthored)
  }
}

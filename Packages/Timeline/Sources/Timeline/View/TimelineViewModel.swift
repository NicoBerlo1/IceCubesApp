import Env
import Models
import NetworkClient
import Observation
import StatusKit
import SwiftUI

@MainActor
@Observable class TimelineViewModel {
  let viewport = TimelineViewport()
  var scrollTarget: TimelineViewport.Position?
  var statusesState: StatusesState = .loading
  var timeline: TimelineFilter = .home {
    willSet {
      if newValue != .resume, newValue != timeline {
        saveMarker()
      }
    }
    didSet {
      Task {
        await datasource.setFilterContext(timeline.filterContext)
      }
      timelineTask?.cancel()

      // Stop streaming when leaving streamable timeline
      if isStreamingTimeline && !canStreamTimeline(timeline) {
        isStreamingTimeline = false
      }

      timelineTask = Task {
        await handleLatestOrResume(oldValue)

        if oldValue != timeline {
          Telemetry.signal(
            "timeline.filter.updated",
            parameters: ["timeline": timeline.rawValue])

          await reset()
          pendingStatusesObserver.pendingStatuses = []
          tag = nil
        }

        guard !Task.isCancelled else {
          return
        }

        await fetchNewestStatuses(pullToRefresh: false)
        switch timeline {
        case .hashtag(let tag, _):
          await fetchTag(id: tag)
        default:
          break
        }
      }
    }
  }

  private(set) var timelineTask: Task<Void, Never>?

  var tag: Tag?

  // Internal source of truth for a timeline.
  @ObservationIgnored
  private(set) var datasource = TimelineDatasource()
  private let statusFetcher: TimelineStatusFetching

  @ObservationIgnored
  private let cache = TimelineCache()

  private enum Constants {
    static let fullTimelineFetchLimit = 800
    static let fullTimelineFetchMaxPages = fullTimelineFetchLimit / 40
    static let initialPageLimit = 50
    static let nextPageLimit = 40
    static let emptyFilterAutoPageLimit = 3
  }

  var progressivePageSize: Int? {
    let size = UserPreferences.shared.progressiveTimelinePageSize
    return timeline.supportsProgressiveReading && (size == 20 || size == 40) ? size : nil
  }

  private var isFullTimelineFetchEnabled: Bool {
    progressivePageSize == nil && UserPreferences.shared.fullTimelineFetch
  }

  private var isCacheEnabled: Bool {
    canFilterTimeline && timeline.supportNewestPagination && client?.isAuth == true
  }

  @ObservationIgnored
  private var visibleStatuses: [Status] = []

  @ObservationIgnored
  private var readingPaused = false

  private var canStreamEvents: Bool = true {
    didSet {
      if canStreamEvents {
        pendingStatusesObserver.isLoadingNewStatuses = false
      }
    }
  }

  @ObservationIgnored
  var canFilterTimeline: Bool = true

  var isStreamingTimeline: Bool = false {
    didSet {
      if isStreamingTimeline != oldValue {
        updateStreamWatcher()
      }
    }
  }

  var client: MastodonClient? {
    didSet {
      if oldValue != nil, oldValue != client {
        Task {
          await reset()
        }
      }
    }
  }

  var scrollToTopVisible: Bool = false

  var serverName: String {
    client?.server ?? "Error"
  }

  let pendingStatusesObserver: TimelineUnreadStatusesObserver = .init()
  var marker: Marker.Content?

  init(statusFetcher: TimelineStatusFetching = TimelineStatusFetcher()) {
    self.statusFetcher = statusFetcher
    Task {
      await datasource.setFilterContext(timeline.filterContext)
    }
  }

  private func fetchTag(id: String) async {
    guard let client else { return }
    do {
      let tag: Tag = try await client.get(endpoint: Tags.tag(id: id))
      withAnimation {
        self.tag = tag
      }
    } catch {}
  }

  func reset() async {
    visibleStatuses.removeAll()
    scrollTarget = nil
    readingPaused = false
    await datasource.reset()
  }

  private func handleLatestOrResume(_ oldValue: TimelineFilter) async {
    if timeline == .latest || timeline == .resume {
      await clearCache(filter: oldValue)
      if timeline == .resume, let marker = await fetchMarker() {
        self.marker = marker
      }
      timeline = oldValue
    }
  }
}

// MARK: - Cache

extension TimelineViewModel {
  private func cache(around savedId: String? = nil) async {
    if let client, isCacheEnabled {
      let filter = timeline.id
      let items = await datasource.getItems()
      guard self.client == client, timeline.id == filter else { return }
      let anchorId = savedId ?? scrollTarget?.id ?? viewport.position()?.id ?? visibleStatuses.first?.id
      await cache.set(items: items, client: client.id, filter: filter, anchorId: anchorId)
    }
  }

  private func getCachedItems() async -> [TimelineItem]? {
    if let client, isCacheEnabled {
      return await cache.getItems(for: client.id, filter: timeline.id)
    }
    return nil
  }

  private func clearCache(filter: TimelineFilter) async {
    if let client, isCacheEnabled {
      await cache.clearCache(for: client.id, filter: filter.id)
      TimelineCache.savePosition(ids: [], client: client.id, filter: filter.id)
    }
  }
}

// MARK: - StatusesFetcher

extension TimelineViewModel: GapLoadingFetcher {
  func pullToRefresh() async {
    timelineTask?.cancel()

    if !timeline.supportNewestPagination {
      await reset()
    }
    await fetchNewestStatuses(pullToRefresh: true)
  }

  func refreshTimeline() {
    timelineTask?.cancel()
    resumeReading()
    timelineTask = Task {
      await fetchNewestStatuses(pullToRefresh: false)
    }
  }

  func pauseReading() {
    guard !readingPaused else { return }
    saveMarker()
    // Scrolling can leave the last cached window without fetching another page.
    if isCacheEnabled, progressivePageSize != nil,
      case .displayWithGaps(let items, _) = statusesState,
      items.count > TimelineCache.maxCachedStatuses, let client
    {
      let filter = timeline.id
      let anchorId = TimelineCache.position(client: client.id, filter: filter).ids.first
      Task {
        guard let anchorId, self.client == client, timeline.id == filter else { return }
        await cache(around: anchorId)
      }
    }
    // Cells may appear and disappear as the list is detached or reattached.
    readingPaused = true
  }

  func resumeReading() {
    guard readingPaused else { return }
    readingPaused = false
    guard progressivePageSize != nil, let client,
      case .displayWithGaps(let items, _) = statusesState
    else { return }
    restorePosition(in: items, client: client)
  }

  private func restorePosition(in items: [TimelineItem], client: MastodonClient) {
    let saved = TimelineCache.position(client: client.id, filter: timeline.id)
    if let id = saved.ids.first(where: { id in items.contains { $0.id == id } }) {
      let offset = progressivePageSize != nil && id == saved.ids.first ? saved.offset : 0
      scrollTarget = .init(id: id, offset: offset)
    }
  }

  func refreshTimelineContentFilter() async {
    timelineTask?.cancel()
    await updateStatusesState()
  }

  func fetchStatuses(from: Marker.Content) async throws {
    guard let client else { return }
    statusesState = .loading
    let statuses: [Status] = try await client.get(
      endpoint: timeline.endpoint(
        sinceId: nil,
        maxId: from.lastReadId,
        minId: nil,
        offset: 0,
        limit: 40))

    await updateDatasourceAndState(statuses: statuses, client: client, replaceExisting: true)
    marker = nil
    await fetchNewestStatuses(pullToRefresh: false)
  }

  func fetchNewestStatuses(pullToRefresh: Bool) async {
    guard let client else { return }
    do {
      if let marker {
        try await fetchStatuses(from: marker)
      } else if await datasource.isEmpty {
        try await fetchFirstPage(client: client)
      } else if let latest = await datasource.get().first, timeline.supportNewestPagination {
        pendingStatusesObserver.isLoadingNewStatuses = !pullToRefresh
        try await fetchNewPagesFrom(latestStatus: latest.id, client: client)
      }
    } catch {
      guard !Task.isCancelled else { return }
      if await datasource.isEmpty {
        statusesState = .error(error: .noData)
      }
      canStreamEvents = true
    }
  }

  // Hydrate statuses in the Timeline when statuses are empty.
  private func fetchFirstPage(client: MastodonClient) async throws {
    pendingStatusesObserver.pendingStatuses = []

    statusesState = .loading

    // Restore the last visible post before refreshing the head of the timeline.
    if timeline.supportNewestPagination,
      let cachedItems = await getCachedItems(),
      !cachedItems.isEmpty
    {
      try Task.checkCancellation()
      await datasource.setItems(cachedItems)
      let items = await datasource.getFilteredItems()
      try Task.checkCancellation()
      restorePosition(in: items, client: client)
      statusesState = .displayWithGaps(items: items, nextPageState: .hasNextPage)
      await fetchNewestStatuses(pullToRefresh: false)
    } else {
      let limit = progressivePageSize ?? Constants.initialPageLimit
      let statuses = try await statusFetcher.fetchPage(
        client: client, timeline: timeline, gap: nil, direction: .older, limit: limit)
      try Task.checkCancellation()
      await updateDatasourceAndState(statuses: statuses, client: client, replaceExisting: true)
      let lastCount = await autoFetchNextPagesIfFilteredEmpty(
        lastFetchedCount: statuses.count, pageLimit: limit)
      if lastCount != statuses.count {
        await cache()
        await updateStatusesStateWithAnimation()
      }
    }
  }

  private func fetchNewPagesFrom(latestStatus: String, client: MastodonClient) async throws {
    canStreamEvents = false
    defer { canStreamEvents = true }
    let initialTimeline = timeline
    let size = progressivePageSize
    let newest = try await statusFetcher.fetchPage(
      client: client, timeline: initialTimeline, gap: nil, direction: .older,
      limit: size ?? Constants.initialPageLimit)
    try Task.checkCancellation()
    guard timeline == initialTimeline, self.client == client else { return }

    var knownIds = Set(await datasource.get().map(\.id))
    func isNew(_ status: Status) -> Bool {
      status.id.compare(latestStatus, options: .numeric) == .orderedDescending
        && knownIds.insert(status.id).inserted
    }
    var statuses = newest.filter { isNew($0) }
    guard let oldestNew = statuses.last else { return }
    var additions = statuses.map(TimelineItem.status)

    if isFullTimelineFetchEnabled {
      let additional = try await statusFetcher.fetchNewPages(
        client: client, timeline: initialTimeline, minId: latestStatus,
        maxPages: Constants.fullTimelineFetchMaxPages)
      statuses.append(contentsOf: additional.filter { isNew($0) })
      statuses.sort { $0.id.compare($1.id, options: .numeric) == .orderedDescending }
      additions = statuses.prefix(Constants.fullTimelineFetchLimit).map(TimelineItem.status)
    } else if let size, statuses.count == newest.count {
      // No overlap, even on a server that returns fewer posts than requested.
      let gap = TimelineGap(sinceId: latestStatus, maxId: oldestNew.id)
      do {
        let adjacent = try await statusFetcher.fetchPage(
          client: client, timeline: initialTimeline, gap: gap, direction: .newer, limit: size)
        additions += gap.filling(with: adjacent, direction: .newer, limit: size)
      } catch {
        // Keep the successful head page and offer a retry at the gap.
        try Task.checkCancellation()
        additions.append(.gap(gap))
      }
    } else if size == nil, statuses.count >= Constants.nextPageLimit {
      additions.append(.gap(TimelineGap(sinceId: latestStatus, maxId: oldestNew.id)))
    }

    try Task.checkCancellation()
    guard timeline == initialTimeline, self.client == client else { return }
    let topStatus = size == nil ? await datasource.getFiltered().first : nil
    guard await datasource.prepend(additions, above: latestStatus) else { return }
    let inserted = additions.compactMap(\.status)
    StatusDataControllerProvider.shared.updateDataControllers(for: inserted, client: client)
    if size == nil, let lastVisible = visibleStatuses.last {
      await datasource.remove(after: lastVisible, safeOffset: 15)
    }
    await cache()
    guard timeline == initialTimeline, self.client == client else { return }
    pendingStatusesObserver.pendingStatuses.insert(contentsOf: inserted.map(\.id), at: 0)

    if size != nil {
      await updateStatusesState(preservingPosition: true)
    } else if let topStatus, visibleStatuses.contains(where: { $0.id == topStatus.id }),
      scrollToTopVisible
    {
      let items = await datasource.getFilteredItems()
      scrollTarget = .init(id: topStatus.id)
      statusesState = .displayWithGaps(items: items, nextPageState: .hasNextPage)
    } else {
      await updateStatusesStateWithAnimation()
    }
  }

  enum NextPageError: Error {
    case internalError
  }

  func fetchNextPage() async throws {
    let statuses = await datasource.get()
    guard let client, let lastId = statuses.last?.id else { throw NextPageError.internalError }
    let filter = timeline
    let newStatuses: [Status] = try await statusFetcher.fetchNextPage(
      client: client,
      timeline: timeline,
      lastId: lastId,
      offset: statuses.count)

    try Task.checkCancellation()
    guard timeline == filter, self.client == client,
      await datasource.appendPage(newStatuses, after: lastId)
    else { return }
    StatusDataControllerProvider.shared.updateDataControllers(for: newStatuses, client: client)

    let lastCount = await autoFetchNextPagesIfFilteredEmpty(
      lastFetchedCount: newStatuses.count,
      pageLimit: Constants.nextPageLimit)
    await cache()
    statusesState = await .displayWithGaps(
      items: datasource.getFilteredItems(),
      nextPageState: lastCount < Constants.nextPageLimit ? .none : .hasNextPage)
  }

  func statusDidAppear(status: Status) {
    if !readingPaused, scrollTarget == nil {
      pendingStatusesObserver.removeStatus(status: status)
    }
    guard !visibleStatuses.contains(where: { $0.id == status.id }) else { return }
    visibleStatuses.append(status)
    visibleStatuses.sort { $0.id.compare($1.id, options: .numeric) == .orderedDescending }
    if !readingPaused, scrollTarget == nil { saveReadingPosition() }
  }

  func statusDidDisappear(status: Status) {
    visibleStatuses.removeAll(where: { $0.id == status.id })
    if !readingPaused, scrollTarget == nil, !visibleStatuses.isEmpty,
      let position = viewport.position()
    {
      saveReadingPosition(position)
    }
  }

  @discardableResult
  private func saveReadingPosition(_ current: TimelineViewport.Position? = nil) -> String? {
    guard !readingPaused, let client, timeline.supportNewestPagination else { return nil }
    let position = scrollTarget ?? current ?? viewport.position()
    var ids = visibleStatuses.map(\.id)
    if let position {
      ids.removeAll { $0 == position.id }
      ids.insert(position.id, at: 0)
    }
    guard let id = ids.first else { return nil }
    TimelineCache.savePosition(
      ids: ids, offset: position?.offset ?? 0, client: client.id, filter: timeline.id)
    return id
  }

  func loadGap(gap: TimelineGap, direction: TimelineGap.Direction) async {
    guard let client else { return }
    let filter = timeline
    let size = progressivePageSize ?? Constants.nextPageLimit
    guard await datasource.updateGapLoadingState(id: gap.id, isLoading: true) else { return }
    await updateStatusesState()
    do {
      let page = try await statusFetcher.fetchPage(
        client: client, timeline: filter, gap: gap, direction: direction, limit: size)
      try Task.checkCancellation()
      guard filter == timeline, self.client == client else { return }
      let replacement = gap.filling(with: page, direction: direction, limit: size)
      guard await datasource.replaceGap(id: gap.id, with: replacement) else { return }
      StatusDataControllerProvider.shared.updateDataControllers(
        for: replacement.compactMap(\.status), client: client)
      let edge = visibleGapEdge(gap, direction: direction)
      await updateStatusesState(preservingPosition: true, preferredId: edge)
      await cache()
    } catch {
      guard filter == timeline, self.client == client else { return }
      await datasource.updateGapLoadingState(id: gap.id, isLoading: false)
      await updateStatusesState()
    }
  }

  // MARK: - Helper Methods

  // Filters can hide either boundary returned by the server.
  private func visibleGapEdge(_ gap: TimelineGap, direction: TimelineGap.Direction) -> String? {
    guard case .displayWithGaps(let items, _) = statusesState,
      let index = items.firstIndex(where: { $0.id == gap.id })
    else { return nil }
    switch direction {
    case .newer:
      return items[(index + 1)...].first { $0.status != nil }?.id
    case .older:
      return items[..<index].last { $0.status != nil }?.id
    }
  }

  private func updateDatasourceAndState(
    statuses: [Status], client: MastodonClient, replaceExisting: Bool
  )
    async
  {
    StatusDataControllerProvider.shared.updateDataControllers(for: statuses, client: client)

    if replaceExisting {
      await datasource.set(statuses)
    } else {
      await datasource.append(contentOf: statuses)
    }

    await cache()
    await updateStatusesStateWithAnimation()
  }

  private func updateStatusesState(preservingPosition: Bool = false, preferredId: String? = nil) async {
    let items = await datasource.getFilteredItems()
    if preservingPosition, !readingPaused, progressivePageSize != nil, scrollTarget == nil,
      let position = viewport.position(preferredId: preferredId),
      items.contains(where: { $0.id == position.id })
    {
      scrollTarget = position
    }
    statusesState = .displayWithGaps(items: items, nextPageState: .hasNextPage)
  }

  private func updateStatusesStateWithAnimation() async {
    let items = await datasource.getFilteredItems()
    withAnimation {
      statusesState = .displayWithGaps(items: items, nextPageState: .hasNextPage)
    }
  }

  private func autoFetchNextPagesIfFilteredEmpty(
    lastFetchedCount: Int,
    pageLimit: Int
  ) async -> Int {
    guard lastFetchedCount >= pageLimit else { return lastFetchedCount }
    guard await datasource.getFilteredItems().isEmpty else { return lastFetchedCount }
    guard let client else { return lastFetchedCount }

    var pagesLoaded = 0
    var lastCount = lastFetchedCount

    while pagesLoaded < Constants.emptyFilterAutoPageLimit,
      lastCount >= (pagesLoaded == 0 ? pageLimit : Constants.nextPageLimit),
      await datasource.getFilteredItems().isEmpty
    {
      let statuses = await datasource.get()
      guard let lastId = statuses.last?.id else { break }
      let newStatuses: [Status]
      do {
        newStatuses = try await statusFetcher.fetchNextPage(
          client: client,
          timeline: timeline,
          lastId: lastId,
          offset: statuses.count)
      } catch {
        break
      }
      guard !newStatuses.isEmpty else { break }
      await datasource.append(contentOf: newStatuses)
      StatusDataControllerProvider.shared.updateDataControllers(for: newStatuses, client: client)
      lastCount = newStatuses.count
      pagesLoaded += 1
    }

    return lastCount
  }
}

// MARK: - Marker handling

extension TimelineViewModel {
  func fetchMarker() async -> Marker.Content? {
    guard let client else {
      return nil
    }
    do {
      let data: Marker = try await client.get(endpoint: Markers.markers)
      return data.home
    } catch {
      return nil
    }
  }

  private func saveMarker() {
    guard let client, let id = saveReadingPosition() else { return }
    guard timeline == .home else { return }
    Task {
      do {
        let _: Marker = try await client.post(endpoint: Markers.markHome(lastReadId: id))
      } catch {}
    }
  }
}

// MARK: - Stream management

extension TimelineViewModel {
  func canStreamTimeline(_ timeline: TimelineFilter) -> Bool {
    switch timeline {
    case .federated, .local:
      return true
    default:
      return false
    }
  }

  private func updateStreamWatcher() {
    guard let client, client.isAuth else { return }

    let watcher = StreamWatcher.shared
    var streams: [StreamWatcher.Stream] = []

    streams.append(.user)
    streams.append(.direct)

    // Add timeline-specific streams
    if isStreamingTimeline {
      switch timeline {
      case .federated:
        streams.append(.federated)
      case .local:
        streams.append(.local)
      default:
        break
      }
    }

    watcher.stopWatching()
    if !streams.isEmpty {
      watcher.watch(streams: streams)
    }
  }
}

// MARK: - Event handling

extension TimelineViewModel {
  func handleEvent(event: any StreamEvent) async {
    guard let client = client, canStreamEvents else { return }

    switch event {
    case let updateEvent as StreamEventUpdate:
      await handleUpdateEvent(updateEvent, client: client)
    case let deleteEvent as StreamEventDelete:
      await handleDeleteEvent(deleteEvent)
    case let statusUpdateEvent as StreamEventStatusUpdate:
      await handleStatusUpdateEvent(statusUpdateEvent, client: client)
    default:
      break
    }
  }

  private func handleUpdateEvent(_ event: StreamEventUpdate, client: MastodonClient) async {
    let shouldStream =
      switch timeline {
      case .home:
        UserPreferences.shared.streamHomeTimeline
      case .federated, .local:
        isStreamingTimeline
      default:
        false
      }

    guard shouldStream,
      await !datasource.contains(statusId: event.status.id),
      let topStatus = await datasource.get().first,
      topStatus.createdAt.asDate < event.status.createdAt.asDate
    else { return }

    pendingStatusesObserver.pendingStatuses.insert(event.status.id, at: 0)
    await datasource.insert(event.status, at: 0)
    await cache()
    StatusDataControllerProvider.shared.updateDataControllers(for: [event.status], client: client)
    if progressivePageSize != nil {
      await updateStatusesState(preservingPosition: true)
    } else {
      await updateStatusesStateWithAnimation()
    }
  }

  private func handleDeleteEvent(_ event: StreamEventDelete) async {
    if await datasource.remove(event.status) != nil {
      await cache()
      await updateStatusesStateWithAnimation()
    }
  }

  private func handleStatusUpdateEvent(_ event: StreamEventStatusUpdate, client: MastodonClient)
    async
  {
    guard let originalIndex = await datasource.indexOf(statusId: event.status.id) else { return }

    StatusDataControllerProvider.shared.updateDataControllers(for: [event.status], client: client)
    await datasource.replace(event.status, at: originalIndex)
    await cache()
    await updateStatusesStateWithAnimation()
  }
}

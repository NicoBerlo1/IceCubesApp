import Bodega
import Models
import SwiftUI

public actor TimelineCache {
  static let maxCachedStatuses = 800

  private struct CachedTimelineItem: Codable {
    enum Kind: String, Codable { case status, gap }

    var kind: Kind
    var status: Status?
    var gap: CachedGap?
  }

  private struct CachedGap: Codable {
    var sinceId: String
    var maxId: String
  }

  private func storageFor(_ client: String, _ filter: String) -> SQLiteStorageEngine {
    if filter == "Home" {
      SQLiteStorageEngine.default(appendingPath: "\(client)")
    } else {
      SQLiteStorageEngine.default(appendingPath: "\(client)/\(filter)")
    }
  }

  private let decoder = JSONDecoder()
  private let encoder = JSONEncoder()

  public init() {}

  public func cachedPostsCount(for client: String) async -> Int {
    do {
      let directory = FileManager.Directory.defaultStorageDirectory(appendingPath: client).url
      let content = try FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: nil)
      var total: Int = await storageFor(client, "Home").allKeys().count
      for storage in content {
        if !storage.lastPathComponent.hasSuffix("sqlite3") {
          total += await storageFor(client, storage.lastPathComponent).allKeys().count
        }
      }
      return total
    } catch {
      return 0
    }
  }

  public func clearCache(for client: String) async {
    let directory = FileManager.Directory.defaultStorageDirectory(appendingPath: client)
    try? FileManager.default.removeItem(at: directory.url)
  }

  public func clearCache(for client: String, filter: String) async {
    let engine = storageFor(client, filter)
    do {
      try await engine.removeAllData()
    } catch {}
  }

  func set(items: [TimelineItem], client: String, filter: String, anchorId: String?) async {
    guard items.contains(where: { $0.status != nil }) else { return }
    do {
      let engine = storageFor(client, filter)
      let window = Self.limitedItems(items, limit: Self.maxCachedStatuses, anchorId: anchorId)
      let payload = try encoder.encode(prepareItemsForCaching(window))
      try await engine.write([(CacheKey("items"), payload)])
    } catch {}
  }

  func getItems(for client: String, filter: String) async -> [TimelineItem]? {
    let engine = storageFor(client, filter)
    do {
      guard let data = await engine.read(key: CacheKey("items")) else { return nil }
      return try restoreItems(from: data)
    } catch {
      return nil
    }
  }

  private nonisolated static func positionKey(client: String, filter: String) -> String {
    let base = "timeline-last-seen-\(client)"
    return filter == "Home" ? base : "\(base)-\(filter)"
  }

  nonisolated static func savePosition(
    ids: [String], offset: CGFloat = 0, client: String, filter: String
  ) {
    let key = positionKey(client: client, filter: filter)
    let defaults = UserDefaults.standard
    defaults.set(ids, forKey: key)
    if offset != 0 {
      defaults.set(Double(offset), forKey: key + "-offset")
    } else if defaults.object(forKey: key + "-offset") != nil {
      defaults.removeObject(forKey: key + "-offset")
    }
  }

  nonisolated static func position(client: String, filter: String) -> (ids: [String], offset: CGFloat) {
    let key = positionKey(client: client, filter: filter)
    let defaults = UserDefaults.standard
    return (defaults.stringArray(forKey: key) ?? [], CGFloat(defaults.double(forKey: key + "-offset")))
  }
}

// MARK: - Encoding helpers

private extension TimelineCache {
  private func prepareItemsForCaching(_ items: [TimelineItem]) -> [CachedTimelineItem] {
    items.map { item in
      switch item {
      case .status(let status):
        return CachedTimelineItem(kind: .status, status: status, gap: nil)
      case .gap(let gap):
        let cachedGap = CachedGap(
          sinceId: gap.sinceId,
          maxId: gap.maxId)
        return CachedTimelineItem(kind: .gap, status: nil, gap: cachedGap)
      }
    }
  }

  private func restoreItems(from data: Data) throws -> [TimelineItem] {
    let cachedItems = try decoder.decode([CachedTimelineItem].self, from: data)
    return cachedItems.compactMap { item in
      switch item.kind {
      case .status:
        if let status = item.status {
          return .status(status)
        }
        return nil
      case .gap:
        guard let gap = item.gap else { return nil }
        return .gap(
          TimelineGap(
            sinceId: gap.sinceId.isEmpty ? nil : gap.sinceId,
            maxId: gap.maxId))
      }
    }
  }
}

extension TimelineCache {
  nonisolated static func limitedItems(
    _ items: [TimelineItem], limit: Int, anchorId: String?
  ) -> [TimelineItem] {
    guard limit > 0 else { return [] }
    // Keep room for older posts below the reader, even past the first 800 statuses.
    var start = 0
    if items.count > limit, let anchorId,
      let anchor = items.firstIndex(where: { $0.id == anchorId })
    {
      start = max(0, min(items.count - limit, anchor + 1 - limit + min(15, limit / 4)))
    }
    var collected: [TimelineItem] = []
    var statusCount = 0
    for item in items.dropFirst(start) {
      if item.status != nil {
        statusCount += 1
      } else if collected.isEmpty {
        continue
      }
      collected.append(item)
      if statusCount == limit { break }
    }
    return collected
  }
}

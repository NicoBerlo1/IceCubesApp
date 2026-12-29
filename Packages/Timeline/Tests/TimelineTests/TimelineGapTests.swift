import Foundation
import Models
import NetworkClient
import Testing

@testable import Timeline

@MainActor
@Suite("Progressive timeline reading")
struct TimelineGapTests {
  private let gap = TimelineGap(sinceId: "98", maxId: "105")

  private func posts(_ ids: [Int]) -> [Status] {
    ids.map { makeStatus(id: String($0), hidden: false) }
  }

  @Test("The two buttons use opposite cursors inside the same bounds")
  func cursors() {
    for filter in [TimelineFilter.home, .local, .hashtag(tag: "test", accountId: nil)] {
      let up = filter.pageEndpoint(gap: gap, direction: .newer, limit: 20).queryItems() ?? []
      let down = filter.pageEndpoint(gap: gap, direction: .older, limit: 40).queryItems() ?? []
      #expect(up.contains(.init(name: "max_id", value: "105")))
      #expect(up.contains(.init(name: "min_id", value: "98")))
      #expect(up.contains(.init(name: "limit", value: "20")))
      #expect(!up.contains { $0.name == "since_id" })
      #expect(down.contains(.init(name: "max_id", value: "105")))
      #expect(down.contains(.init(name: "since_id", value: "98")))
      #expect(down.contains(.init(name: "limit", value: "40")))
      #expect(!down.contains { $0.name == "min_id" })
    }
  }

  @Test("Alternating sides closes the interval without duplicates or skipped posts")
  func alternateDirections() async throws {
    let source = TimelineDatasource()
    await source.setItems([.status(posts([105])[0]), .gap(gap), .status(posts([98])[0])])
    for (direction, ids) in [(TimelineGap.Direction.newer, [100, 99]), (.older, [104, 103]),
                             (.newer, [102, 101]), (.older, [])] {
      let items = await source.getItems()
      let current = try #require(items.compactMap { item -> TimelineGap? in
        if case .gap(let value) = item { return value }
        return nil
      }.first)
      #expect(await source.updateGapLoadingState(id: current.id, isLoading: true))
      #expect(await !source.updateGapLoadingState(id: current.id, isLoading: true))
      let filled = current.filling(with: posts(ids), direction: direction, limit: 2)
      #expect(await source.replaceGap(id: current.id, with: filled))
      #expect(await !source.replaceGap(id: current.id, with: filled))
    }
    let result = await source.getItems()
    #expect(result.map(\.id) == (98...105).reversed().map(String.init))
  }

  @Test("Short pages close the gap and exclude both bounds and repeated IDs")
  func shortPage() {
    let filled = gap.filling(with: posts([105, 104, 104, 99, 98]), direction: .newer, limit: 20)
    #expect(filled.map(\.id) == ["104", "99"])
  }

  @Test("Long timelines retain the reader and some older posts in the cache")
  func cacheWindow() {
    let items = posts(Array((1...60).reversed())).map(TimelineItem.status)
    let window = TimelineCache.limitedItems(items, limit: 40, anchorId: "10")
    #expect(window.count == 40)
    #expect(window.contains { $0.id == "10" })
    #expect(window.last?.id == "1")
  }
}

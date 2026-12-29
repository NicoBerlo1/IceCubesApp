import SwiftUI

// Self-contained SwiftUI preview of the progressive timeline in 5d58bc1.
// Fixed-width test IDs allow comparisons without Foundation's numeric collation.
@main
struct TimelinePreviewApp: App {
  var body: some Scene {
    WindowGroup { TimelinePreview() }
  }
}

private struct TimelinePreview: View {
  private static let initialItems: [TimelineItem] = [
    .status(Status(id: "188")),
    .gap(TimelineGap(sinceId: "100", maxId: "188")),
    .status(Status(id: "100")),
  ]
  @State private var items = initialItems
  @State private var limit = 20
  @State private var lastPage = "87 messages à charger"

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Fil d’accueil").font(.title2).bold()
        Spacer()
        Button("Recommencer") {
          items = Self.initialItems
          lastPage = "87 messages à charger"
        }
      }
      HStack {
        Text("Par page")
        Button(limit == 20 ? "✓ 20" : "20") { limit = 20 }
        Button(limit == 40 ? "✓ 40" : "40") { limit = 40 }
      }
      .buttonStyle(.bordered)
      Text(lastPage).font(.subheadline)
      Divider()
      ScrollView {
        VStack(spacing: 0) {
          ForEach(items) { item in
            switch item {
            case .status(let status):
              HStack {
                VStack(alignment: .leading, spacing: 4) {
                  Text("Message \(status.id)").bold()
                  Text(status.caption).font(.subheadline).foregroundColor(.secondary)
                }
                Spacer()
              }
              .padding(.vertical, 12)
            case .gap(let gap):
              TimelineGapView(gap: gap) { direction in
                load(gap, direction: direction)
              }
            }
            Divider()
          }
        }
      }
    }
    .padding()
  }

  private func load(_ gap: TimelineGap, direction: TimelineGap.Direction) {
    guard let index = items.firstIndex(where: { $0.id == gap.id }),
      let lower = Int(gap.sinceId), let upper = Int(gap.maxId)
    else { return }

    // A local page replaces the server. As on Mastodon, both pages are newest first.
    let available = (lower + 1)..<upper
    let ids = direction == .older ? available.suffix(limit) : available.prefix(limit)
    let page = ids.reversed().map { Status(id: String($0)) }
    let replacement = gap.filling(with: page, direction: direction, limit: limit)
    items.replaceSubrange(index...index, with: replacement)

    if let oldest = page.last, let newest = page.first {
      let remaining = available.count - page.count
      let arrow = direction == .older ? "↓" : "↑"
      lastPage = "\(arrow) \(oldest.id) à \(newest.id) · \(remaining) à charger"
    }
  }
}

struct Status: Equatable, Sendable {
  let id: String

  var caption: String {
    if id == "100" { return "Ici commence ma lecture." }
    if id == "188" { return "Le message le plus récent." }
    return "Message de démonstration"
  }
}

enum TimelineItem: Identifiable, Equatable, Sendable {
  case status(Status)
  case gap(TimelineGap)

  var status: Status? {
    switch self {
    case .status(let status):
      return status
    default:
      return nil
    }
  }

  var id: String {
    switch self {
    case .status(let status):
      return status.id
    case .gap(let gap):
      return gap.id
    }
  }
}

struct TimelineGap: Identifiable, Equatable, Sendable {
  enum Direction: Sendable { case older, newer }

  let id: String
  let sinceId: String
  let maxId: String
  var isLoading: Bool = false

  init(sinceId: String?, maxId: String) {
    let sinceIdStr = sinceId ?? "start"
    self.id = "gap-\(sinceIdStr)-\(maxId)"
    self.sinceId = sinceId ?? ""
    self.maxId = maxId
  }
}

extension TimelineGap {
  // Mastodon returns both directions newest first. Only move the edge we read from.
  nonisolated func filling(
    with page: [Status], direction: Direction, limit: Int
  ) -> [TimelineItem] {
    var seen = Set<String>()
    let statuses = page.filter { status in
      status.id < maxId
        && (sinceId.isEmpty || status.id > sinceId)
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

// Progressive row from TimelineGapView, with synchronous local actions and text arrows.
private struct TimelineGapView: View {
  let gap: TimelineGap
  let onLoadMore: (TimelineGap.Direction) -> Void

  var body: some View {
    HStack {
      directionButton(.older, symbol: "↓")
      Spacer(minLength: 0)
      Button {
        onLoadMore(.newer)
      } label: {
        Text("Afficher plus")
          .font(.callout)
          .frame(minHeight: 44)
      }
      .buttonStyle(.plain)
      Spacer(minLength: 0)
      directionButton(.newer, symbol: "↑")
    }
    .foregroundColor(.blue)
    .disabled(gap.isLoading)
    .padding(.vertical, 8)
  }

  private func directionButton(_ direction: TimelineGap.Direction, symbol: String) -> some View {
    Button { onLoadMore(direction) } label: {
      Text(symbol).font(.title2).bold().frame(width: 44, height: 44)
    }
    .buttonStyle(.plain)
  }
}

import SwiftUI
import UIKit

/// List row heights vary as media loads. Measure only when we need a reading position.
@MainActor
public final class TimelineViewport {
  public struct Position: Equatable, Sendable {
    public let id: String
    public let offset: CGFloat

    public init(id: String, offset: CGFloat = 0) {
      self.id = id
      self.offset = offset
    }
  }

  fileprivate let rows = NSHashTable<TimelineRowMarker.Row>.weakObjects()

  public init() {}

  public func position(preferredId: String? = nil) -> Position? {
    var first: Position?
    for row in rows.allObjects {
      guard let (list, frame) = location(of: row) else { continue }
      let visible = list.bounds.inset(by: list.adjustedContentInset)
      guard frame.intersects(visible) else { continue }
      let position = Position(id: row.id, offset: frame.minY - visible.minY)
      if row.id == preferredId { return position }
      if position.offset < (first?.offset ?? .infinity) { first = position }
    }
    return first
  }

  /// ScrollViewReader can locate a row outside the viewport, but only aligns its edges.
  public func restore(_ position: Position) -> Bool {
    guard let row = rows.allObjects.first(where: { $0.id == position.id && $0.window != nil }),
      let (list, _) = location(of: row)
    else { return false }
    guard !list.isTracking, !list.isDecelerating else { return true }
    list.layoutIfNeeded()
    guard row.id == position.id, row.isDescendant(of: list) else { return false }
    let frame = row.convert(row.bounds, to: list)
    let top = -list.adjustedContentInset.top
    let bottom = list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom
    let target = max(top, min(bottom, frame.minY + top - position.offset))
    if abs(target - list.contentOffset.y) > 0.5 {
      list.setContentOffset(CGPoint(x: list.contentOffset.x, y: target), animated: false)
    }
    return true
  }

  private func location(of row: UIView) -> (UIScrollView, CGRect)? {
    guard row.window != nil else { return nil }
    var parent = row.superview
    while let view = parent {
      if let list = view as? UIScrollView {
        return (list, row.convert(row.bounds, to: list))
      }
      parent = view.superview
    }
    return nil
  }
}

struct TimelineRowMarker: UIViewRepresentable {
  final class Row: UIView {
    var id = ""
  }

  let viewport: TimelineViewport
  let id: String

  func makeUIView(context: Context) -> Row {
    let view = Row()
    view.isUserInteractionEnabled = false
    viewport.rows.add(view)
    return view
  }

  func updateUIView(_ view: Row, context: Context) {
    view.id = id
  }
}

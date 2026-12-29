import DesignSystem
import Models
import SwiftUI

struct TimelineGapView: View {
  @Environment(Theme.self) private var theme

  let gap: TimelineGap
  let isProgressive: Bool
  let onLoadMore: (TimelineGap.Direction) async -> Void

  var body: some View {
    VStack(spacing: 12) {
      if isProgressive {
        HStack {
          directionButton(.older, symbol: "arrow.down.circle", label: "Older posts")
          Spacer(minLength: 0)
          Button {
            Task { await onLoadMore(.newer) }
          } label: {
            ZStack {
              Text("Show more")
                .opacity(gap.isLoading ? 0 : 1)
              if gap.isLoading {
                ProgressView()
                  .progressViewStyle(.circular)
                  .tint(theme.labelColor)
              }
            }
            .font(.callout)
            .foregroundStyle(theme.tintColor)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .disabled(gap.isLoading)
          .accessibilityLabel(Text("Newer posts"))
          Spacer(minLength: 0)
          directionButton(.newer, symbol: "arrow.up.circle", label: "Newer posts")
        }
      } else {
        HStack {
          Spacer()
          if gap.isLoading {
            ProgressView()
              .progressViewStyle(.circular)
              .tint(theme.labelColor)
          } else {
            Button {
              Task { await onLoadMore(.older) }
            } label: {
              HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle")
                Text("Load more")
              }
              .font(.callout)
              .foregroundStyle(theme.tintColor)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Load older posts"))
          }
          Spacer()
        }
      }
    }
    .padding(.vertical, isProgressive ? 8 : 24)
  }

  private func directionButton(
    _ direction: TimelineGap.Direction,
    symbol: String,
    label: LocalizedStringKey
  ) -> some View {
    Button {
      Task { await onLoadMore(direction) }
    } label: {
      Image(systemName: symbol)
        .font(.title2)
        .foregroundStyle(theme.tintColor)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(gap.isLoading)
    .accessibilityLabel(Text(label))
  }
}

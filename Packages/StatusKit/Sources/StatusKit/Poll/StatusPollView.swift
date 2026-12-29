import DesignSystem
import Env
import Models
import NetworkClient
import SwiftUI

@MainActor
public struct StatusPollView: View {
  @Environment(Theme.self) private var theme
  @Environment(MastodonClient.self) private var client
  @Environment(CurrentInstance.self) private var currentInstance
  @Environment(CurrentAccount.self) private var currentAccount

  @State private var viewModel: StatusPollViewModel

  private var status: AnyStatus

  public init(poll: Poll, status: AnyStatus) {
    _viewModel = .init(initialValue: .init(poll: poll))
    self.status = status
  }

  private func relativePercent(for vote: Int) -> CGFloat {
    let biggestVote = viewModel.poll.options.compactMap { $0.votesCount }.max() ?? 0
    guard biggestVote > 0 else { return 0 }

    return if vote == biggestVote { 100 } else { CGFloat(vote) * 100 / CGFloat(biggestVote) }
  }

  private func absolutePercent(for vote: Int) -> Int {
    let totalVote = viewModel.poll.safeVotersCount
    guard totalVote > 0 else { return 0 }
    return Int(round(CGFloat(vote) * 100 / CGFloat(totalVote)))
  }

  private var isAuthor: Bool { status.account.id == currentAccount.account?.id }
  private var showResults: Bool { viewModel.showResults || isAuthor }

  private func selectionImage(selected: Bool) -> some View {
    let name = viewModel.poll.multiple
      ? (selected ? "checkmark.square" : "square")
      : (selected ? "record.circle" : "circle")
    return Image(systemName: name).foregroundStyle(theme.labelColor)
  }

  public var body: some View {
    let isInteractive = viewModel.canVote && !isAuthor
    VStack(alignment: .leading) {
      ForEach(Array(viewModel.poll.options.enumerated()), id: \.offset) { index, option in
        let selected = isInteractive
          ? viewModel.votes.contains(index) : viewModel.confirmedVotes.contains(index)
        HStack {
          if isInteractive {
            Button {
              withAnimation { viewModel.handleSelection(index) }
            } label: {
              HStack {
                selectionImage(selected: selected)
                makeBarView(for: option)
              }
            }
            .buttonStyle(.borderless)
            .disabled(viewModel.isSubmitting)
          } else {
            if !viewModel.confirmedVotes.isEmpty {
              Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(theme.tintColor)
                .opacity(selected ? 1 : 0)
                .accessibilityHidden(true)
            }
            makeBarView(for: option)
          }
          if showResults {
            // Make sure they're all the same width using a ZStack with 100% hiding behind the
            // real percentage.
            Text("100%").hidden().overlay(alignment: .trailing) {
              Text("\(absolutePercent(for: option.votesCount ?? 0))%")
                .font(.scaledSubheadline)
            }
          }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(combinedAccessibilityLabel(for: option, index: index))
        .accessibilityRespondsToUserInteraction(isInteractive)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAddTraits(isInteractive ? [] : .isStaticText)
        .accessibilityRemoveTraits(isInteractive ? [] : .isButton)
      }
      if !isAuthor, !viewModel.poll.expired, !viewModel.hasVoted {
        HStack {
          if !viewModel.votes.isEmpty {
            Button("status.poll.send") { Task { await viewModel.postVotes() } }
              .buttonStyle(.borderedProminent)
              .tint(theme.tintColor.opacity(0.8))
              .disabled(viewModel.isSubmitting)
          }
          Button(viewModel.showResults ? "status.poll.hide-results" : "status.poll.show-results") {
            withAnimation {
              viewModel.previewResults.toggle()
            }
          }
          .buttonStyle(.bordered)
        }
      }

      footerView
        .padding(.top, 4)
    }
    .task {
      viewModel.instance = currentInstance.instance
      viewModel.client = client
      await viewModel.fetchPoll()
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(
      viewModel.poll.expired
        ? "accessibility.status.poll.finished.label" : "accessibility.status.poll.active.label")
  }

  func combinedAccessibilityLabel(for option: Poll.Option, index: Int) -> Text {
    Text(
      "accessibility.status.poll.option-prefix-\(index + 1)-of-\(viewModel.poll.options.count)")
      + Text(", ") + Text(option.title)
      + Text(showResults ? ", \(absolutePercent(for: option.votesCount ?? 0))%" : "")
  }

  private var footerView: some View {
    HStack(spacing: 0) {
      if viewModel.poll.multiple {
        Text(
          "status.poll.n-votes-voters \(viewModel.poll.votesCount) \(viewModel.poll.safeVotersCount)"
        )
      } else {
        Text("status.poll.n-votes \(viewModel.poll.votesCount)")
      }
      Text(" ⸱ ")
        .accessibilityHidden(true)
      if viewModel.poll.expired {
        Text("status.poll.closed")
      } else if let date = viewModel.poll.expiresAt.value?.asDate {
        Text("status.poll.closes-in \(date, style: .timer)")
      }
    }
    .font(.scaledFootnote)
    .foregroundStyle(.secondary)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.updatesFrequently)
  }

  private func makeBarView(for option: Poll.Option) -> some View {
    HStack {
      Text(option.title)
        .multilineTextAlignment(.leading)
        .foregroundColor(theme.labelColor)
        .font(.scaledBody)
        .lineLimit(3)
        .minimumScaleFactor(0.7)
      Spacer()
    }
    .padding(EdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 10))
    .background(alignment: .leading) {
      if showResults {
        _PercentWidthLayout(percent: relativePercent(for: option.votesCount ?? 0)) {
          RoundedRectangle(cornerRadius: 10).foregroundColor(theme.tintColor.opacity(0.6))
            .transition(
              .asymmetric(
                insertion: .push(from: .leading),
                removal: .push(from: .trailing)))
        }
      }
    }
    .background { RoundedRectangle(cornerRadius: 10).fill(theme.tintColor.opacity(0.4)) }
    .clipShape(RoundedRectangle(cornerRadius: 10))
    .frame(minHeight: .pollBarHeight)
  }

  private struct _PercentWidthLayout: Layout {
    let percent: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
      guard let view = subviews.first else { return CGSize.zero }
      return view.sizeThatFits(proposal)
    }

    func placeSubviews(
      in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()
    ) {
      guard let view = subviews.first,
        let width = proposal.width
      else { return }

      view.place(
        at: bounds.origin,
        proposal: ProposedViewSize(width: percent / 100 * width, height: proposal.height)
      )
    }
  }
}

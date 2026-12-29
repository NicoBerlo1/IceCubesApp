import SwiftUI

// Self-contained preview of the confirmed-vote handling in e20d97b.
// The in-memory poll supplies the responses normally returned by Mastodon.
@main
struct PollPreviewApp: App {
  var body: some Scene {
    WindowGroup { PollPreview() }
  }
}

private struct PollPreview: View {
  @State private var viewModel = PollState(poll: Poll(multiple: false))

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text("Sondage").font(.title2).bold()
        HStack {
          Button("Choix simple") { viewModel = PollState(poll: Poll(multiple: false)) }
          Button("Choix multiple") { viewModel = PollState(poll: Poll(multiple: true)) }
        }
        .buttonStyle(.bordered)
        Divider()
        Text("Quand lisez-vous votre fil ?").font(.headline)
        Text(viewModel.poll.multiple ? "Plusieurs réponses possibles" : "Une seule réponse")
          .font(.subheadline)
          .foregroundColor(.secondary)

        ForEach(viewModel.poll.options.indices, id: \.self) { index in
          optionRow(index)
        }
        Text(footer).font(.footnote).foregroundColor(.secondary)

        if viewModel.canVote {
          Button("Voter") { submit() }
            .buttonStyle(.borderedProminent)
            .disabled(viewModel.votes.isEmpty)
          Button(viewModel.showResults ? "Masquer les résultats" : "Voir les résultats") {
            viewModel.previewResults.toggle()
          }
        }
        if !viewModel.poll.expired {
          Button("Clore le sondage") { close() }
            .buttonStyle(.bordered)
        }
        if viewModel.hasVoted {
          Text("✓ Votre vote").foregroundColor(.blue)
        }
        Divider()
        Button("Recommencer") {
          viewModel = PollState(poll: Poll(multiple: viewModel.poll.multiple))
        }
      }
      .padding()
    }
  }

  private var footer: String {
    let count = viewModel.poll.votersCount
    return viewModel.poll.expired ? "\(count) participants · Terminé" : "\(count) participants · En cours"
  }

  private func optionRow(_ index: Int) -> some View {
    let option = viewModel.poll.options[index]
    let isInteractive = viewModel.canVote
    let selected = isInteractive
      ? viewModel.votes.contains(index) : viewModel.confirmedVotes.contains(index)
    return HStack {
      if isInteractive {
        Button {
          viewModel.handleSelection(index)
        } label: {
          HStack {
            Text(selected ? "●" : "○").font(.title2)
            Text(option.title)
            Spacer()
          }
          .frame(minHeight: 44)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      } else {
        if !viewModel.confirmedVotes.isEmpty {
          Text("✓").bold().foregroundColor(.blue).opacity(selected ? 1 : 0)
        }
        Text(option.title)
        Spacer()
      }
      if viewModel.showResults {
        Text("\(option.votes * 100 / viewModel.poll.votersCount)%").bold()
      }
    }
    .padding(.horizontal, 12)
    .frame(minHeight: 48)
    .background(Color.blue.opacity(0.10))
    .cornerRadius(10)
  }

  private func submit() {
    guard viewModel.canVote, !viewModel.votes.isEmpty else { return }
    let submitted = viewModel.votes
    var response = viewModel.poll
    response.voted = true
    response.ownVotes = submitted
    response.votersCount += 1
    for index in submitted { response.options[index].votes += 1 }
    viewModel.apply(response, submittedVotes: submitted)
  }

  private func close() {
    var response = viewModel.poll
    response.expired = true
    // Exercise refreshes where the server omits own_votes.
    response.ownVotes = nil
    viewModel.apply(response)
  }
}

private struct Poll {
  struct Option {
    let title: String
    var votes: Int
  }

  let id = "poll"
  let multiple: Bool
  var expired = false
  var voted: Bool? = false
  var ownVotes: [Int]?
  var votersCount = 10
  var options = [
    Option(title: "Le matin", votes: 5),
    Option(title: "Dans la journée", votes: 3),
    Option(title: "Le soir", votes: 2),
  ]
}

// StatusPollViewModel's local state and transitions. SwiftUI observes this value
// via @State, without requiring the Observation macro or the networking client.
private struct PollState {
  private(set) var poll: Poll
  private(set) var votes: [Int] = []
  private(set) var confirmedVotes: [Int]
  var previewResults = false

  var hasVoted: Bool { poll.voted == true || !confirmedVotes.isEmpty }
  var canVote: Bool { !poll.expired && poll.voted == false && confirmedVotes.isEmpty }
  var showResults: Bool { poll.expired || hasVoted || previewResults }

  init(poll: Poll) {
    self.poll = poll
    confirmedVotes = poll.ownVotes ?? []
  }

  mutating func apply(_ updated: Poll, submittedVotes: [Int]? = nil) {
    guard updated.id == poll.id else { return }
    let sameOptions = updated.options.map(\.title) == poll.options.map(\.title)
    if !sameOptions {
      confirmedVotes = []
      votes = []
    }
    poll = updated

    // own_votes is optional. Only a successful submission can turn a draft into a vote.
    if let ownVotes = updated.ownVotes, !ownVotes.isEmpty {
      confirmedVotes = ownVotes
    } else if updated.voted == false {
      confirmedVotes = []
    } else if let submittedVotes, sameOptions {
      confirmedVotes = submittedVotes
    }
    if !canVote { votes = [] }
  }

  mutating func handleSelection(_ pollIndex: Int) {
    guard canVote else { return }
    if poll.multiple {
      if let voterIndex = votes.firstIndex(of: pollIndex) {
        votes.remove(at: voterIndex)
      } else {
        votes.append(pollIndex)
      }
    } else {
      votes = [pollIndex]
    }
  }
}

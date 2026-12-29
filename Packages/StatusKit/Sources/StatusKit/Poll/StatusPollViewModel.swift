import Models
import NetworkClient
import OSLog
import Observation
import SwiftUI

@MainActor
@Observable public class StatusPollViewModel {
  private static let logger = Logger(subsystem: "com.icecubesapp", category: "poll")

  public var client: MastodonClient?
  public var instance: Instance?

  private(set) var poll: Poll
  private(set) var votes: [Int] = []
  private(set) var confirmedVotes: [Int]
  private(set) var isSubmitting = false
  var previewResults = false

  var hasVoted: Bool { poll.voted == true || !confirmedVotes.isEmpty }
  var canVote: Bool { !poll.expired && poll.voted == false && confirmedVotes.isEmpty }
  var showResults: Bool { poll.expired || hasVoted || previewResults }

  public init(poll: Poll) {
    self.poll = poll
    confirmedVotes = poll.ownVotes ?? []
  }

  func apply(_ updated: Poll, submittedVotes: [Int]? = nil) {
    guard updated.id == poll.id else { return }
    let sameOptions = updated.options.map(\.title) == poll.options.map(\.title)
    if !sameOptions {
      confirmedVotes = []
      votes = []
    }
    // Poll equality only compares IDs, so a change in results or expiry needs a notification.
    withMutation(keyPath: \.poll) { poll = updated }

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

  public func fetchPoll() async {
    guard let client else { return }
    let previousVotes = confirmedVotes
    do {
      let updated: Poll = try await client.get(endpoint: Polls.poll(id: poll.id))
      guard !Task.isCancelled, self.client == client, !isSubmitting,
        previousVotes == confirmedVotes
      else { return }
      apply(updated)
    } catch {
      guard !Task.isCancelled else { return }
      Self.logger.error("Could not refresh poll results: \(error.localizedDescription)")
    }
  }

  public func postVotes() async {
    guard let client, canVote, !votes.isEmpty, !isSubmitting else { return }
    let submittedVotes = votes
    isSubmitting = true
    defer { isSubmitting = false }
    do {
      let updated: Poll = try await client.post(
        endpoint: Polls.vote(id: poll.id, votes: submittedVotes))
      guard self.client == client else { return }
      withAnimation {
        apply(updated, submittedVotes: submittedVotes)
      }
    } catch {
      Self.logger.error("Could not submit poll vote: \(error.localizedDescription)")
    }
  }

  public func handleSelection(_ pollIndex: Int) {
    guard canVote, !isSubmitting else { return }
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

import Foundation
import Models
import Observation
@testable import StatusKit
import Testing

@MainActor
@Suite
struct StatusPollViewModelTests {
  @Test(arguments: [false, true])
  func showsExistingSingleVoteImmediately(expired: Bool) throws {
    let poll = try makePoll(expired: expired, voted: true, ownVotes: "[1]", multiple: false)
    let model = StatusPollViewModel(poll: poll)

    #expect(model.confirmedVotes == [1])
    #expect(model.votes.isEmpty)
    #expect(!model.canVote)
    #expect(model.showResults)
  }

  @Test
  func preservesConfirmedMultipleVotesWhenExpiredResponseOmitsOwnVotes() throws {
    let original = try makePoll(expired: false, voted: true, ownVotes: "[0,2]", multiple: true)
    let model = StatusPollViewModel(poll: original)
    let expired = try makePoll(expired: true, voted: true, ownVotes: nil, multiple: true)

    model.apply(expired)

    #expect(model.confirmedVotes == [0, 2])
    #expect(model.votes.isEmpty)
    #expect(!model.canVote)
    #expect(model.showResults)
  }

  @Test
  func closingTheSamePollUpdatesObservers() async throws {
    let active = try makePoll(expired: false, voted: true, ownVotes: "[1]", multiple: false)
    let closed = try makePoll(expired: true, voted: true, ownVotes: "[1]", multiple: false)
    let model = StatusPollViewModel(poll: active)

    await confirmation("Poll closure is observable with the same ID and votes") { changed in
      withObservationTracking {
        _ = model.poll.expired
      } onChange: {
        changed()
      }
      model.apply(closed)
    }
    #expect(model.poll.expired)
  }

  @Test
  func updatedConfirmedVotesOverrideDraft() throws {
    let original = try makePoll(expired: false, voted: false, ownVotes: nil, multiple: true)
    let model = StatusPollViewModel(poll: original)
    model.handleSelection(2)
    let updated = try makePoll(expired: false, voted: true, ownVotes: "[0]", multiple: true)

    model.apply(updated)

    #expect(model.confirmedVotes == [0])
    #expect(model.votes.isEmpty)
    #expect(model.showResults)
  }

  @Test
  func expirationDoesNotConfirmDraft() throws {
    let original = try makePoll(expired: false, voted: false, ownVotes: nil, multiple: false)
    let model = StatusPollViewModel(poll: original)
    model.handleSelection(1)
    let expired = try makePoll(expired: true, voted: false, ownVotes: nil, multiple: false)

    model.apply(expired)

    #expect(model.confirmedVotes.isEmpty)
    #expect(model.votes.isEmpty)
    #expect(!model.canVote)
  }

  @Test
  func successfulSubmissionConfirmsSubmittedVotesWithoutOwnVotes() throws {
    let original = try makePoll(expired: false, voted: false, ownVotes: nil, multiple: true)
    let model = StatusPollViewModel(poll: original)
    model.handleSelection(1)
    let response = try makePoll(expired: false, voted: true, ownVotes: nil, multiple: true)

    model.apply(response, submittedVotes: [1])

    #expect(model.confirmedVotes == [1])
    #expect(model.votes.isEmpty)
    #expect(!model.canVote)
    #expect(model.showResults)
  }

  private func makePoll(
    expired: Bool,
    voted: Bool,
    ownVotes: String?,
    multiple: Bool
  ) throws -> Poll {
    let ownVotesJSON = ownVotes.map { "\"own_votes\":\($0)," } ?? ""
    let json = """
    {
      "id": "poll-1",
      "expires_at": null,
      "expired": \(expired),
      "multiple": \(multiple),
      "votes_count": 3,
      "voters_count": 3,
      "voted": \(voted),
      \(ownVotesJSON)
      "options": [
        { "title": "First", "votes_count": 1 },
        { "title": "Second", "votes_count": 2 },
        { "title": "Third", "votes_count": 0 }
      ]
    }
    """
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return try decoder.decode(Poll.self, from: Data(json.utf8))
  }
}

import Foundation
import Testing

@testable import VeraHub

/// The log never contains the `userId`, and names a failed background send as every VeraHub SDK
/// does.
@Suite struct LogTests {
  private static let userId = "user-48151623"

  /// A `user-mismatch` whose server-written text quotes the `userId`.
  private static func mismatch() throws -> Answer {
    var problem = json(fixture("problems/user-mismatch")) as! [String: Any]
    problem["detail"] = "The token belongs to another user than \(userId)."
    return Answer(status: 403, body: try JSONSerialization.data(withJSONObject: problem))
  }

  @Test func aConsentRefusedForAnotherUserIsLoggedWithoutTheUserId() async throws {
    let api = FakeAPI()
    api.on("PUT", "/v1/me/consent", try Self.mismatch())
    let log = LogLines()
    let client = makeClient(api, userId: Self.userId, log: log)
    defer { client.signOut() }

    let line =
      "Sending the consent failed; it is sent again later: HTTP 403 user-mismatch [request req-1]"
    await eventually("the failed consent's log line") { log.lines.contains(line) }

    #expect(log.lines.filter { $0.contains(Self.userId) } == [])
  }

  @Test func viewsRefusedForAnotherUserAreLoggedWithoutTheUserId() async throws {
    let api = FakeAPI()
    api.on("POST", "/v1/me/events", try Self.mismatch())
    api.on("GET", "/v1/me/categories", try Self.mismatch())
    let log = LogLines()
    let harness = ViewHarness(api: api, userId: Self.userId, log: log)
    defer { harness.client.signOut() }

    let offer = try await harness.feed()[0]
    let error = await veraHubError { try await harness.client.categories() }
    #expect(error?.kind == .userMismatch)
    harness.client.offerBecameVisible(offer)
    await harness.timersWaiting(2)
    await harness.pass(6)

    let line = "Sending 1 offer views failed: HTTP 403 user-mismatch [request req-4]"
    await eventually("the failed views' log line") { log.lines.contains(line) }
    #expect(log.lines.filter { $0.contains(Self.userId) } == [])
  }

  @Test func anErrorOfTheTokenCallbackIsLoggedByItsTypeOnly() async throws {
    struct BackendError: Error { let url: String }
    let log = LogLines()
    let client = makeClient(
      FakeAPI(), userId: Self.userId, log: log,
      tokenCallback: { throw BackendError(url: "https://backend.invalid/token?user=\($0)") })
    defer { client.signOut() }

    await eventually("the failed consent's log line") { !log.lines.isEmpty }

    #expect(
      log.lines == [
        "Sending the consent failed; it is sent again later: the token callback threw BackendError"
      ])
  }
}

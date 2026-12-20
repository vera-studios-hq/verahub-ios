import Foundation
import Testing

@testable import VeraHub

/// An unreadable answer is named by what could not be read, never by a value from it: the log and
/// the error stay free of codes and comments however the answer is malformed.
@Suite struct UnreadableAnswerTests {
  // Short enough to show up whole in a parser's text around an error.
  private static let marker = "SECRET"
  private static let couponCodeId = "019a8f2e-7c41-7d30-9b5e-3f0c2a6d8e14"
  private static let reportsPath = "/v1/me/coupon-codes/\(couponCodeId)/reports"

  struct Case: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let method: String
    let path: String
    let status: Int
    let body: String
    /// What the log and the error name instead.
    let reason: String
    let call: @Sendable (VeraHubClient) async throws -> Void
  }

  private static func text(_ name: String) -> String {
    String(decoding: fixture(name), as: UTF8.self)
  }

  private static func reveal(_ body: String, _ description: String, _ reason: String) -> Case {
    Case(
      testDescription: description, method: "POST", path: "/v1/me/coupon-codes", status: 201,
      body: body, reason: reason, call: { _ = try await $0.reveal(couponId: "c-1") })
  }

  private static func report(_ body: String, _ description: String, _ reason: String) -> Case {
    Case(
      testDescription: description, method: "POST", path: reportsPath, status: 201, body: body,
      reason: reason,
      call: { _ = try await $0.reportCouponCode(couponCodeId: couponCodeId, comment: "a note") })
  }

  static let cases: [Case] = [
    reveal(
      text("responses/revealCoupon.201").replacingOccurrences(
        of: "\"ALPEN-7K4Q-92XD\",", with: "\"\(marker)\"x,"),
      "a syntax error right after a code", "it is not JSON"),
    reveal(
      text("responses/revealCoupon.201").replacingOccurrences(
        of: "\"ALPEN-7K4Q-92XD\",", with: "\(marker),"),
      "a code that is not a JSON string", "it is not JSON"),
    reveal(
      text("responses/revealCoupon.201").replacingOccurrences(
        of: "\"2027-03-31T21:59:59.000Z\",\n  \"expired\"", with: "\"\(marker)\",\n  \"expired\""),
      "a code in a date field", "expiresAt is not an RFC 3339 date-time"),
    report(
      text("responses/reportCouponCode.201").replacingOccurrences(
        of: "\"The shop says the code is not valid.\"", with: "\"my \(marker) note\"x"),
      "a syntax error right after a comment", "it is not JSON"),
    report(
      text("responses/reportCouponCode.201").replacingOccurrences(
        of: "\"2026-12-07T18:05:00.000Z\"", with: "\"my \(marker) note\""),
      "a comment in a date field", "createdAt is not an RFC 3339 date-time"),
    report(
      text("responses/reportCouponCode.201").replacingOccurrences(
        of: "\"019a9a41-5b20-7c83-8e1f-2d4b6c8a0f35\"", with: "[\"my \(marker) note\"]"),
      "a comment in a field of another type", "id is not a string"),
    report(
      text("responses/reportCouponCode.201").replacingOccurrences(
        of: "\"The shop says the code is not valid.\"", with: "{\"text\": \"my \(marker) note\"}"),
      "a comment field of another type", "comment is not a string"),
    report(
      "[\"my \(marker) note\"]", "an answer that is not an object", "the answer is not an object"),
    report("{\"comment\": x\(marker)}", "a comment the parser cannot read", "it is not JSON"),
  ]

  @Test(arguments: cases)
  func anUnreadableAnswerKeepsItsValuesOutOfTheLogAndTheError(_ answer: Case) async throws {
    let api = FakeAPI()
    api.on(answer.method, answer.path, Answer(status: answer.status, body: Data(answer.body.utf8)))
    let log = LogLines()
    let client = makeClient(api, log: log)

    let error = await veraHubError { try await answer.call(client) }

    #expect(error?.kind == .unexpected)
    let lines = log.lines.filter { $0.contains("cannot read the answer") }
    #expect(lines.count == 1)
    #expect(lines.first?.hasSuffix(": cannot read the answer: \(answer.reason)") == true)
    #expect(error?.message.hasSuffix(": \(answer.reason).") == true)
    let texts = log.lines + [error.map { "\($0)" } ?? "", error?.message ?? ""]
    #expect(texts.filter { $0.contains(Self.marker) } == [])
  }

  @Test func aSkippedListItemKeepsItsValuesOutOfTheLog() async throws {
    let list = Self.text("responses/listCouponCodes.200").replacingOccurrences(
      of: "\"revealedAt\": \"2026-11-23T09:30:00.000Z\"",
      with: "\"revealedAt\": \"\(Self.marker)\"")
    let api = FakeAPI()
    api.on("GET", "/v1/me/coupon-codes", Answer(status: 200, body: Data(list.utf8)))
    let log = LogLines()
    let client = makeClient(api, log: log)

    let codes = try await client.couponCodes().loadNext()

    #expect(codes.isEmpty)
    let skipped = log.lines.filter { $0.contains("Skipped an item") }
    #expect(
      skipped == [
        "Skipped an item of the coupon codes this SDK version cannot read: items[0].revealedAt is not an RFC 3339 date-time"
      ])
    #expect(log.lines.filter { $0.contains(Self.marker) } == [])
  }
}

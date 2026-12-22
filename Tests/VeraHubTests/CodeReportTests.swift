import Foundation
import Testing

@testable import VeraHub

@Suite struct CodeReportTests {
  private let couponCodeId = "019a8f2e-7c41-7d30-9b5e-3f0c2a6d8e14"
  private var reportsPath: String { "/v1/me/coupon-codes/\(couponCodeId)/reports" }

  private static func emoji(_ count: Int) -> String { String(repeating: "😀", count: count) }

  @Test func aReportWithACommentSendsItAndReadsTheReport() async throws {
    let api = FakeAPI()
    api.on(
      "POST", reportsPath, Answer(status: 201, body: fixture("responses/reportCouponCode.201")))
    let client = makeClient(api)

    let result = try await client.reportCouponCode(
      couponCodeId: couponCodeId, comment: "The shop says the code is not valid.")

    guard case .reported(let report) = result else {
      Issue.record("expected reported, got \(result)")
      return
    }
    #expect(report.id == "019a9a41-5b20-7c83-8e1f-2d4b6c8a0f35")
    #expect(report.couponCodeId == couponCodeId)
    #expect(report.comment == "The shop says the code is not valid.")
    #expect(report.createdAt == date("2026-12-07T18:05:00.000Z"))
    #expect(report.nextReportAt == date("2026-12-08T18:05:00.000Z"))
    let sent = try #require(api.received("POST", reportsPath).first)
    #expect(
      sent.bodyJSON as NSDictionary == json(fixture("requests/reportCouponCode")) as! NSDictionary)
    #expect(sent.query.isEmpty)
  }

  // The fake API refuses a body the spec does not take, so each of these is one VeraHub stores.
  @Test(
    arguments: [
      ("a\r\nb\rc\nd", "a\nb\nc\nd"),
      ("a\tb\u{0}c\u{7F}d\u{85}e", "a b c d e"),
      ("\(emoji(499))\r\nend", "\(emoji(499))\n"),
      ("\(emoji(498))\u{A0}\n", "\(emoji(498))\u{A0}\n"),
    ] as [(String, String)])
  func aCommentIsSentAsVeraHubTakesIt(typed: String, sent: String) async throws {
    let api = FakeAPI()
    api.on(
      "POST", reportsPath, Answer(status: 201, body: fixture("responses/reportCouponCode.201")))
    _ = try await makeClient(api).reportCouponCode(couponCodeId: couponCodeId, comment: typed)
    let body = try #require(api.received("POST", reportsPath).first).bodyJSON
    let comment = try #require(body["comment"] as? String)
    // Compared by scalars: Swift's `==` takes canonically equivalent texts as equal.
    #expect(Array(comment.unicodeScalars) == Array(sent.unicodeScalars))
  }

  @Test func aReportWithoutACommentSendsAnEmptyObject() async throws {
    let api = FakeAPI()
    var answer = json(fixture("responses/reportCouponCode.201")) as! [String: Any]
    answer.removeValue(forKey: "comment")
    let body = try JSONSerialization.data(withJSONObject: answer)
    api.on("POST", reportsPath, Answer(status: 201, body: body))
    let client = makeClient(api)
    let couponCode = try await couponCodeFromFixture(client, api)

    let result = try await client.reportCouponCode(couponCode)

    #expect(result.report?.comment == nil)
    #expect(
      api.received("POST", reportsPath).map { $0.body.map { String(decoding: $0, as: UTF8.self) } }
        == ["{}"])
  }

  @Test func aCodeReportedWithinADayIsAResultWithWhenItCanBeReportedAgain() async throws {
    let api = FakeAPI()
    api.on("POST", reportsPath, .problem("already-reported"))
    let result = try await makeClient(api).reportCouponCode(couponCodeId: couponCodeId)
    #expect(result == .alreadyReported(nextReportAt: date("2026-12-08T18:05:00.000Z")))
    #expect(result.report == nil)
  }

  @Test func anExpiredCodeIsAResult() async throws {
    let api = FakeAPI()
    api.on("POST", reportsPath, .problem("coupon-code-expired"))
    #expect(try await makeClient(api).reportCouponCode(couponCodeId: couponCodeId) == .expired)
  }

  @Test func aCodeTheUserDoesNotHoldIsCouponCodeNotFound() async throws {
    let api = FakeAPI()
    api.on("POST", "/v1/me/coupon-codes/cc-1/reports", .problem("coupon-code-not-found"))
    let client = makeClient(api)
    #expect(
      await veraHubError { try await client.reportCouponCode(couponCodeId: "cc-1") }?.kind
        == .couponCodeNotFound)
    // An id no coupon code can have is not sent.
    for id in ["", ".", "..", String(repeating: "a", count: 65)] {
      #expect(
        await veraHubError { try await client.reportCouponCode(couponCodeId: id) }?.kind
          == .couponCodeNotFound)
    }
    #expect(api.received.filter { $0.path.hasSuffix("/reports") }.count == 1)
  }

  @Test func anIdIsOneEncodedPathSegment() async throws {
    let api = FakeAPI()
    api.on("POST", "/v1/me/coupon-codes/a/b?c/reports", .problem("coupon-code-not-found"))
    let client = makeClient(api)
    _ = await veraHubError { try await client.reportCouponCode(couponCodeId: "a/b?c") }
    #expect(
      api.received.filter { $0.method == "POST" }.map(\.rawPath)
        == ["/v1/me/coupon-codes/a%2Fb%3Fc/reports"])
  }

  @Test func anAlreadyReportedAnswerWithoutItsTimeIsUnexpected() async throws {
    let api = FakeAPI()
    var problem = json(fixture("problems/already-reported")) as! [String: Any]
    problem.removeValue(forKey: "nextReportAt")
    let body = try JSONSerialization.data(withJSONObject: problem)
    api.on("POST", reportsPath, Answer(status: 409, body: body))
    let error = await veraHubError {
      try await makeClient(api).reportCouponCode(couponCodeId: couponCodeId)
    }
    #expect(error?.kind == .unexpected)
    #expect(error?.problemCode == "already-reported")
  }

  @Test func aConflictThisVersionDoesNotKnowIsNotAllowed() async throws {
    let api = FakeAPI()
    // A refusal code a later API version could answer, and a conflict without a readable code.
    let bodies = [
      #"{"type":"/problems/later","code":"later","title":"Conflict","status":409}"#,
      "<html>Conflict</html>",
    ]
    let answers = Locked(bodies)
    api.on("POST", reportsPath) { _ in
      Answer(status: 409, body: Data(answers.withLock { $0.removeFirst() }.utf8))
    }
    let client = makeClient(api)
    for _ in bodies {
      #expect(try await client.reportCouponCode(couponCodeId: couponCodeId) == .notAllowed)
    }
  }

  @Test func anotherRefusalStatusIsStillAnError() async throws {
    let api = FakeAPI()
    api.on("POST", reportsPath, .problem("request-invalid"))
    let error = await veraHubError {
      try await makeClient(api).reportCouponCode(couponCodeId: couponCodeId, comment: "ok")
    }
    #expect(error?.kind == .unexpected)
    #expect(error?.status == 400)
  }

  @Test func aCouponCodeReadsWhetherItCanBeReported() async throws {
    let api = FakeAPI()
    let client = makeClient(api)
    #expect(
      try await couponCodeFromFixture(client, api).codeReport
        == CodeReportState(isAllowed: true, nextReportAt: nil))

    var blocked = json(fixture("responses/getCouponCode.200")) as! [String: Any]
    blocked["codeReport"] = ["allowed": false, "nextReportAt": "2026-12-08T18:05:00.000Z"]
    api.on(
      "GET", "/v1/me/coupon-codes/blocked",
      Answer(status: 200, body: try JSONSerialization.data(withJSONObject: blocked)))
    let couponCode = try await client.couponCode(couponCodeId: "blocked")
    #expect(couponCode.codeReport?.isAllowed == false)
    #expect(couponCode.codeReport?.nextReportAt == date("2026-12-08T18:05:00.000Z"))
  }

  @Test func aCouponCodeWithoutCodeReportOrWithAnUnreadableOneStillReads() async throws {
    let api = FakeAPI()
    var without = json(fixture("responses/getCouponCode.200")) as! [String: Any]
    without.removeValue(forKey: "codeReport")
    var unreadable = without
    unreadable["codeReport"] = "yes"
    api.on(
      "GET", "/v1/me/coupon-codes/older",
      Answer(status: 200, body: try JSONSerialization.data(withJSONObject: without)))
    api.on(
      "GET", "/v1/me/coupon-codes/odd",
      Answer(status: 200, body: try JSONSerialization.data(withJSONObject: unreadable)))
    let client = makeClient(api)
    for id in ["older", "odd"] {
      let couponCode = try await client.couponCode(couponCodeId: id)
      #expect(couponCode.code == "ALPEN-7K4Q-92XD")
      #expect(couponCode.codeReport == nil)
    }
  }

  @Test func everyFixtureWithACouponCodeCarriesItsCodeReport() async throws {
    let api = FakeAPI()
    api.on("GET", "/v1/me/coupon-codes", .ok(json: lastPage("responses/listCouponCodes.200")))
    api.on("GET", "/v1/me/offers/o-1", .ok("responses/getOffer.200"))
    api.on(
      "POST", "/v1/me/coupon-codes",
      Answer(status: 201, body: fixture("responses/revealCoupon.201")))
    let client = makeClient(api)
    let allowed = CodeReportState(isAllowed: true, nextReportAt: nil)
    // The second is expired, so it cannot be reported.
    let expired = CodeReportState(isAllowed: false, nextReportAt: nil)
    #expect(try await client.couponCodes().loadNext().map(\.codeReport) == [allowed, expired])
    #expect(try await client.offerDetail(offerId: "o-1").couponCodes.map(\.codeReport) == [allowed])
    #expect(try await client.reveal(couponId: "c-1").couponCode?.codeReport == allowed)
  }

  private func couponCodeFromFixture(_ client: VeraHubClient, _ api: FakeAPI) async throws
    -> CouponCode
  {
    api.on("GET", "/v1/me/coupon-codes/\(couponCodeId)", .ok("responses/getCouponCode.200"))
    return try await client.couponCode(couponCodeId: couponCodeId)
  }
}

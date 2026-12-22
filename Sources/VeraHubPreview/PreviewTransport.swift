import Foundation
import VeraHub

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// Answers the client's requests as the publisher API would, from the fixtures, and keeps the
/// coupon codes the user reveals in memory.
final class PreviewTransport: Transport, @unchecked Sendable {
  typealias Object = [String: Any]

  private let reveal: VeraHubPreviewServer.RevealBehaviour
  private let report: VeraHubPreviewServer.CodeReportBehaviour
  private let latency: Double
  private let lock = NSLock()
  /// The user's coupon codes, newest first, as the coupon-code list carries them.
  private var couponCodes: [Object]
  private var views: [VeraHubPreviewServer.SentView] = []

  init(
    reveal: VeraHubPreviewServer.RevealBehaviour,
    report: VeraHubPreviewServer.CodeReportBehaviour, latency: Double,
    clock: @escaping @Sendable () -> Date
  ) {
    self.reveal = reveal
    self.report = report
    self.latency = latency
    self.clock = clock
    let now = clock()
    // A waiting period ends a month after the preview started, so it is always ahead, as a
    // deployment shows it only while the user waits.
    let nextRevealAt = now.addingTimeInterval(30 * 24 * 3600).formatted(Self.format)
    self.nextRevealAt = nextRevealAt
    // A sample coupon ends and a sample code expires a year after the preview started, so the
    // sample never shows an ended coupon or an expired code that says it is not expired. The
    // sample's expired code stays as it is.
    let later = now.addingTimeInterval(365 * 24 * 3600).formatted(Self.format)
    self.later = later
    couponCodes = (Self.fixture("responses/listCouponCodes.200")["items"] as! [Object]).map {
      var couponCode = Self.withPreviewCode($0)
      couponCode["coupon"] = Self.current(
        couponCode["coupon"] as! Object, endsAt: later, nextRevealAt: nextRevealAt)
      if couponCode["expiresAt"] != nil, couponCode["expired"] as? Bool != true {
        couponCode["expiresAt"] = later
      }
      switch report {
      case .succeed, .refusedAtReport: return couponCode
      case .notAllowed:
        couponCode["codeReport"] = Self.notAllowed
        return couponCode
      case .expired:
        if couponCode["expired"] as? Bool == true { return couponCode }
        return Self.expired(couponCode, at: now)
      }
    }
  }

  /// When the sample's coupons end and its codes expire.
  private let later: String
  /// When a coupon with a waiting period gives a new code.
  private let nextRevealAt: String
  /// The client's time, which reports and their 24-hour window go by.
  private let clock: @Sendable () -> Date

  var sentViews: [VeraHubPreviewServer.SentView] { lock.locked { views } }

  func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    if latency > 0 { try await Task.sleep(nanoseconds: UInt64(latency * 1_000_000_000)) }
    let url = request.url!
    let components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
    let path = components.path.split(separator: "/").map(String.init)
    let query = components.queryItems ?? []
    let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? Object }
    let (status, answer) = lock.locked {
      // As the API does, a request without the benefit kinds is refused.
      guard request.value(forHTTPHeaderField: "VeraHub-Benefit-Kinds") != nil else {
        return Self.problem("request-invalid")
      }
      reopenCodeReports()
      return route(request.httpMethod ?? "GET", Array(path.dropFirst(2)), query: query, body: body)
    }
    var headers = [
      "Content-Type": status < 400 ? "application/json" : "application/problem+json",
      "X-Request-Id": "preview-\(UUID().uuidString.prefix(8).lowercased())",
    ]
    if status == 429, case .rateLimited(let retryAfter) = reveal {
      // As a deployment sends it: whole seconds, at least 1; at most the day the client takes.
      let seconds = retryAfter.isNaN ? 1 : min(max(1, retryAfter), 86_400)
      headers["Retry-After"] = String(Int(seconds.rounded(.up)))
    }
    let response = HTTPURLResponse(
      url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    let data = try answer.map { try JSONSerialization.data(withJSONObject: $0) } ?? Data()
    return (data, response)
  }

  /// The answer to `method /v1/me/<path>`; called with the lock held.
  private func route(_ method: String, _ path: [String], query: [URLQueryItem], body: Object?)
    -> (Int, Object?)
  {
    // `offers/<offerId>` and `coupon-codes/<couponCodeId>` match as `offers/*` and so on.
    let id = path.count > 1 ? path[1] : ""
    let route =
      "\(method) "
      + (path.count > 1 ? [path[0], "*"] + path.dropFirst(2) : path).joined(separator: "/")
    switch route {
    case "GET offers":
      var list = Self.fixture("responses/listOffers.200")
      var items = Self.sampleOffers.map(offerNow)
      if let category = query.first(where: { $0.name == "category" })?.value {
        items = items.filter { offer in
          (offer["categories"] as! [Object]).contains { $0["key"] as? String == category }
        }
      }
      // A list's later pages keep the feed load of its first, as the API's do.
      let feedId = SamplePages.list(of: query) ?? UUID().uuidString.lowercased()
      guard
        let page = SamplePages.page(items, list: feedId, id: { $0["id"] as? String }, query: query)
      else { return Self.problem("cursor-invalid") }
      list["items"] = page.items
      list["feedId"] = feedId
      list["nextCursor"] = page.next
      return (200, list)

    case "GET offers/*":
      guard let offer = Self.sampleOffers.first(where: { $0["id"] as? String == id }) else {
        return Self.problem("offer-not-found")
      }
      var detail = offerNow(offer)
      detail["couponCodes"] = couponCodes.filter { ($0["offer"] as! Object)["id"] as? String == id }
      return (200, detail)

    case "GET categories":
      return (200, Self.fixture("responses/listCategories.200"))

    case "GET coupon-codes":
      guard
        let page = SamplePages.page(
          couponCodes, list: "coupon-codes", id: { $0["id"] as? String }, query: query)
      else { return Self.problem("cursor-invalid") }
      var list: Object = ["items": page.items]
      list["nextCursor"] = page.next
      return (200, list)

    case "GET coupon-codes/*":
      guard let couponCode = couponCodes.first(where: { $0["id"] as? String == id }) else {
        return Self.problem("coupon-code-not-found")
      }
      return (200, couponCode)

    case "POST coupon-codes":
      guard let couponId = body?["couponId"] as? String else {
        return Self.problem("request-invalid")
      }
      return revealCoupon(couponId)

    case "POST coupon-codes/*/reports":
      // As the API checks it, before the coupon code: a string of at most 500 code points as
      // sent, whose only control character is the line feed.
      let comment = body?["comment"]
      guard comment == nil || (comment as? String).map(Self.isValidComment) == true else {
        return Self.problem("request-invalid")
      }
      return reportCouponCode(id, comment: comment as? String)

    case "PUT consent":
      guard let analytics = body?["analytics"] as? Bool,
        let personalisation = body?["personalisation"] as? Bool
      else { return Self.problem("request-invalid") }
      return (
        200,
        [
          "analytics": analytics, "personalisation": personalisation,
          "updatedAt": Self.now(),
        ]
      )

    case "POST events":
      for event in body?["events"] as? [Object] ?? []
      where event["name"] as? String == "offerViewed" {
        let properties = event["properties"] as? [String: String] ?? [:]
        guard let offerId = properties["offerId"], let feedId = properties["feedId"] else {
          continue
        }
        let occurredAt = (event["occurredAt"] as? String).flatMap(Self.date) ?? Date()
        views.append(
          VeraHubPreviewServer.SentView(offerId: offerId, feedId: feedId, occurredAt: occurredAt))
      }
      return (204, nil)

    default:
      return (404, ["type": "about:blank", "title": "Not Found", "status": 404])
    }
  }

  private func revealCoupon(_ couponId: String) -> (Int, Object?) {
    let isAsked = { (coupon: Object) in coupon["id"] as? String == couponId }
    guard
      let offer = Self.sampleOffers.first(where: {
        ($0["coupons"] as! [Object]).contains(where: isAsked)
      }), let coupon = (offer["coupons"] as! [Object]).first(where: isAsked)
    else { return Self.problem("coupon-not-found") }
    // The reveal limit counts before anything else, as on a deployment.
    if case .rateLimited = reveal { return Self.problem("rate-limited") }
    // As the API answers: the code the user holds of the coupon, whatever has happened to the
    // coupon since; in the preview it always blocks a new one, as no waiting period of the sample
    // ends.
    if let held = couponCodes.first(where: {
      ($0["coupon"] as! Object)["id"] as? String == couponId
    }) {
      return (200, held)
    }
    if case .unavailable(let reason) = reveal {
      switch reason {
      case .soldOut: return Self.problem("sold-out")
      case .quotaReached: return Self.problem("quota-reached")
      case .notAvailable: return Self.problem("not-available")
      // A refusal this SDK version does not know, as a later API version could answer.
      case .other: return (409, Self.unknownConflict)
      }
    }
    let sample = Self.fixture("responses/revealCoupon.201")
    let sampleCoupon = sample["coupon"] as! Object
    var couponCode = Self.withPreviewCode(sample)
    couponCode["id"] = UUID().uuidString.lowercased()
    couponCode["revealedAt"] = Self.now()
    couponCode["expiresAt"] = later
    couponCode["clickOut"] = coupon["clickOut"]
    // A new code is the user's for good, except of the coupon the sample's reveal is of: that one
    // gives another code after a waiting period.
    var source = coupon
    source.removeValue(forKey: "clickOut")
    if isAsked(sampleCoupon) { source["nextRevealAt"] = sampleCoupon["nextRevealAt"] }
    couponCode["coupon"] = Self.current(source, endsAt: later, nextRevealAt: nextRevealAt)
    couponCode["offer"] = ["id": offer["id"]!, "listed": true, "brand": offer["brand"]!]
    if report == .notAllowed { couponCode["codeReport"] = Self.notAllowed }
    couponCodes.insert(couponCode, at: 0)
    return (201, couponCode)
  }

  /// A code report as a deployment answers it: once per coupon code in 24 hours, not for an
  /// expired one; the coupon code's `codeReport` then says when it can be reported again.
  private func reportCouponCode(_ id: String, comment: String?) -> (Int, Object?) {
    guard let index = couponCodes.firstIndex(where: { $0["id"] as? String == id }) else {
      return Self.problem("coupon-code-not-found")
    }
    if couponCodes[index]["expired"] as? Bool == true {
      return Self.problem("coupon-code-expired")
    }
    switch report {
    case .succeed, .expired: break
    // A refusal this SDK version does not know, as a later API version could answer.
    case .notAllowed, .refusedAtReport(.notAllowed): return (409, Self.unknownConflict)
    // The code expired after the screen loaded it, so it now shows as expired.
    case .refusedAtReport(.expired):
      couponCodes[index] = Self.expired(couponCodes[index], at: clock())
      return Self.problem("coupon-code-expired")
    }
    let now = clock()
    if let blocked = (couponCodes[index]["codeReport"] as? Object)?["nextReportAt"] as? String,
      let until = Self.date(blocked), until > now
    {
      var problem = Self.fixture("problems/already-reported")
      problem["nextReportAt"] = blocked
      return (409, problem)
    }
    let nextReportAt = Self.format.format(now.addingTimeInterval(24 * 3600))
    couponCodes[index]["codeReport"] = ["allowed": false, "nextReportAt": nextReportAt]
    var stored: Object = [
      "id": UUID().uuidString.lowercased(), "couponCodeId": id,
      "createdAt": Self.format.format(now), "nextReportAt": nextReportAt,
    ]
    // Stored trimmed, and an empty or blank comment as none.
    if let comment = comment?.trimmingCharacters(in: .whitespacesAndNewlines), !comment.isEmpty {
      stored["comment"] = comment
    }
    return (201, stored)
  }

  /// Turns each coupon code whose report window has passed reportable again, as a deployment
  /// shows it; called with the lock held.
  private func reopenCodeReports() {
    let now = clock()
    for index in couponCodes.indices {
      guard let until = (couponCodes[index]["codeReport"] as? Object)?["nextReportAt"] as? String,
        let date = Self.date(until), date <= now
      else { continue }
      couponCodes[index]["codeReport"] = ["allowed": true]
    }
  }

  /// A coupon code's `codeReport` when it cannot be reported, with no time to try again.
  private static var notAllowed: Object { ["allowed": false] }

  /// `couponCode` expired at `date`, as a deployment shows an expired code: it cannot be reported.
  private static func expired(_ couponCode: Object, at date: Date) -> Object {
    var couponCode = couponCode
    couponCode["expiresAt"] = format.format(date)
    couponCode["expired"] = true
    couponCode["codeReport"] = notAllowed
    return couponCode
  }

  private static func isValidComment(_ comment: String) -> Bool {
    comment.unicodeScalars.count <= 500
      && comment.unicodeScalars.allSatisfy { scalar in
        scalar == "\n" || !(0x00...0x1F ~= scalar.value || 0x7F...0x9F ~= scalar.value)
      }
  }

  /// An offer as it stands for the user: a coupon they hold a code of waits until
  /// `nextRevealAt`, one they hold none of answers at once.
  private func offerNow(_ offer: Object) -> Object {
    var offer = offer
    let held = Set(couponCodes.compactMap { ($0["coupon"] as! Object)["id"] as? String })
    offer["coupons"] = (offer["coupons"] as! [Object]).map { coupon in
      var coupon = Self.current(coupon, endsAt: later, nextRevealAt: nextRevealAt)
      coupon.removeValue(forKey: "nextRevealAt")
      guard let id = coupon["id"] as? String, held.contains(id) else { return coupon }
      let heldCoupon = couponCodes.first { ($0["coupon"] as! Object)["id"] as? String == id }
      coupon["nextRevealAt"] = (heldCoupon?["coupon"] as? Object)?["nextRevealAt"]
      return coupon
    }
    return offer
  }

  /// `coupon` with its end and its waiting period, if it has them, at these times.
  private static func current(_ coupon: Object, endsAt: String, nextRevealAt: String) -> Object {
    var coupon = coupon
    if coupon["endsAt"] != nil { coupon["endsAt"] = endsAt }
    if coupon["nextRevealAt"] != nil { coupon["nextRevealAt"] = nextRevealAt }
    return coupon
  }

  /// The offers of the sample's list, which every other route of the preview answers from too.
  private static var sampleOffers: [Object] {
    fixture("responses/listOffers.200")["items"] as! [Object]
  }

  /// A refusal of a reveal or a report with a code no SDK version knows yet.
  private static var unknownConflict: Object {
    [
      "type": "/problems/preview-conflict", "code": "preview-conflict", "title": "Conflict",
      "status": 409, "detail": "The preview answers a refusal this SDK version does not know.",
    ]
  }

  /// `couponCode` with its code replaced by a visibly fake one.
  private static func withPreviewCode(_ couponCode: Object) -> Object {
    var couponCode = couponCode
    let letters = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    couponCode["code"] = "PREVIEW-" + String((0..<4).map { _ in letters.randomElement()! })
    return couponCode
  }

  private static func fixture(_ name: String) -> Object {
    try! JSONSerialization.jsonObject(with: Data(fixtures[name]!.utf8)) as! Object
  }

  private static func problem(_ code: String) -> (Int, Object?) {
    let problem = fixture("problems/\(code)")
    return (problem["status"] as! Int, problem)
  }

  private static let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
  private static func now() -> String { format.format(Date()) }
  private static func date(_ text: String) -> Date? { try? format.parse(text) }
}

extension NSLock {
  /// `withLock`, which needs iOS 16.
  func locked<Result>(_ body: () throws -> Result) rethrows -> Result {
    lock()
    defer { unlock() }
    return try body()
  }
}

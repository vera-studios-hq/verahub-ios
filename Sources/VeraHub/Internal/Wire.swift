import Foundation

// The JSON of the publisher API, kept apart from the public types so this layer can change, or be
// generated, without changing what apps see. Unknown fields are ignored; requests carry only the
// fields the spec names, and leave an optional field out rather than sending null.

struct WireImage: Decodable {
  let url: URL
  let width: Int
  let height: Int

  var model: RemoteImage { RemoteImage(url: url, width: width, height: height) }
}

struct WireBrand: Decodable {
  let name: String
  let logo: WireImage
  let logoWide: WireImage?

  private enum CodingKeys: String, CodingKey { case name, logo, logoWide }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    name = try container.decode(String.self, forKey: .name)
    logo = try container.decode(WireImage.self, forKey: .logo)
    // An optional image this device cannot read is left out, as if it had none.
    logoWide = (try? container.decodeIfPresent(WireImage.self, forKey: .logoWide)) ?? nil
  }

  var model: Brand { Brand(name: name, logo: logo.model, logoWide: logoWide?.model) }
}

struct WireOfferImages: Decodable {
  let wide: WireImage
  let square: WireImage
  let tall: WireImage

  var model: OfferImages { OfferImages(wide: wide.model, square: square.model, tall: tall.model) }
}

struct WireOfferCategory: Decodable {
  let key: String
  let name: String
}

struct WireClickOut: Decodable {
  let url: URL

  var model: ClickOut { ClickOut(url: url) }
}

/// A coupon's `revealsNewCode`. A VeraHub that does not state it yet answers as in 0.3: whatever is
/// not waiting may give a new code.
private func newCodeRevealed(_ stated: Bool?, nextRevealAt: Date?) -> Bool {
  stated ?? (nextRevealAt == nil)
}

struct WireCoupon: Decodable {
  let id: String
  let title: String
  let valueText: String
  let conditions: String?
  let endsAt: Date?
  let nextRevealAt: Date?
  let revealsNewCode: Bool?
  let clickOut: WireClickOut

  func model(feed: FeedLoad?) -> Coupon {
    Coupon(
      id: id, title: title, valueText: valueText, conditions: conditions, endsAt: endsAt,
      nextRevealAt: nextRevealAt,
      revealsNewCode: newCodeRevealed(revealsNewCode, nextRevealAt: nextRevealAt),
      clickOut: clickOut.model, feed: feed)
  }
}

/// An offer, in the list and as the detail's own fields.
struct WireOffer: Decodable {
  let id: String
  let brand: WireBrand
  let valueText: String
  let title: String
  let subline: String?
  let description: String
  let images: WireOfferImages
  let categories: [WireOfferCategory]
  let coupons: [Lossy<WireCoupon>]

  func model(feed: FeedLoad?, log: Log) -> Offer {
    Offer(
      id: id, brand: brand.model, valueText: valueText, title: title, subline: subline,
      description: description, images: images.model,
      categories: categories.map { OfferCategory(key: $0.key, name: $0.name) },
      coupons: coupons.readable("an offer's coupons", log: log).map { $0.model(feed: feed) },
      feed: feed)
  }
}

/// One item of a list, or why this SDK version cannot read it: one unreadable item does not
/// fail its page.
struct Lossy<Item: Decodable>: Decodable {
  let item: Item?
  let failure: String?

  init(from decoder: any Decoder) throws {
    do {
      item = try Item(from: decoder)
      failure = nil
    } catch {
      item = nil
      failure = JSON.unreadable(error)
    }
  }
}

extension Array {
  /// The items that could be read, logging those that could not.
  func readable<Item>(_ list: String, log: Log) -> [Item] where Element == Lossy<Item> {
    for failure in compactMap(\.failure) {
      log.error("Skipped an item of \(list) this SDK version cannot read: \(failure)")
    }
    return compactMap(\.item)
  }
}

struct WireOfferList: Decodable {
  let items: [Lossy<WireOffer>]
  let feedId: String
  let nextCursor: String?
}

struct WireCategory: Decodable {
  let key: String
  let name: String
  let offerCount: Int

  var model: CategorySummary { CategorySummary(key: key, name: name, offerCount: offerCount) }
}

struct WireCategoryList: Decodable {
  let items: [Lossy<WireCategory>]
}

struct WireOfferDetail: Decodable {
  let offer: WireOffer
  let couponCodes: [Lossy<WireCouponCode>]

  private enum CodingKeys: String, CodingKey { case couponCodes }

  init(from decoder: any Decoder) throws {
    // The detail is the offer's own fields with the user's coupon codes beside them.
    offer = try WireOffer(from: decoder)
    couponCodes = try decoder.container(keyedBy: CodingKeys.self)
      .decode([Lossy<WireCouponCode>].self, forKey: .couponCodes)
  }

  func model(feed: FeedLoad?, log: Log) -> OfferDetail {
    OfferDetail(
      offer: offer.model(feed: feed, log: log),
      couponCodes: couponCodes.readable("an offer's coupon codes", log: log).map(\.model))
  }
}

struct WireCouponCode: Decodable {
  struct Coupon: Decodable {
    let id: String
    let title: String
    let valueText: String
    let conditions: String?
    let endsAt: Date?
    let nextRevealAt: Date?
    let revealsNewCode: Bool?
  }

  struct Offer: Decodable {
    let id: String
    let listed: Bool
    let brand: WireBrand
  }

  let id: String
  let code: String
  let revealedAt: Date
  let expiresAt: Date?
  let expired: Bool
  let clickOut: WireClickOut
  let coupon: Coupon
  let offer: Offer
  /// Lossy, so a coupon code whose `codeReport` this SDK version cannot read still shows.
  let codeReport: Lossy<WireCodeReportState>?

  var model: CouponCode {
    CouponCode(
      id: id, code: code, revealedAt: revealedAt, expiresAt: expiresAt, isExpired: expired,
      clickOut: clickOut.model,
      coupon: CouponCodeCoupon(
        id: coupon.id, title: coupon.title, valueText: coupon.valueText,
        conditions: coupon.conditions, endsAt: coupon.endsAt, nextRevealAt: coupon.nextRevealAt,
        revealsNewCode: newCodeRevealed(coupon.revealsNewCode, nextRevealAt: coupon.nextRevealAt)),
      offer: CouponCodeOffer(id: offer.id, isListed: offer.listed, brand: offer.brand.model),
      codeReport: codeReport?.item?.model)
  }
}

struct WireCodeReportState: Decodable {
  let allowed: Bool
  let nextReportAt: Date?

  var model: CodeReportState { CodeReportState(isAllowed: allowed, nextReportAt: nextReportAt) }
}

struct WireCodeReport: Decodable {
  let id: String
  let couponCodeId: String
  let comment: String?
  let createdAt: Date
  let nextReportAt: Date

  var model: CodeReport {
    CodeReport(
      id: id, couponCodeId: couponCodeId, comment: comment, createdAt: createdAt,
      nextReportAt: nextReportAt)
  }
}

struct WireCodeReportRequest: Encodable, Sendable {
  let comment: String?

  /// `comment` as VeraHub takes it: line feeds as its only control characters, and at most 500
  /// Unicode scalars.
  init(comment: String?) {
    self.comment = comment.map { comment in
      let text = comment.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars.map {
        scalar -> Unicode.Scalar in
        switch scalar.value {
        case 0x0A, 0x0D: "\n"
        case 0x00...0x1F, 0x7F...0x9F: " "
        default: scalar
        }
      }
      return String(String.UnicodeScalarView(text.prefix(500)))
    }
  }
}

/// The extension of the problem `already-reported`.
struct WireAlreadyReported: Decodable {
  let nextReportAt: Date
}

struct WireCouponCodeList: Decodable {
  let items: [Lossy<WireCouponCode>]
  let nextCursor: String?
}

struct WireRevealCoupon: Encodable, Sendable {
  let couponId: String
  let feedId: String?
}

struct WireConsent: Codable, Sendable {
  let analytics: Bool
  let personalisation: Bool
}

struct WireSendEvents: Encodable, Sendable {
  let sentAt: Date
  let events: [WireClientEvent]
}

struct WireClientEvent: Encodable, Sendable {
  let id: String
  let name: String
  let occurredAt: Date
  let properties: [String: String]
}

extension RevealUnavailableReason {
  /// The reason a reveal's problem stands for, or `nil` for a problem that is an error.
  init?(_ problem: Problem) {
    guard problem.status == 409 else { return nil }
    switch problem.code {
    case "sold-out": self = .soldOut
    case "quota-reached": self = .quotaReached
    case "not-available": self = .notAvailable
    default: self = .other
    }
  }
}

struct WireProblem: Decodable {
  let code: String?
  let detail: String?
  let requestId: String?
}

enum JSON {
  static let decoder: JSONDecoder = {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .custom { decoder in
      let container = try decoder.singleValueContainer()
      let text = try container.decode(String.self)
      guard let date = ISODate.parse(text) else {
        throw DecodingError.dataCorruptedError(in: container, debugDescription: notADate)
      }
      return date
    }
    return decoder
  }()

  private static let notADate = "is not an RFC 3339 date-time"

  /// What of an answer `error` could not read: a field's path and what is wrong with it, or that
  /// the answer is not JSON. Never a value from the answer: a decoding error's descriptions and the
  /// parser's text can quote one, such as a code or a report's comment.
  static func unreadable(_ error: any Error) -> String {
    guard let error = error as? DecodingError else { return "it cannot be read" }
    switch error {
    case .typeMismatch(let type, let context):
      return "\(path(context.codingPath)) is not \(kind(of: type))"
    case .valueNotFound(_, let context):
      return "\(path(context.codingPath)) is missing"
    case .keyNotFound(let key, let context):
      return "\(path(context.codingPath + [key])) is missing"
    case .dataCorrupted(let context):
      if context.codingPath.isEmpty { return "it is not JSON" }
      // Only this SDK's own description, which holds no value, is named.
      let what = context.debugDescription == notADate ? notADate : "cannot be read"
      return "\(path(context.codingPath)) \(what)"
    @unknown default:
      return "it cannot be read"
    }
  }

  /// A coding path as `items[0].code`; the empty path is the answer itself.
  private static func path(_ codingPath: [any CodingKey]) -> String {
    guard !codingPath.isEmpty else { return "the answer" }
    var text = ""
    for key in codingPath {
      // The answer's objects have string keys only: a key with an integer is an array index.
      if let index = key.intValue {
        text += "[\(index)]"
      } else {
        text += (text.isEmpty ? "" : ".") + key.stringValue
      }
    }
    return text
  }

  private static func kind(of type: Any.Type) -> String {
    switch type {
    case is String.Type: "a string"
    case is Int.Type: "an integer"
    case is Bool.Type: "a boolean"
    case is [Any].Type: "an array"
    case is [String: Any].Type: "an object"
    default: "of the type this SDK version reads"
    }
  }

  static let encoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .custom { date, encoder in
      var container = encoder.singleValueContainer()
      try container.encode(ISODate.format(date))
    }
    encoder.outputFormatting = [.sortedKeys]
    return encoder
  }()
}

enum ISODate {
  private static let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
  private static let whole = Date.ISO8601FormatStyle()

  static func parse(_ text: String) -> Date? {
    (try? fractional.parse(text)) ?? (try? whole.parse(text))
  }

  /// UTC with milliseconds, as the API writes dates.
  static func format(_ date: Date) -> String { fractional.format(date) }
}

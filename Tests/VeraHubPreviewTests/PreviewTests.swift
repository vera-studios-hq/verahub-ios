import Foundation
import Testing
import VeraHub
import VeraHubPreview

@Suite struct PreviewTests {
  @Test func thePreviewTypesCanBeNamedThroughTheirModule() {
    // No type is named like its module, so module-qualified names resolve: with a class named
    // `VeraHubPreview`, `VeraHubPreview.X` would look up `X` in the class instead.
    let server: VeraHubPreview.VeraHubPreviewServer = VeraHubPreview.VeraHubPreviewServer(
      benefitKinds: [.coupon], latency: 0)
    let behaviour: VeraHubPreview.VeraHubPreviewServer.RevealBehaviour = .succeed
    #expect(behaviour == .succeed)
    #expect(server.client.userId == "preview-user")
  }

  @Test func showsTheSampleOffersAndCategoriesWithoutABackend() async throws {
    let client = VeraHubPreviewServer(benefitKinds: [.coupon], latency: 0).client
    let offers = try await client.offers().loadNext()
    #expect(
      offers.map(\.brand.name) == ["Alpenwerk", "Kaffeestube Nord", "Grünhof", "Fadenlauf"])
    let categories = try await client.categories()
    #expect(categories.first?.key == "fashion")
    for category in categories {
      let filtered = try await client.offers(category: category.key).loadNext()
      let expected = offers.filter { $0.categories.contains { $0.key == category.key } }
      #expect(filtered.map(\.id) == expected.map(\.id))
      #expect(filtered.count == category.offerCount)
    }
    let detail = try await client.offerDetail(for: offers[0])
    #expect(detail.offer.coupons.count == 2)
    #expect(detail.couponCodes.count == 1)
  }

  @Test func everySampleOfferOpensAndEverySampleCouponReveals() async throws {
    let client = VeraHubPreviewServer(benefitKinds: [.coupon], latency: 0).client
    for offer in try await client.offers().loadNext() {
      let detail = try await client.offerDetail(for: offer)
      #expect(detail.offer == offer)
      for coupon in offer.coupons {
        let couponCode = try #require(try await client.reveal(coupon).couponCode)
        #expect(couponCode.coupon.id == coupon.id)
        #expect(couponCode.offer.id == offer.id)
        #expect(try await client.offerDetail(for: offer).couponCodes.contains(couponCode))
      }
    }
  }

  @Test func theSampleOffersArePaged() async throws {
    let list = VeraHubPreviewServer(benefitKinds: [.coupon], latency: 0).client.offers(pageSize: 3)
    #expect(try await list.loadNext().count == 3)
    #expect(await list.isComplete == false)
    #expect(try await list.loadNext().count == 1)
    #expect(await list.isComplete)
  }

  @Test func aNewCodeCanHaveAWaitingPeriod() async throws {
    let client = VeraHubPreviewServer(benefitKinds: [.coupon], latency: 0).client
    let offer = try await client.offers().loadNext()[1]
    #expect(offer.coupons[0].nextRevealAt == nil)

    let first = try await client.reveal(offer.coupons[0])
    guard case .revealed(let couponCode, created: true) = first else {
      Issue.record("expected a new code, got \(first)")
      return
    }
    let nextRevealAt = try #require(couponCode.coupon.nextRevealAt)
    #expect(nextRevealAt > Date())
    #expect(try await client.offerDetail(for: offer).offer.coupons[0].nextRevealAt == nextRevealAt)
    #expect(try await client.reveal(offer.coupons[0]) == .revealed(couponCode, created: false))
  }

  @Test func theSampleHasAnExpiredCodeWhoseCouponGivesANewOneOnce() async throws {
    let client = VeraHubPreviewServer(benefitKinds: [.coupon], latency: 0).client
    let expired = try await client.couponCodes().loadNext()[1]
    #expect(expired.isExpired)
    #expect(try #require(expired.expiresAt) < Date())
    #expect(expired.codeReport?.isAllowed == false)
    #expect(try await client.reportCouponCode(expired) == .expired)
    #expect(expired.coupon.nextRevealAt == nil)
    #expect(expired.coupon.revealsNewCode)

    guard
      case .revealed(let next, created: true) = try await client.reveal(couponId: expired.coupon.id)
    else {
      Issue.record("expected a new code")
      return
    }
    #expect(!next.isExpired)
    #expect(!next.coupon.revealsNewCode)
    #expect(try #require(next.coupon.nextRevealAt) > Date())
    let detail = try await client.offerDetail(offerId: expired.offer.id)
    #expect(detail.couponCodes.map(\.id) == [next.id, expired.id])
    #expect(detail.couponCodes[1].coupon == next.coupon)
    #expect(detail.offer.coupons[0].nextRevealAt == next.coupon.nextRevealAt)
    #expect(!detail.offer.coupons[0].revealsNewCode)
    #expect(
      try await client.reveal(couponId: expired.coupon.id) == .revealed(next, created: false))
  }

  @Test func theSampleSaysBeforeARevealWhetherItGivesANewCode() async throws {
    let client = VeraHubPreviewServer(benefitKinds: [.coupon], latency: 0).client
    let coupons = try await client.offers().loadNext().flatMap(\.coupons)
    // Held with a waiting period; not held; not held; held and expired, with a new one ready; not
    // held.
    #expect(coupons.map(\.revealsNewCode) == [false, true, true, true, true])
    #expect(coupons.map { $0.nextRevealAt != nil } == [true, false, false, false, false])
    for coupon in coupons {
      guard case .revealed(_, let created) = try await client.reveal(coupon) else {
        Issue.record("expected a code")
        return
      }
      #expect(created == coupon.revealsNewCode)
    }
    // Now each is held: for good, or until its waiting period ends.
    let held = try await client.offers().loadNext().flatMap(\.coupons)
    #expect(held.map(\.revealsNewCode) == [false, false, false, false, false])
    #expect(held.map { $0.nextRevealAt != nil } == [true, false, true, true, false])
  }

  @Test func theSampleListsArePagedByTheChosenPageSize() async throws {
    let client = VeraHubPreviewServer(benefitKinds: [.coupon], latency: 0).client
    let offer = try #require(try await client.offers(pageSize: 1).loadNext().first)
    _ = try await client.reveal(offer.coupons[1])

    let couponCodes = client.couponCodes(pageSize: 1)
    let first = try await couponCodes.loadNext()
    #expect(await couponCodes.isComplete == false)
    let second = try await couponCodes.loadNext()
    #expect(await couponCodes.isComplete == false)
    let third = try await couponCodes.loadNext()

    #expect(first.count == 1)
    #expect(second.count == 1)
    #expect(third.count == 1)
    #expect(await couponCodes.isComplete)
    #expect(first[0].coupon.id == offer.coupons[1].id)
    #expect(second[0].coupon.id == offer.coupons[0].id)
    #expect(try await client.couponCodes().loadNext().count == 3)
  }

  @Test func codesAreVisiblyFake() async throws {
    let client = VeraHubPreviewServer(benefitKinds: [.coupon], latency: 0).client
    let couponCodes = try await client.couponCodes().loadNext()
    #expect(couponCodes.count == 2)
    #expect(couponCodes.allSatisfy { $0.code.hasPrefix("PREVIEW-") })
  }

  @Test func revealGivesANewCodeOnceAndThenTheSameOne() async throws {
    let client = VeraHubPreviewServer(benefitKinds: [.coupon], latency: 0).client
    let offer = try #require(try await client.offers().loadNext().first)
    let notHeld = offer.coupons[1]

    let first = try await client.reveal(notHeld)
    guard case .revealed(let couponCode, created: true) = first else {
      Issue.record("expected a new code, got \(first)")
      return
    }
    #expect(couponCode.code.hasPrefix("PREVIEW-"))
    #expect(couponCode.coupon.id == notHeld.id)
    #expect(couponCode.coupon.title == "10 % auf alles")
    // A code that is the user's for good: no new one comes, before the reveal or after it.
    #expect(couponCode.coupon.nextRevealAt == nil)
    #expect(try await client.offerDetail(for: offer).offer.coupons[1].nextRevealAt == nil)
    #expect(try await client.reveal(notHeld) == .revealed(couponCode, created: false))
    #expect(try await client.couponCodes().loadNext().first == couponCode)
    #expect(try await client.couponCode(couponCodeId: couponCode.id) == couponCode)
    #expect(try await client.offerDetail(for: offer).couponCodes.count == 2)
  }

  @Test func aHeldCouponWithAWaitingPeriodAnswersTheHeldCode() async throws {
    let client = VeraHubPreviewServer(benefitKinds: [.coupon], latency: 0).client
    let offer = try #require(try await client.offers().loadNext().first)
    let held = try #require(try await client.couponCodes().loadNext().first)
    // The sample: the first coupon is held, and a new code comes when its waiting period ends.
    #expect(held.coupon.id == offer.coupons[0].id)
    let nextRevealAt = try #require(offer.coupons[0].nextRevealAt)
    #expect(nextRevealAt > Date())
    #expect(held.coupon.nextRevealAt == nextRevealAt)

    let result = try await client.reveal(offer.coupons[0])
    #expect(result == .revealed(held, created: false))
    #expect(try await client.couponCodes().loadNext().count == 2)
  }

  @Test func everyImageLoadsWithoutANetworkInTheSizeItStates() async throws {
    let client = VeraHubPreviewServer(benefitKinds: [.coupon], latency: 0).client
    let offers = try await client.offers().loadNext()
    let brands =
      offers.map(\.brand) + (try await client.couponCodes().loadNext().map(\.offer.brand))
    let images =
      offers.flatMap { [$0.images.wide, $0.images.square, $0.images.tall] }
      + brands.flatMap { [$0.logo, $0.logoWide].compactMap { $0 } }
    #expect(images.count > 20)
    for image in images {
      let prefix = "data:image/png;base64,"
      let url = image.url.absoluteString
      try #require(url.hasPrefix(prefix))
      let png = try #require(Data(base64Encoded: String(url.dropFirst(prefix.count))))
      // A PNG's header holds the width at byte 16 and the height at byte 20, big-endian.
      let number = { (start: Int) -> Int in
        png[start..<start + 4].reduce(0) { $0 << 8 | Int($1) }
      }
      #expect(number(0) == 0x8950_4E47)
      #expect(number(16) == image.width)
      #expect(number(20) == image.height)
      // Apple's `URLSession`, which `AsyncImage` uses, loads data URLs.
      #if canImport(Darwin)
        #expect(try await URLSession.shared.data(from: image.url).0 == png)
      #endif
    }
  }

  @Test func aCodeCanBeReportedOnceADayAsOnADeployment() async throws {
    let client = VeraHubPreviewServer(benefitKinds: [.coupon], latency: 0).client
    let held = try #require(try await client.couponCodes().loadNext().first)
    #expect(held.codeReport?.isAllowed == true)

    let result = try await client.reportCouponCode(held, comment: "  Not valid at checkout. ")
    let report = try #require(result.report)
    #expect(report.couponCodeId == held.id)
    #expect(report.comment == "Not valid at checkout.")
    #expect(report.nextReportAt.timeIntervalSince(report.createdAt) == 24 * 3600)

    let after = try await client.couponCode(couponCodeId: held.id)
    #expect(after.codeReport?.isAllowed == false)
    #expect(after.codeReport?.nextReportAt == report.nextReportAt)
    #expect(
      try await client.reportCouponCode(held)
        == .alreadyReported(nextReportAt: report.nextReportAt))
    let other = try await client.reveal(
      try #require(try await client.offers().loadNext().first).coupons[1])
    let fresh = try #require(other.couponCode)
    #expect(try await client.reportCouponCode(fresh).report != nil)
    do {
      _ = try await client.reportCouponCode(couponCodeId: "nope")
      Issue.record("Expected couponCodeNotFound")
    } catch let error as VeraHubError {
      #expect(error.kind == .couponCodeNotFound)
    }
  }

  @Test func aReportedCodeCanBeReportedAgainAfterADay() async throws {
    let clock = RunawayClock()
    let client = VeraHubPreviewServer(
      benefitKinds: [.coupon], userId: "preview-user",
      consent: Consent(analytics: false, personalisation: false), reveal: .succeed,
      report: .succeed, latency: 0,
      clock: clock
    ).client
    let held = try #require(try await client.couponCodes().loadNext().first)
    let first = try #require(try await client.reportCouponCode(held).report)

    try await clock.sleep(seconds: 24 * 3600)

    let after = try await client.couponCode(couponCodeId: held.id)
    #expect(after.codeReport?.isAllowed == true)
    #expect(after.codeReport?.nextReportAt == nil)
    let second = try #require(try await client.reportCouponCode(held).report)
    #expect(second.nextReportAt > first.nextReportAt)
  }

  @Test func aReportCanBeRefusedForAReasonTheSdkDoesNotKnow() async throws {
    let server = VeraHubPreviewServer(
      benefitKinds: [.coupon], report: .refusedAtReport(.notAllowed), latency: 0)
    let client = server.client
    let held = try #require(try await client.couponCodes().loadNext().first)
    #expect(held.codeReport?.isAllowed == true)
    #expect(held.codeReport?.nextReportAt == nil)
    let offer = try #require(try await client.offers().loadNext().first)
    let fresh = try #require(try await client.reveal(offer.coupons[1]).couponCode)
    #expect(fresh.codeReport?.isAllowed == true)

    #expect(try await client.reportCouponCode(held, comment: "Not valid.") == .notAllowed)
    #expect(try await client.reportCouponCode(fresh) == .notAllowed)

    // Nothing was stored, so the code still says it can be reported.
    let after = try await client.couponCode(couponCodeId: held.id)
    #expect(after.codeReport?.isAllowed == true)
    #expect(try await client.reportCouponCode(held) == .notAllowed)
  }

  @Test func aReportCanFindTheCodeExpiredSinceTheScreenLoadedIt() async throws {
    let clock = RunawayClock()
    let client = VeraHubPreviewServer(
      benefitKinds: [.coupon], userId: "preview-user",
      consent: Consent(analytics: false, personalisation: false), reveal: .succeed,
      report: .refusedAtReport(.expired), latency: 0, clock: clock
    ).client
    let held = try #require(try await client.couponCodes().loadNext().first)
    #expect(!held.isExpired)
    #expect(held.codeReport?.isAllowed == true)
    let offer = try #require(try await client.offers().loadNext().first)
    let fresh = try #require(try await client.reveal(offer.coupons[1]).couponCode)
    #expect(!fresh.isExpired)

    #expect(try await client.reportCouponCode(held) == .expired)

    // The reported code now shows as expired; the other stays current until it is reported.
    let after = try await client.couponCode(couponCodeId: held.id)
    #expect(after.isExpired)
    #expect(try #require(after.expiresAt) <= clock.now())
    #expect(after.codeReport?.isAllowed == false)
    #expect(after.codeReport?.nextReportAt == nil)
    #expect(try await client.couponCode(couponCodeId: fresh.id).isExpired == false)
    #expect(try await client.reportCouponCode(held) == .expired)
    #expect(try await client.reportCouponCode(fresh) == .expired)
    // As on a deployment, the held code answers a reveal of its coupon, expired or not.
    #expect(try await client.reveal(offer.coupons[0]) == .revealed(after, created: false))
  }

  @Test func codesCanBeShownAsNotAllowedToReport() async throws {
    let client = VeraHubPreviewServer(benefitKinds: [.coupon], report: .notAllowed, latency: 0)
      .client
    let held = try #require(try await client.couponCodes().loadNext().first)
    #expect(held.codeReport?.isAllowed == false)
    #expect(held.codeReport?.nextReportAt == nil)
    #expect(!held.isExpired)
    let offer = try #require(try await client.offers().loadNext().first)
    let fresh = try #require(try await client.reveal(offer.coupons[1]).couponCode)
    #expect(fresh.codeReport?.isAllowed == false)
    #expect(fresh.codeReport?.nextReportAt == nil)

    #expect(try await client.reportCouponCode(held) == .notAllowed)
    #expect(try await client.reportCouponCode(fresh) == .notAllowed)
  }

  @Test func codesCanBeShownExpired() async throws {
    let clock = RunawayClock()
    let client = VeraHubPreviewServer(
      benefitKinds: [.coupon], userId: "preview-user",
      consent: Consent(analytics: false, personalisation: false), reveal: .succeed,
      report: .expired, latency: 0, clock: clock
    ).client
    let couponCodes = try await client.couponCodes().loadNext()
    let held = try #require(couponCodes.first)
    #expect(held.isExpired)
    #expect(try #require(held.expiresAt) <= clock.now())
    // The sample's expired code keeps the expiry the spec's example gives it.
    #expect(couponCodes[1].expiresAt == ISO8601DateFormatter().date(from: "2026-11-15T22:59:59Z"))
    #expect(held.codeReport?.isAllowed == false)
    #expect(held.codeReport?.nextReportAt == nil)
    let offer = try #require(try await client.offers().loadNext().first)
    // A deployment never gives an expired code, so a new one is current and can be reported.
    let fresh = try #require(try await client.reveal(offer.coupons[1]).couponCode)
    #expect(!fresh.isExpired)
    #expect(fresh.codeReport?.isAllowed == true)

    #expect(try await client.reportCouponCode(held) == .expired)
    #expect(try await client.reportCouponCode(fresh).report != nil)
    // As on a deployment, a held code answers a reveal of its coupon, expired or not.
    #expect(try await client.reveal(offer.coupons[0]) == .revealed(held, created: false))
  }

  @Test func anUnknownCouponOrCouponCodeIsNotFound() async throws {
    let client = VeraHubPreviewServer(benefitKinds: [.coupon], latency: 0).client
    do {
      _ = try await client.reveal(couponId: "nope")
      Issue.record("Expected couponNotFound")
    } catch let error as VeraHubError {
      #expect(error.kind == .couponNotFound)
    }
    do {
      _ = try await client.couponCode(couponCodeId: "nope")
      Issue.record("Expected couponCodeNotFound")
    } catch let error as VeraHubError {
      #expect(error.kind == .couponCodeNotFound)
    }
  }

  @Test func aPreviewWithoutBenefitKindsFailsAsTheClientDoes() async throws {
    let client = VeraHubPreviewServer(benefitKinds: [], latency: 0).client
    do {
      _ = try await client.categories()
      Issue.record("Expected misconfigured")
    } catch let error as VeraHubError {
      #expect(error.kind == .misconfigured)
    }
  }

  @Test func revealCanAnswerUnavailableAndStillGivesAHeldCode() async throws {
    let client = VeraHubPreviewServer(
      benefitKinds: [.coupon], reveal: .unavailable(.soldOut), latency: 0
    )
    .client
    let offer = try #require(try await client.offers().loadNext().first)
    #expect(try await client.reveal(offer.coupons[1]) == .unavailable(.soldOut))
    // As on a deployment, the user who holds a code of a sold-out coupon gets that code.
    let held = try #require(try await client.couponCodes().loadNext().first)
    #expect(try await client.reveal(offer.coupons[0]) == .revealed(held, created: false))
  }

  @Test func revealCanAnswerAReasonTheSdkDoesNotKnow() async throws {
    let client = VeraHubPreviewServer(
      benefitKinds: [.coupon], reveal: .unavailable(.other), latency: 0
    )
    .client
    let offer = try #require(try await client.offers().loadNext().first)
    #expect(try await client.reveal(offer.coupons[1]) == .unavailable(.other))
  }

  @Test func theSampleCouponsAndCodesStayCurrentWhenThePreviewRunsLater() async throws {
    // A preview that starts in 2028, after the sample's own dates.
    let clock = RunawayClock(
      offset: Date(timeIntervalSince1970: 1_831_629_600).timeIntervalSinceNow)
    let client = VeraHubPreviewServer(
      benefitKinds: [.coupon], userId: "preview-user",
      consent: Consent(analytics: false, personalisation: false), reveal: .succeed,
      report: .succeed, latency: 0,
      clock: clock
    ).client
    let now = clock.now()
    let offer = try #require(try await client.offers().loadNext().first)
    #expect(offer.coupons.compactMap(\.endsAt).allSatisfy { $0 > now })
    let held = try #require(try await client.couponCodes().loadNext().first)
    #expect(try #require(held.expiresAt) > now)
    #expect(try #require(held.coupon.endsAt) > now)
    #expect(!held.isExpired)
    let revealed = try #require(try await client.reveal(offer.coupons[1]).couponCode)
    #expect(try #require(revealed.expiresAt) > now)
  }

  @Test func revealCanBeRateLimited() async throws {
    let client = VeraHubPreviewServer(
      benefitKinds: [.coupon], reveal: .rateLimited(retryAfter: 42), latency: 0
    ).client
    let offer = try #require(try await client.offers().loadNext().first)
    do {
      let result = try await client.reveal(offer.coupons[1])
      Issue.record("Expected rateLimited, got \(result)")
    } catch let error as VeraHubError {
      #expect(error.kind == .rateLimited)
      #expect(error.status == 429)
      #expect(error.problemCode == "rate-limited")
      #expect(error.retryAfter == 42)
    }
    #expect(try await client.couponCodes().loadNext().count == 2)
  }

  @Test func aShortRateLimitIsWaitedOutBeforeTheRevealThrows() async throws {
    let clock = RunawayClock()
    let client = VeraHubPreviewServer(
      benefitKinds: [.coupon], userId: "preview-user",
      consent: Consent(analytics: true, personalisation: true),
      reveal: .rateLimited(retryAfter: 2.5), report: .succeed, latency: 0, clock: clock
    ).client
    let offer = try #require(try await client.offers().loadNext().first)
    do {
      let result = try await client.reveal(offer.coupons[1])
      Issue.record("Expected rateLimited, got \(result)")
    } catch let error as VeraHubError {
      #expect(error.kind == .rateLimited)
      #expect(error.retryAfter == 3)
    }
    #expect(clock.waits.filter { $0 == 3 }.count == 2)
  }

  @Test(arguments: [
    (Double.nan, 1.0), (-.infinity, 1), (-5, 1), (0, 1), (.infinity, 86_400), (1e300, 86_400),
  ])
  func anOutOfRangeRetryAfterIsKeptInTheAPIsRange(retryAfter: Double, expected: Double)
    async throws
  {
    let client = VeraHubPreviewServer(
      benefitKinds: [.coupon], userId: "preview-user",
      consent: Consent(analytics: true, personalisation: true),
      reveal: .rateLimited(retryAfter: retryAfter), report: .succeed, latency: 0,
      clock: RunawayClock()
    ).client
    let offer = try #require(try await client.offers().loadNext().first)
    do {
      let result = try await client.reveal(offer.coupons[1])
      Issue.record("Expected rateLimited, got \(result)")
    } catch let error as VeraHubError {
      #expect(error.kind == .rateLimited)
      #expect(error.retryAfter == expected)
    }
  }

  @Test func anUnknownOfferIsNotFound() async throws {
    let client = VeraHubPreviewServer(benefitKinds: [.coupon], latency: 0).client
    do {
      _ = try await client.offerDetail(offerId: "nope")
      Issue.record("Expected offerNotFound")
    } catch let error as VeraHubError {
      #expect(error.kind == .offerNotFound)
    }
  }

  @Test func recordsTheViewsTheClientSends() async throws {
    let preview = VeraHubPreviewServer(
      benefitKinds: [.coupon], userId: "preview-user",
      consent: Consent(analytics: true, personalisation: false),
      reveal: .succeed, report: .succeed, latency: 0, clock: RunawayClock())
    let offer = try #require(try await preview.client.offers().loadNext().first)
    preview.client.offerBecameVisible(offer)
    for _ in 0..<500 where preview.sentViews.isEmpty {
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    #expect(preview.sentViews.map(\.offerId) == [offer.id])
  }
}

/// A clock whose waits take no real time: each one moves its time on by the wait.
private final class RunawayClock: SDKClock, @unchecked Sendable {
  private let lock = NSLock()
  private var offset: Double

  init(offset: Double = 0) { self.offset = offset }
  private var recorded: [Double] = []

  var waits: [Double] {
    lock.lock()
    defer { lock.unlock() }
    return recorded
  }

  func now() -> Date {
    lock.lock()
    defer { lock.unlock() }
    return Date(timeIntervalSinceNow: offset)
  }

  private func advance(by seconds: Double) {
    lock.lock()
    defer { lock.unlock() }
    offset += seconds
    recorded.append(seconds)
  }

  func sleep(seconds: Double) async throws {
    try Task.checkCancellation()
    advance(by: max(0, seconds))
    try await Task.sleep(nanoseconds: 1_000_000)
  }
}

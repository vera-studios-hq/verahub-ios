import Foundation
import VeraHub

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// A stand-in for VeraHub whose ``client`` answers from sample data, with no network and no
/// backend: to build and preview screens before your backend issues tokens. It records what the
/// client sends it (``sentViews``).
///
/// The sample data are the publisher spec's examples, the fixtures every VeraHub SDK is tested
/// against. Codes start with `PREVIEW-` and work in no shop. Use it in debug builds, SwiftUI
/// previews, and tests only; a release build should not link this module.
///
/// ```swift
/// #Preview {
///   OfferList(client: VeraHubPreviewServer(benefitKinds: [.coupon]).client)
/// }
/// ```
public final class VeraHubPreviewServer: Sendable {
  /// What a reveal answers in the preview.
  public enum RevealBehaviour: Sendable, Hashable {
    /// A coupon whose ``VeraHub/Coupon/revealsNewCode`` is `true` gives a new code,
    /// ``VeraHub/RevealResult/revealed(_:created:)`` with `created` `true`. Any other answers, as
    /// a deployment does, the code the user holds with `created` `false`, such as the first sample
    /// offer's first coupon, whose waiting period runs.
    case succeed
    /// Every reveal that would give a new code is refused for this reason, as when the coupon ran
    /// out after your screen loaded it; any other answers the code the user holds.
    /// ``VeraHub/RevealUnavailableReason/other`` answers a refusal this SDK version does not know.
    case unavailable(RevealUnavailableReason)
    /// Every reveal is refused as one over the user's reveal limit: it throws a
    /// ``VeraHub/VeraHubError`` of the kind ``VeraHub/VeraHubError/Kind/rateLimited`` whose
    /// ``VeraHub/VeraHubError/retryAfter`` is this many seconds, rounded up to whole seconds as
    /// VeraHub sends it and kept between 1 second and a day.
    ///
    /// A deployment's reveal wait can be up to 60 seconds. Choose more than 10 to see the state
    /// your users reach: the call throws at once. The client waits out 10 seconds or less itself
    /// and tries again, so with such a wait the call takes about twice it and then throws, where
    /// a deployment usually answers after the wait.
    case rateLimited(retryAfter: TimeInterval)
  }

  /// What the user's coupon codes say about reporting them, and what a report answers, in the
  /// preview.
  public enum CodeReportBehaviour: Sendable, Hashable {
    /// As on a deployment: a code can be reported once, then answers
    /// ``VeraHub/CodeReportResult/alreadyReported(nextReportAt:)`` for 24 hours, with its
    /// ``VeraHub/CouponCode/codeReport`` showing when it can be reported again.
    case succeed
    /// The user's codes cannot be reported, for a reason this SDK version does not know: their
    /// ``VeraHub/CouponCode/codeReport`` is not allowed and has no `nextReportAt`, also for a
    /// code a reveal gives. A report of a code that has not expired answers
    /// ``VeraHub/CodeReportResult/notAllowed``.
    case notAllowed
    /// The codes the user holds when the preview starts have expired:
    /// ``VeraHub/CouponCode/isExpired`` is `true`, and a report answers
    /// ``VeraHub/CodeReportResult/expired``. A code a reveal gives is new, as on a deployment,
    /// which never gives an expired one.
    case expired
    /// The codes that have not expired say they can be reported, but a report is refused with
    /// this result, as when a code expires, or VeraHub stops allowing its report, after your
    /// screen loaded it. An app that disables or hides its report button for ``notAllowed`` and
    /// ``expired`` never sends a report there; this case shows how it handles the result.
    ///
    /// ``Refusal/expired`` expires only the code reported: it then shows as expired, the others
    /// stay current until they are reported. ``Refusal/notAllowed`` stores nothing and leaves the
    /// code as it was.
    case refusedAtReport(Refusal)

    /// The result a report is refused with in ``refusedAtReport(_:)``.
    public enum Refusal: Sendable, Hashable {
      /// ``VeraHub/CodeReportResult/notAllowed``: a reason this SDK version does not know.
      case notAllowed
      /// ``VeraHub/CodeReportResult/expired``.
      case expired
    }
  }

  /// An offer view the client sent, as VeraHub would have received it.
  public struct SentView: Sendable, Hashable {
    public let offerId: String
    public let feedId: String
    public let occurredAt: Date
  }

  /// The client to pass to your screens.
  public let client: VeraHubClient
  private let transport: PreviewTransport

  /// Creates a preview client.
  ///
  /// - Parameters:
  ///   - benefitKinds: The benefit kinds your screens show, as you state them for the client.
  ///   - userId: The end user the client acts for.
  ///   - consent: The consent the user has given.
  ///   - reveal: What a reveal answers.
  ///   - report: What the user's codes say about reporting them, and what a report answers.
  ///   - latency: Seconds each answer takes, to show your loading states.
  public convenience init(
    benefitKinds: Set<BenefitKind>,
    userId: String = "preview-user",
    consent: Consent = Consent(analytics: true, personalisation: true),
    reveal: RevealBehaviour = .succeed,
    report: CodeReportBehaviour = .succeed,
    latency: Double = 0.3
  ) {
    self.init(
      benefitKinds: benefitKinds, userId: userId, consent: consent, reveal: reveal,
      report: report, latency: latency, clock: nil)
  }

  package init(
    benefitKinds: Set<BenefitKind>, userId: String, consent: Consent, reveal: RevealBehaviour,
    report: CodeReportBehaviour, latency: Double, clock: (any SDKClock)?
  ) {
    let transport = PreviewTransport(reveal: reveal, report: report, latency: latency) {
      clock?.now() ?? Date()
    }
    self.transport = transport
    client = VeraHubClient(
      userId: userId, benefitKinds: benefitKinds, consent: consent,
      token: { _ in "preview-token" }, transport: transport, clock: clock)
  }

  /// The offer views the client has sent so far: offers your app reported visible for a second.
  ///
  /// A view appears only after the one-second timer and the client's next send, up to about six
  /// seconds after the offer became visible.
  public var sentViews: [SentView] { transport.sentViews }
}

import Foundation

/// What reporting a coupon code gave, from ``VeraHubClient/reportCouponCode(_:comment:)``.
///
/// Thank the user for ``reported(_:)`` and ``alreadyReported(nextReportAt:)`` alike, or say for
/// the latter that the code was reported today; neither is an error.
///
/// While the SDK's version is `0.x`, a minor version can add a case here; whether it stays closed
/// is decided before `1.0`.
public enum CodeReportResult: Sendable, Hashable {
  /// VeraHub stored the report.
  case reported(CodeReport)
  /// The code was reported within the last 24 hours, by this or another device of the user;
  /// nothing was stored now. It can be reported again at `nextReportAt`. A retry after a lost
  /// answer also gives it, for the report the lost answer stored, so thank the user alike.
  case alreadyReported(nextReportAt: Date)
  /// The code has expired, so it cannot be reported. Hide the report for expired codes
  /// (``CouponCode/isExpired``).
  case expired
  /// VeraHub refused the report for a reason this SDK version does not know, as
  /// ``CodeReportState/isAllowed`` can be `false` for; nothing was stored. Disable the report.
  /// It catches every such refusal, and a later version can tell a specific one apart.
  case notAllowed

  /// The stored report, unless the code was not reported now.
  public var report: CodeReport? {
    switch self {
    case .reported(let report): report
    case .alreadyReported, .expired, .notAllowed: nil
    }
  }
}

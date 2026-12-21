import Foundation
import Testing

@testable import VeraHub

/// The privacy manifest (`Sources/VeraHub/PrivacyInfo.xcprivacy`) that Apple requires of an SDK:
/// it ships in the module's resource bundle, which Xcode reads for an app's privacy report, and
/// it declares what the SDK sends that VeraHub keeps linked to the user, and that it does not track.
@Suite struct PrivacyManifestTests {
  /// The manifest as the package ships it, from the module's resource bundle.
  static func manifest() throws -> [String: Any] {
    let url = try #require(
      Bundle.module.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
    let data = try Data(contentsOf: url)
    return try #require(
      try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
  }

  @Test func theSDKDoesNotTrack() throws {
    let manifest = try Self.manifest()
    #expect(manifest["NSPrivacyTracking"] as? Bool == false)
    #expect((manifest["NSPrivacyTrackingDomains"] as? [String])?.isEmpty == true)
  }

  /// What the SDK sends to VeraHub, and what VeraHub keeps of it, each linked to the user (by the
  /// token of their `userId`) and none used for tracking.
  @Test func itDeclaresTheDataItSends() throws {
    let appFunctionality = "NSPrivacyCollectedDataTypePurposeAppFunctionality"
    let analytics = "NSPrivacyCollectedDataTypePurposeAnalytics"
    let expected: [String: Set<String>] = [
      // The publisher's `userId`, in `VeraHub-Expected-User` and the token: the user's coupon
      // codes, and their events with analytics consent.
      "NSPrivacyCollectedDataTypeUserID": [appFunctionality, analytics],
      // Offer views (`/v1/me/events`), with analytics consent; the lists, details, and reveals
      // the user asks for, which VeraHub records with it, and the coupon codes revealed.
      "NSPrivacyCollectedDataTypeProductInteraction": [appFunctionality, analytics],
      // A report of a code that did not work, with the user's comment, which VeraHub follows up.
      "NSPrivacyCollectedDataTypeCustomerSupport": [appFunctionality],
      // `VeraHub-Client`: SDK and OS version, app version and build, and the device model, which
      // VeraHub stores with the user's events; it checks the SDK version for one it no longer
      // serves.
      "NSPrivacyCollectedDataTypeOtherDiagnosticData": [appFunctionality, analytics],
      // The user's consent choices (`PUT /v1/me/consent`), which VeraHub keeps and follows; and
      // from `VeraHub-Client`, the language and region settings and the time zone, stored with the
      // user's events.
      "NSPrivacyCollectedDataTypeOtherDataTypes": [appFunctionality, analytics],
    ]
    let declared = try #require(
      Self.manifest()["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
    var found: [String: Set<String>] = [:]
    for entry in declared {
      let type = try #require(entry["NSPrivacyCollectedDataType"] as? String)
      #expect(found[type] == nil, "\(type) is declared twice")
      #expect(entry["NSPrivacyCollectedDataTypeLinked"] as? Bool == true, "\(type)")
      #expect(entry["NSPrivacyCollectedDataTypeTracking"] as? Bool == false, "\(type)")
      found[type] = Set(try #require(entry["NSPrivacyCollectedDataTypePurposes"] as? [String]))
    }
    #expect(found == expected)
  }

  /// No required-reason API is declared: the SDK calls none. CI compares the categories the iOS
  /// build's object files call with the manifest (`scripts/required-reason-apis`), as App Store
  /// Connect looks for them in a binary.
  @Test func itDeclaresNoRequiredReasonAPI() throws {
    let declared = try #require(
      Self.manifest()["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
    #expect(declared.isEmpty)
  }
}

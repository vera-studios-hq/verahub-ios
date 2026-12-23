# VeraHub SDK for iOS

The Swift SDK for apps that show VeraHub offers. The Kotlin SDK for Android is
[`verahub-android`](https://github.com/vera-studios-hq/verahub-android).

> **Preview.** Versions `0.x` follow the publisher API while it is being built, and can change
> between minor versions. Routes not built yet answer `501`.

iOS 15 or later, Xcode 16 or later. No third-party dependencies, and nothing written to disk.

## Add the package

In Xcode, **File › Add Package Dependencies…**, enter
`https://github.com/vera-studios-hq/verahub-ios`, choose the dependency rule **Up to Next Minor
Version**, and add:

- `VeraHub` to your app target;
- `VeraHubPreview`, sample data for building screens without a backend, where you build and
  preview them. It does not belong in the app you release.

With `Package.swift`:

```swift
.package(url: "https://github.com/vera-studios-hq/verahub-ios", .upToNextMinor(from: "0.4.0")),
```

A version rule needs a [release](https://github.com/vera-studios-hq/verahub-ios/releases). Before
there is one, or to use a commit that is in none, pin the commit's full hash: in Xcode the
dependency rule **Commit**; in `Package.swift`:

```swift
.package(url: "https://github.com/vera-studios-hq/verahub-ios", revision: "<full commit hash>"),
```

This repository was called `verahub-sdk` until 0.2.0. A dependency on
`https://github.com/vera-studios-hq/verahub-sdk` keeps resolving, new versions included. To move
to the new address in `Package.swift`, change the URL and, because Swift Package Manager names a
package after its address, `package: "verahub-sdk"` to `package: "verahub-ios"` in your targets'
dependencies; in Xcode, remove the package and add it again with the new address.

## Build a screen on sample data

In the module `VeraHubPreview`, `VeraHubPreviewServer` stands in for VeraHub: its `client` answers
from sample offers, categories, and coupon codes, with no network and no token. Its codes start
with `PREVIEW-` and work in no shop, and its images are placeholders in the sizes VeraHub serves,
as data URLs, which `AsyncImage` and `URLSession` load.

```swift
import SwiftUI
import VeraHub
import VeraHubPreview

struct OfferList: View {
  let client: VeraHubClient
  @State private var feed: PagedList<Offer>?
  @State private var offers: [Offer] = []

  var body: some View {
    List(offers) { offer in
      VStack(alignment: .leading) {
        Text(offer.brand.name).font(.headline)
        Text(offer.valueText)
        Text(offer.title)
      }
      .onAppear { client.offerBecameVisible(offer) }
      .onDisappear { client.offerBecameHidden(offer) }
    }
    .task { await loadFirstPage() }
    .refreshable { await loadFirstPage() }
  }

  private func loadFirstPage() async {
    let feed = client.offers()
    self.feed = feed
    offers = (try? await feed.loadNext()) ?? []
  }
}

#Preview {
  OfferList(client: VeraHubPreviewServer(benefitKinds: [.coupon]).client)
}
```

`onAppear` stands in for your own visibility detection here: report an offer visible when at
least half of it is on screen, and hidden when less than half is.

Reveals answer as on a deployment. The sample user holds a code of the first offer's first
coupon, and a new code for it comes later (its `nextRevealAt`): revealing it answers
`.revealed(code, created: false)` with the held code. Its second coupon gives a new code,
`created: true`, which is the user's for good: revealing it again answers that code with
`created: false`. The second offer's coupon gives a new code that has a `nextRevealAt` itself,
and the user holds an expired code of the third's, whose waiting period is over: it gives a new
one. A report of a code answers as on a deployment too: once, and then `.alreadyReported` for 24
hours, with the code's `codeReport` showing it.

To see your other states, pass options: `reveal: .unavailable(.soldOut)` answers every reveal
that would give a new code as unavailable, as when the coupon ran out after your screen loaded
it, `reveal: .rateLimited(retryAfter: 30)` refuses every reveal as too many in a short time
([Errors](#errors)), and `latency` sets the seconds each answer takes. `sentViews` lists the
offer views the client has sent.

For reports, two options show a state your report button reads before any report:
`report: .notAllowed` shows the user's codes, also ones revealed later, as ones that cannot be
reported (`codeReport?.isAllowed` is `false`, with no `nextReportAt`), and `report: .expired` shows
the codes the user holds at the start expired, while a code revealed afterwards is current; a report
of one answers `.notAllowed` or `.expired`. A button you disable or hide for these never sends that
report, so `report: .refusedAtReport(.notAllowed)` and `.refusedAtReport(.expired)` keep the codes
reportable and answer a report with that result instead, as when VeraHub refuses a code after your
screen loaded it; after `.expired`, the reported code shows as expired. The sample's own expired
code stays expired under every option: it cannot be reported, and a report of it answers
`.expired`.

## Create the client for a signed-in user

Your app never holds a VeraHub API key. Your backend asks VeraHub for a user token with its key
(`POST /v1/user-tokens`) and passes the `token` of VeraHub's answer to your app. The client asks
for it through a callback that gets the `userId` and returns that token as a `String`.

```swift
let client = VeraHubClient(
  environment: .sandbox,
  userId: user.id,
  benefitKinds: [.coupon],
  consent: Consent(analytics: user.allowsAnalytics, personalisation: user.allowsPersonalisation)
) { userId in
  try await myBackend.verahubToken(for: userId)
}
```

- `benefitKinds` states the kinds of benefit your screens show; today that is `.coupon`. There is
  no default: offers, their counts, and their details are computed from the kinds you state, so a
  kind a later SDK version adds reaches your app only once you state it and show it.
- Create one client per signed-in user and keep it. When the user signs out or another user
  signs in, call `client.signOut()` and create a new client.
- The client asks your callback for a token when it starts (it sends the consent then), when
  VeraHub says the token expired, and again, with growing pauses for its own background sends,
  after VeraHub refused a token or the callback failed. Every request names the `userId`, and
  VeraHub refuses a token of another user, so one user never sees another's codes.
- An error your callback throws is rethrown by the call that needed the token. A
  `CancellationError` it throws itself, such as on its own timeout, fails the call as
  `unexpected`, so the call does not end as cancelled. A value that cannot be a token, empty or
  with a character a header cannot carry (a trailing newline from a plain-text answer, say), is
  never sent: the call fails as `misconfigured` without the value in the error or the log. In both
  cases the next call asks the callback again, and the client's background sends pause as after
  any callback failure.
- Pass consent changes with `client.updateConsent(_:)`. Without analytics consent, no offer view
  leaves the device; a send under way stops at its next attempt when the consent is withdrawn or
  the user signs out.
- Use `.sandbox` while you build and test, `.production` in the app you release; the tokens must
  come from the same environment.

## Offers, categories, and the detail

```swift
let feed = client.offers(category: "sports-outdoors")    // a new feed load
let firstPage = try await feed.loadNext()
if await !feed.isComplete {
  let nextPage = try await feed.loadNext()               // the SDK keeps the cursor
}

let categories = try await client.categories()           // [CategorySummary]
let detail = try await client.offerDetail(for: offer)    // or offerDetail(offerId:) for a deep link

let carousel = client.offers(pageSize: 10)               // up to 10 per page instead of 50
```

When your list hands its detail screen only plain values, such as a route, state restoration, or
a screen that receives only the id, pass the offer's `feedId` with its id, so the open and its
click-outs are traced to the list:

```swift
let route = OfferRoute(offerId: offer.id, feedId: offer.feedId)   // your own route, plain strings
let detail = try await client.offerDetail(offerId: route.offerId, feedId: route.feedId)
```

`feedId` is opaque: store it as it is and do not parse it. VeraHub ignores one more than 24 hours
old; the detail still loads. It is `nil` for an offer not taken from a list, and
`offerDetail(offerId:)` without it is for an offer opened from elsewhere, such as a deep link or a
coupon code.

A `CategorySummary` has a `key` (what `offers(category:)` takes), a German `name`, and an
`offerCount`; hide a category with 0.

`offers` and `couponCodes` take a `pageSize` of 1 to 100; without one, a page holds up to 50. A
smaller size counts as 1, a larger one as 100, and every page of a list asks for its first
page's size.

Report each offer of a list with `offerBecameVisible(_:)` and `offerBecameHidden(_:)`. An offer
visible for one second counts as one view, once per feed load; the SDK keeps the timer, sends the
views in batches, and drops them when the user has not given analytics consent. When VeraHub or
the connection fails, it sends again after pauses growing from 5 seconds to 5 minutes; when VeraHub
refuses the consent or the views for good, it stops sending until the consent changes.

## Coupons and coupon codes

An offer carries its `coupons`. A coupon has a `title`, a `valueText`, its `conditions`, an
`endsAt`, a `clickOut`, whether a reveal gives the user a new code now (`revealsNewCode`), and,
while they wait for one, `nextRevealAt`. The user gets a code of a coupon by revealing it; a
`CouponCode` is what one reveal gave them: the `code`, when it was revealed and when it expires,
its `clickOut`, the `coupon` it came from, and the `offer` (its brand, and whether its detail
still opens).

`revealsNewCode` decides what to show at a coupon, also at the `coupon` of a code the user holds:

| `revealsNewCode` | `nextRevealAt` | Show                                                                                |
| ---------------- | -------------- | ----------------------------------------------------------------------------------- |
| `true`           | `nil`          | a button that reveals it: the user's first code, or another one                     |
| `false`          | a date         | the code they hold, and when a new one comes                                        |
| `false`          | `nil`          | the code they hold, without a button: it is theirs for good, or no new code is left |

It is as of when you loaded the offer or code: load it again once `nextRevealAt` has passed.

Read a code to show it, and reveal only when the user asks for one. The offer's detail carries
the user's codes from that offer, newest first; `couponCodes()` lists all of them, expired ones
included, and `couponCode(couponCodeId:)` reads one:

```swift
let detail = try await client.offerDetail(for: offer)
let held = detail.couponCodes.first { $0.coupon.id == coupon.id }   // show it, if the user has one

switch try await client.reveal(coupon) {                 // when the user taps "Get code"
case .revealed(let couponCode, _):
  show(code: couponCode.code, clickOut: couponCode.clickOut)
case .unavailable(let reason):
  showUnavailable(reason)                                // soldOut, quotaReached, notAvailable, other
}

let couponCodes = client.couponCodes()                   // the user's codes, newest first
let firstCodes = try await couponCodes.loadNext()        // [CouponCode]
let one = try await client.couponCode(couponCodeId: storedId)
```

A reveal of a coupon the user holds a code of returns that code, `created: false`: a code they keep
for good, or their latest while they wait for a new one (`couponCode.coupon.nextRevealAt`). So a
repeated tap or a retry never gives a second code. Once the waiting period is over, though, a reveal
gives a new code if the coupon has one: that is why a screen that only shows a code reads it
instead. `reveal(couponId:)` reveals by id, such as a coupon code's `coupon.id` when its
`revealsNewCode` is `true`.

Every coupon and coupon code carries a click-out. Open its `url` unaltered in the system browser
or an in-app browser tab (`SFSafariViewController`), never in a web view. Do not store it: use the
one that comes with the offer or code each time you load it.

### Report a code that did not work

When a code fails at the brand's shop, the user can report it from your app; someone at VeraHub
follows it up, and the app gets no follow-up status. Offer a button at the code with an optional
comment, and thank the user:

```swift
// The button: disabled while reporting is not allowed, hidden for an expired code.
let canReport = couponCode.codeReport?.isAllowed ?? true
let showButton = !couponCode.isExpired

switch try await client.reportCouponCode(couponCode, comment: comment) {
case .reported:
  showThanks()
case .alreadyReported:
  showThanks(reportedToday: true)                      // a result, not an error
case .expired:
  hideReportButton()
case .notAllowed:
  disableReportButton()                                // a refusal this SDK version does not know
}
```

A code can be reported once in 24 hours; within them a report answers `.alreadyReported` with
`nextReportAt`, and stores nothing. The SDK retries a report whose answer was lost, so a first
report can also answer `.alreadyReported`: thank the user either way. `.notAllowed` is VeraHub
refusing the report for a reason this SDK version does not know; nothing was stored.
`codeReport` says whether a report is allowed now and, after one, `nextReportAt`; read it again
with the code after a report. It is `nil` only when VeraHub's answer did not carry it.

Pass the comment as the user typed it. VeraHub takes up to 500 Unicode scalars
(`comment.unicodeScalars.count`), and the SDK sends the first 500: limit your text field, so the
user sees where the comment ends. The SDK sends line breaks as line feeds and any other control
character, such as a tab, as a space. VeraHub stores the comment trimmed, and a blank one as none.
`reportCouponCode(couponCodeId:comment:)` reports by id; an id the user holds no code with throws
`couponCodeNotFound`.

## Errors

Calls throw `VeraHubError`; branch on its `kind`:

| Kind                 | What happened                                                         |
| -------------------- | --------------------------------------------------------------------- |
| `noConnection`       | The device is offline.                                                |
| `serviceUnavailable` | VeraHub cannot answer now, also after retrying; see `retryAfter`.     |
| `rateLimited`        | Too many requests in a short time; try again after `retryAfter`.      |
| `signedOut`          | The client was signed out; create a new one.                          |
| `userDeleted`        | Your backend deleted the user at VeraHub; call `signOut()`.           |
| `userMismatch`       | The token callback returned a token of another user; nothing shown.   |
| `offerNotFound`      | The offer is no longer listed; reload.                                |
| `couponNotFound`     | No coupon has the id a reveal named; reload the offer.                |
| `couponCodeNotFound` | The user holds no coupon code with this id.                           |
| `listExpired`        | VeraHub can no longer continue the list; start a new one.             |
| `sdkUnsupported`     | This SDK version is no longer served; update it.                      |
| `misconfigured`      | An invalid `userId`, no benefit kinds, or an unusable token.          |
| `unexpected`         | An answer this SDK version does not understand; quote the request id. |

After `noConnection`, `serviceUnavailable`, and `rateLimited`, the user can try again; the SDK has
already retried what can pass by itself. `misconfigured`, `userMismatch`, and `unexpected` are for
you to look into: show users a general text, as for a kind you do not know.

An error's `message` is for developers; show users your own words. An error your token callback
throws is rethrown unchanged, except a cancellation of its own (`unexpected`). A reveal that gives
no code is a result, not an error, and so is a report that VeraHub did not store.

A client whose user was deleted answers `userDeleted` until its token expires, within 60 minutes.
The next token your backend issues for that `userId`, to this client or a new one, starts a new
user at VeraHub without coupon codes.

The SDK waits out a `Retry-After` of up to 10 seconds itself. A longer one fails the call at once,
and the error's `retryAfter` says how many seconds to wait. After many reveals in a short time
the kind is `rateLimited` and the wait can be up to a minute, so tell the user when they can try
again.

To see what the SDK does, pass `logLevel: .info` (or `.debug`) and filter the console for the
subsystem `io.verahub.sdk`. Logs never contain a token, a code, a report's comment, or the `userId`;
they name each request by its path, offer and coupon code ids included, so keep logging off in the
app you release.

## Privacy

Since 0.4.0, the `VeraHub` module ships a privacy manifest, `PrivacyInfo.xcprivacy`, which Xcode
adds to your app's privacy report (archive the app, then Control-click the archive in the Organizer
and choose **Generate Privacy Report**). The SDK calls none of Apple's required-reason APIs and does
not track. VeraHub is the SDK's recipient, a third party for your app, so your app's privacy label
in App Store Connect covers what the SDK sends. Declare each of these as **linked to the user** and
**not used for tracking**:

| Data type (App Store Connect)       | Purposes                     | What the SDK sends                                                                                 |
| ----------------------------------- | ---------------------------- | -------------------------------------------------------------------------------------------------- |
| Identifiers › User ID               | App Functionality, Analytics | The `userId` you create the client with.                                                           |
| Usage Data › Product Interaction    | App Functionality, Analytics | The lists, details, and reveals the user asks for, and with analytics consent the offer views.     |
| User Content › Customer Support     | App Functionality            | A report of a code that did not work, with the user's comment; only if your app offers the report. |
| Diagnostics › Other Diagnostic Data | App Functionality, Analytics | The SDK and OS version, your app's version and build, and the device model.                        |
| Other Data › Other Data Types       | App Functionality, Analytics | The user's consent choices, the language and region settings, and the time zone.                   |

The click-outs the user opens reach VeraHub through the browser, linked to the user as well;
Product Interaction covers them. VeraHub keeps the user's consent, coupon codes, click-outs, and
reports whatever the consent. With analytics consent it also keeps their lists, opens, views, and
reveals, with the device values above; without it, only counts that name no user. The label has no
place for consent, so declare Analytics either way. Xcode's report lists Customer Support for every
app, because the SDK can send a report; leave it out of your label if your app does not offer one.
The SDK writes nothing to the device, reads no advertising identifier, and the `VeraHubPreview`
module, which does not belong in the app you release, sends nothing.

## Versions

The SDK uses semantic versioning, and its releases are tagged `x.y.z`. The VeraHub SDKs share
major and minor versions: the Android and TypeScript SDKs at the same minor version have the same
features, while patch versions are each SDK's own. Each release was built against the publisher API
specification in [`spec/publisher.json`](spec/publisher.json) at its tag, which its release notes
link.

## Licence

MIT, see [LICENSE](LICENSE).

# Changelog

Each version was built against the publisher API specification in `spec/publisher.json` at its
tag; its release notes link it. The VeraHub SDKs share major and minor versions: the Android SDK
([`verahub-android`](https://github.com/vera-studios-hq/verahub-android)) and the TypeScript SDK
([`verahub-js`](https://github.com/vera-studios-hq/verahub-js)) at the same minor version have the
same features.

## 0.4.0

Your app can tell whether a user gets another code of a coupon, and the preview shows more of the
states your screens need. Code written for 0.3 builds unchanged; only a test on the preview's
sample data may need adjusting, as its entry says.

- A `Coupon`, and the `coupon` of a `CouponCode`, carry `revealsNewCode`: whether a reveal gives the
  user a new code now. A code they keep for good and a code whose waiting period is over looked the
  same before; now your app can offer a new code only when there is one. The README shows what to
  show in each case.
- An offer's detail keeps a coupon the user holds an unexpired code of, also when it is sold out or
  not available to your app right now. So whoever took a coupon's last code still finds the offer,
  the coupon, and their code. `isListed` on a coupon code's offer says whether that detail opens, no
  longer that a coupon of the offer can still be had. This comes from VeraHub and reaches apps with
  0.3 too.
- A report's comment is sent as VeraHub takes it: line breaks as line feeds, any other control
  character as a space, and the first 500 Unicode scalars. Such a comment threw `unexpected`
  before, also in the preview. Your own cleaning still works, and you can drop it.
- The `VeraHub` module ships a privacy manifest (`PrivacyInfo.xcprivacy`), which Xcode adds to
  your app's privacy report: no tracking, no required-reason API, and the data the SDK sends to
  VeraHub, the user's consent choices included. The README's Privacy section lists what your
  app's privacy label declares because of it.
- The preview has more sample data: four offers across categories, one without a subline and a wide
  logo, category counts that match them, a coupon whose new code comes with a `nextRevealAt`, and an
  expired coupon code whose coupon gives a new one. Every sample offer opens, and every sample
  coupon can be revealed. The first offer and its coupons are as before; a test that counts the
  sample's offers or coupon codes, or expects every code the user holds to be current, needs
  adjusting.
- The preview's images load: each is a placeholder in the size VeraHub serves, as a data URL. The
  URLs of before did not resolve.
- The preview can show a code that cannot be reported, an expired code, and a refused report:
  `VeraHubPreviewServer(benefitKinds:report:)` takes a `CodeReportBehaviour`. `.notAllowed` shows
  the user's codes as ones that cannot be reported, `.expired` shows the codes the user holds at
  the start expired, and `.refusedAtReport(.notAllowed)` or `.refusedAtReport(.expired)` keeps the
  codes reportable and answers a report with that result. Without the option, the preview answers
  as before.
- When your token callback fails during one of the client's own sends, the log names the type of its
  error only, no longer its text, which could hold the `userId` or a token. Your own calls still
  throw it unchanged.
- The message of `offerNotFound`, `couponNotFound`, and `couponCodeNotFound` for an id no offer,
  coupon, or coupon code can have quotes at most the id's first 64 Unicode scalars.

## 0.3.1

- An answer from VeraHub that this SDK version cannot read is named in the log and in the
  error's message by the field that could not be read, or as not JSON, and no longer with a value
  from the answer, which could be part of a coupon code or a report's comment.
- A consent or offer views send that VeraHub refused is logged with the answer's status, problem
  code, and request id only.

## 0.3.0

Users can report a coupon code that did not work at the brand's shop. Code written for 0.2.0
builds and behaves as before.

- `reportCouponCode(_:comment:)` reports a coupon code, with the user's comment if they wrote
  one, and `reportCouponCode(couponCodeId:comment:)` by its id. It returns `.reported(report)`;
  `.alreadyReported(nextReportAt:)` for a code reported in the last 24 hours, which stores
  nothing and is meant for a thank-you or "already reported today", not an error message;
  `.expired` for an expired code; or `.notAllowed` for a refusal this version does not know. A
  code the user does not hold throws `couponCodeNotFound`. A comment holds up to 500 Unicode
  scalars, with the line feed as its only control character; VeraHub refuses others, which
  throws `unexpected`.
- A `CouponCode` carries `codeReport`: whether it can be reported now (`isAllowed`) and, after a
  report, when it can be reported again (`nextReportAt`).
- The preview answers reports as a deployment does: once, then `.alreadyReported` for 24 hours,
  and a comment VeraHub would refuse throws `unexpected`.

## 0.2.0

Coupons and coupon codes replace benefits and holdings, and the app states the benefit kinds it
shows. This version breaks code written for 0.1.0.

- Breaking: the client takes `benefitKinds`, the kinds your screens show (`[.coupon]`), with no
  default. Every request sends them, and offers, their counts, and their details are computed
  from them, so a kind a later version adds reaches your app only once you state it. A kind can
  no longer be made from a string: state the kinds the SDK names, such as `.coupon`.
- Breaking: an offer carries its `coupons`, and its detail the user's `couponCodes` from it. A
  `CouponCode` is what one reveal gave the user: the code, its expiry, its click-out, the coupon
  it came from, and the offer. `Benefit`, `BenefitForUser`, `Holding`, `HoldingEntry`, and the
  types around them are gone.
- Breaking: `reveal(_:)` takes a `Coupon`, and `reveal(couponId:)` an id. It returns
  `.revealed(couponCode, created:)`, `created` being `false` when the user held the code already
  (also while they wait for a new one), or `.unavailable` with `soldOut`, `quotaReached`,
  `notAvailable`, or `other`. The results `alreadyHeld` and `cooldown` and the reason
  `limitReached` are gone. A coupon id no coupon has throws the new kind `couponNotFound`
  instead of `offerNotFound`.
- Breaking: `couponCodes(pageSize:)` lists the user's coupon codes, newest first, and
  `couponCode(couponCodeId:)` reads one (`couponCodeNotFound` for one the user does not hold);
  `holdings()` is gone. Read a code to show it, and reveal only when the user asks for one: a
  reveal after the waiting period gives a new code.
- Breaking: the preview client comes from `VeraHubPreviewServer` (formerly the class
  `VeraHubPreview`, now only its module's name), which takes the benefit kinds too:
  `VeraHubPreviewServer(benefitKinds: [.coupon]).client`.
- The detail of an offer from a list can be opened by its id and the list's `feedId`
  (`offerDetail(offerId:feedId:)`), for a detail screen that gets only plain values, so the open
  is traced to the list.
- A token callback that returns an empty value or one with a character a header cannot carry
  fails the call as `misconfigured` without sending it, and one that throws a cancellation of its
  own fails the call as `unexpected`. Either way the next call asks the callback again, and the
  client's background sends pause as after any callback failure.
- The log names each request by the path it was sent to.

## 0.1.0

The first preview of the Swift SDK, to build screens on sample data.

- `VeraHubClient` for one end user: offers by feed load and category, categories, the offer
  detail, coupon reveal with its result, and holdings, each list paged by the SDK. The detail of
  an offer from a list names its feed load, so the app does not carry the `feedId`. The offer
  list and the holdings take a page size.
- The user token from your callback, refreshed once when it expires; every request names the
  user, so a token of another user is refused.
- Offer views from `offerBecameVisible(_:)` and `offerBecameHidden(_:)`, with consent. Views
  still queued when the app goes to the background are sent in the background time iOS grants.
- Errors name the wait VeraHub asked for (`retryAfter`). Too many requests in a short time, such
  as reveals, are the kind `rateLimited`.
- `VeraHubPreview`: a client on sample data, with no network and no backend.

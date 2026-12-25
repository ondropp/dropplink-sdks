# Changelog

All notable changes to the Dropplink Android SDK (`app.ondropp:dropplink-android`). The version is shared
with the iOS, Flutter and React Native SDKs ([docs/sdk-spec.md](../docs/sdk-spec.md)).

## Unreleased

Push receipts ([docs/push-receipts.md](../docs/push-receipts.md)):

- `DropplinkConfig.renderPushes` and `Dropplink.handlePushMessage(context, data)`: Dropplink pushes come as
  data messages the SDK draws, recording `dropplink_push_delivered`, and `dropplink_push_dismiss` on swipe-away
  (`PushDismissReceiver`). Receipts from a process without `initialize` are kept and sent at the next start.

Re-engagement contacts and push (spec section 11, Contacts):

- `setEmail`, `setPhone`, `setConsent(email, sms, whatsapp, version)` and `setPushToken` send the
  identified user's contact details, consent and this device's push token to `/v1/contact`, through the
  event queue (after the identify they belong to; consecutive calls merged into one request).
- The push token is kept across logout and sent again for each new user, with the phone's notification
  permission, re-checked at launch and when the app comes to the foreground.
- At every launch, when the app includes Firebase Messaging, the SDK reads the current FCM token itself
  (no Firebase dependency) and sends it when it changed, so a token rotated while the app was closed
  reaches the server even if the app never forwarded it. Off after the app's `setPushToken(null)` until
  it sets a token again. Consumer ProGuard rules keep the two Firebase methods it calls.
- The push token now goes to `POST /v1/push/device` and needs no login: an app without sign-up still gets
  push. Identify and logout no longer resend it (the server moves the phone between the user and the
  device); an unchanged token is sent again every 30 days. An app upgraded from the contact-only version
  registers its token once on the first launch.
- `setProfile` / `clearProfile`: the logged-in user's name, gender, birth year, city, language and custom
  fields, with the consent version, for demographics, targeting and `{{user.first_name}}` (docs/user-profiles.md).
  Sent with the contact queue and merged per field; a call without a consent version is dropped.
- `setTrackingEnabled(false)` tells the server once that the phone opted out (`{ tracking: false }`): no more
  broadcasts or journeys, order updates still go. Turning it back on sends the token again.
- `handlePushOpen(intent)` / `handlePushOpen(data)` reports a tap on a Dropplink notification: it tracks `dropplink_push_open` with the
  message id (once per message per launch) and opens the message's link through the deep link listener
  (spec section 11, Push opens).

## 0.2.1 - Unreleased

No Android changes. Released to keep the version shared with iOS 0.2.1; `sdkVersion` is now
`0.2.1`.

## 0.2.0 - 2026-11-26

In-app events, revenue and users (spec section 11).

- `Dropplink.track(name, props, revenue)` records an event: checked locally (snake_case name, up to 20
  props, no emails or phone numbers in values, revenue rounded to 2 decimals with an upper-case ISO 4217
  currency), written to `dropplink-queue.json` in `noBackupFilesDir` and sent to `/v1/events` in batches
  (up to 100 events / 60 KB). `eventId` and `ts` are fixed when `track` is called, so retries are safe.
- `Dropplink.identify(userId, email, phone)` and `Dropplink.logout()` send `/v1/identify` in queue order,
  so events after a login carry the user. Email and phone are SHA-256 hashed on the device; repeating the
  same user id is a no-op.
- `Dropplink.setTrackingEnabled(enabled)` / `isTrackingEnabled()`: `false` clears the queue and stops
  events and identify, persisted across launches. Attribution and deep links are unaffected.
- `Revenue(amount, currency, orderId)`. App-reported revenue; purchases that pay creators belong in the
  brand's server via `/v1/s2s/events`.
- The queue is sent 1 s after the last call, when the app goes to the background and after each successful
  init (never before it). Network errors, `429`, `5xx` and `stale_timestamp` back off from 1 s to 5 min
  (± 20%, honouring a longer `Retry-After`); other `401`s pause it until the next launch; `404
  unknown_install` re-runs init; `400` drops the batch. At most 1,000 events / 1 MB (oldest non-revenue
  events dropped first) and nothing older than 7 days.
- `sdkVersion` is now `0.2.0`.
- A custom-redirect link (`/w/<code>`) that opens the app anyway (Android 11 and older ignore the intent
  filter's `pathAdvancedPattern`) is sent on to its URL in a browser, from `/v1/deeplink`'s `redirectUrl`;
  the deep link listener gets nothing. The SDK's manifest adds a `<queries>` entry for browsers. The sample
  intent filters now leave `/w/` out.

## 0.1.0 - 2026-10-20

First release.

- `Dropplink.initialize(context, config)` sends `/v1/init` once per launch on a background thread, signed
  with HMAC-SHA256, including the Play Install Referrer until the install is attributed. Network errors,
  `5xx`, `429` and `stale_timestamp` are retried 3 times (1 s, 2 s, 4 s ± 20%); `invalid_key` and
  `platform_mismatch` stop the SDK until next launch.
- `setDeepLinkListener` delivers the deferred deep link after a fresh install and App Link opens, on the
  main thread. The latest link waits in memory until a listener is set.
- `handleDeepLink(Uri)` / `handleDeepLink(String)` resolve App Links through `/v1/deeplink`; links reported
  before init finishes are sent after it.
- `getAttribution()` (cached in `dropplink.json` in `noBackupFilesDir`) and `getInstallId()`.
- `Attribution.toMap()` / `DeepLink.toMap()` and `DropplinkConfig.platformWrapper` for the Flutter and
  React Native packages.
- minSdk 21. Only dependency: `com.android.installreferrer:installreferrer:2.2`. Consumer R8 rules keep the
  public API.

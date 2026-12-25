# Dropplink SDK spec

_v0.2 · 2026-10-22 · The single source of truth for what every Dropplink SDK does. Each platform's code
implements this document; a behaviour change lands here first, in the same commit as the code._

The wire contract (request/response shapes, signing) is owned by `dropp-attribution` and copied into
[`contract/`](../contract). This spec covers everything the wire contract doesn't: public API, storage,
retries, deep-link delivery and logging.

- [1. Platforms](#1-platforms)
- [2. Public API](#2-public-api)
- [3. Lifecycle](#3-lifecycle)
- [4. Requests and signing](#4-requests-and-signing)
- [5. Errors and retries](#5-errors-and-retries)
- [6. Storage](#6-storage)
- [7. Deep links](#7-deep-links)
- [8. Logging](#8-logging)
- [9. Rules every SDK follows](#9-rules-every-sdk-follows)
- [10. Testing](#10-testing)
- [11. Events, revenue and users](#11-events-revenue-and-users)
- [12. Web](#12-web)

## 1. Platforms

| Folder | Package | Language | Distribution | Min OS |
| --- | --- | --- | --- | --- |
| `android/` | `app.ondropp:dropplink-android` | Kotlin | Maven Central | Android 5.0 (API 21) |
| `ios/` | `Dropplink` | Swift | Swift Package Manager, CocoaPods | iOS 13 |
| `flutter/` | `dropplink` | Dart | pub.dev | Wraps the native SDKs |
| `react-native/` | `@ondropp/dropplink-react-native` | TypeScript | npm | Wraps the native SDKs |
| `web/` | `@ondropp/dropplink-web` | TypeScript | npm, and the script tag served on each link domain (`/_d/s.js`) | Evergreen browsers (ES2020); Node 18+ for `/server` |

**Native SDKs hold all the logic.** The Flutter and React Native packages are thin bridges: they forward
calls to the native SDK and convert results. No signing, storage or retry logic is duplicated in Dart or JS.
The web SDK is separate (section 12): a website has no install, so it shares no code with the app SDKs.

All five share one version number (`0.2.1`), released together (see [releasing.md](./releasing.md)). The
`sdkVersion` sent to the server is the SDK's own version, with a suffix for wrappers so the dashboard can
tell them apart: `0.2.1` (native), `0.2.1-flutter`, `0.2.1-rn`.

## 2. Public API

Names are the same on every platform, adapted to the language's conventions.

| Call | Does |
| --- | --- |
| `initialize(config)` | Starts the SDK. Call once, as early as possible (Android `Application.onCreate`, iOS `application(_:didFinishLaunchingWithOptions:)`). Sends `/v1/init` in the background. Safe to call again: later calls are ignored. |
| `setDeepLinkListener(listener)` | Receives every deep link: the deferred one after a fresh install, and App Link / Universal Link opens. A link that arrives before a listener is set is held in memory and delivered when one is set. |
| `handleDeepLink(url)` | Reports an App Link / Universal Link the OS opened the app with. Resolves it through `/v1/deeplink` and delivers the result to the listener. Ignores URLs that aren't `http(s)`. |
| `getAttribution()` | The last attribution the server returned (`type`, `method`, `linkId`, `source`, …), or `null` before the first successful init. Cached on disk. |
| `getInstallId()` | This install's id. Developers paste it into the dashboard's **Install debugger**. |
| `track(name, props?, revenue?)` | Records an in-app event (section 11). Validated, written to the on-disk queue and sent in the background. Never throws, never blocks. |
| `identify(userId, email?, phone?)` | Links the brand's own user id to this install, when the user signs up or logs in. `email` / `phone` are optional and hashed on the device before they leave it. |
| `logout()` | Unlinks the user (`/v1/identify` with `userId: null`). Events after it carry no user. |
| `setEmail(email)` / `setPhone(phone)` | The logged-in user's email / phone for re-engagement messages (section 11, Contacts). `null` removes it. Needs `identify` first. |
| `setConsent(email?, sms?, whatsapp?, version?)` | What the user chose on the app's consent screen, per channel. Only pass the channels the user saw a choice for. `version` names the consent text. |
| `setProfile(profile)` / `clearProfile()` | The logged-in user's profile (name, gender, birth year, city, language, custom; `consentVersion` required), merged with earlier ones; `clearProfile` removes it (section 11, Contacts). Needs `identify` first. [user-profiles.md](./user-profiles.md). |
| `setPushToken(token)` | This device's push token (FCM on Android; APNs or FCM on iOS). `null` removes it. Stored, sent for the identified user, sent again after every `identify`, and with the phone's notification permission, which the SDK checks itself. When the app includes Firebase Messaging, the SDK also reads the FCM token itself at every launch (Contacts and push, "Launch pickup"). |
| `handlePushOpen(data)` | A tap on a notification, with its payload. For a Dropplink message it tracks `dropplink_push_open` and opens the message's link (section 11, Push opens). Returns whether the notification was Dropplink's. |
| `setTrackingEnabled(enabled)` | `false` clears the queue and stops events and identify, persisted across launches (for consent). Install attribution and deep links keep working. Default `true`. |
| `isTrackingEnabled()` | The current setting. |

### Config

| Field | Required | Default | |
| --- | --- | --- | --- |
| `keyId` | yes | | `ak_…` SDK key id for this platform, from the dashboard |
| `secret` | yes | | The key's secret |
| `debug` | no | `false` | Turns on logging (section 8). Never ship `true`. |
| `baseUrl` | no | `https://attribution.ondropp.app` | For local testing against `http://10.0.2.2:4100` etc. |
| `renderPushes` | no | `false` | Android: the app passes messages to `handlePushMessage`, so Dropplink pushes come as data messages the SDK draws (section 11, Push rendering). |
| `appGroup` | no | none | iOS: the App Group shared with the Notification Service Extension, for delivery receipts (section 11, Push receipts). |

### Types

```
DeepLink    { path: String, params: Map<String, String>, url: String?, isDeferred: Boolean }
Revenue     { amount: Double, currency: String, orderId: String? }
Attribution { type: "attributed" | "organic", method: "install_referrer" | "fingerprint" | "none",
              clickId?, linkId?, campaignId?, creatorId?, source?, confidence?, attributedAt? }
```

`DeepLink.url` is the opened URL for App Link opens and `null` for deferred links. `isDeferred` is `true`
only for the link delivered by `/v1/init` after a fresh install.

### Signatures

| | `track` | `identify` | `Revenue` |
| --- | --- | --- | --- |
| Kotlin | `track(name: String, props: Map<String, Any?>? = null, revenue: Revenue? = null)` (`@JvmStatic @JvmOverloads`) | `identify(userId: String, email: String? = null, phone: String? = null)` | `data class Revenue(val amount: Double, val currency: String, val orderId: String? = null)` |
| Swift | `track(_ name: String, props: [String: Any]? = nil, revenue: Revenue? = nil)` | `identify(userId: String, email: String? = nil, phone: String? = nil)` | `struct Revenue { amount: Double; currency: String; orderId: String? }` |
| Dart | `Future<void> track(String name, {Map<String, Object?>? props, Revenue? revenue})` | `Future<void> identify(String userId, {String? email, String? phone})` | `class Revenue { double amount; String currency; String? orderId }` |
| TypeScript | `track(name: string, options?: { props?: EventProps; revenue?: Revenue }): void` | `identify(userId: string, traits?: { email?: string; phone?: string }): void` | `{ amount: number; currency: string; orderId?: string }` |

| | `setConsent` | `setPushToken` |
| --- | --- | --- |
| Kotlin | `setConsent(email: Boolean? = null, sms: Boolean? = null, whatsapp: Boolean? = null, version: String? = null)` (`@JvmStatic @JvmOverloads`) | `setPushToken(token: String?)` (FCM) |
| Swift | `setConsent(email: Bool? = nil, sms: Bool? = nil, whatsapp: Bool? = nil, version: String? = nil)` | `setPushToken(_ deviceToken: Data?)` (APNs) and `setPushToken(fcmToken: String?)` |
| Dart | `Future<void> setConsent({bool? email, bool? sms, bool? whatsapp, String? version})` | `Future<void> setPushToken(String? token)`; iOS: `setApnsToken(String? hexToken)` |
| TypeScript | `setConsent(consent: { email?: boolean; sms?: boolean; whatsapp?: boolean; version?: string }): void` | `setPushToken(token: string \| null): void`; iOS: `setApnsToken(hexToken: string \| null): void` |

`setEmail(email)` / `setPhone(phone)` take a nullable string everywhere.

| | `handlePushOpen` |
| --- | --- |
| Kotlin | `handlePushOpen(intent: Intent?): Boolean` and `handlePushOpen(data: Map<String, String?>?): Boolean` |
| Swift | `@discardableResult handlePushOpen(userInfo: [AnyHashable: Any]) -> Bool` |
| Dart | `Future<bool> handlePushOpen(Map<String, dynamic>? data)` |
| TypeScript | `handlePushOpen(data: Record<string, unknown> \| null \| undefined): Promise<boolean>` (never rejects) |

| | `handlePushMessage` (Android draws; section 11, Push rendering) |
| --- | --- |
| Kotlin | `handlePushMessage(context: Context, data: Map<String, String>?): Boolean` |
| Swift | none: `handleNotificationResponse(_ response: UNNotificationResponse) -> Bool` (open or dismiss) and the `DropplinkNotificationService` extension instead |
| Dart | `Future<bool> handlePushMessage(Map<String, dynamic>? data)` (`false` on iOS) |
| TypeScript | `handlePushMessage(data: Record<string, unknown> \| null \| undefined): Promise<boolean>` (`false` on iOS, never rejects) |

`logout()`, `setTrackingEnabled(enabled)` and `isTrackingEnabled()` keep their names everywhere
(Swift: `Dropplink.isTrackingEnabled` is a static property; Dart and TypeScript return `Future<bool>` /
`Promise<bool>` because the value lives in the native SDK).

### Example (Kotlin)

```kotlin
class App : Application() {
    override fun onCreate() {
        super.onCreate()
        Dropplink.initialize(this, DropplinkConfig(keyId = BuildConfig.DROPPLINK_KEY_ID, secret = BuildConfig.DROPPLINK_SECRET))
        Dropplink.setDeepLinkListener { link -> router.open(link.path, link.params) }
    }
}
// In the launcher activity's onCreate and onNewIntent:
intent?.data?.let { Dropplink.handleDeepLink(it) }
```

## 3. Lifecycle

On `initialize`, on a background thread:

1. Load or create the **install id**: a random UUID v4, created on the first launch after install and
   persisted (section 6). Never regenerated, not even after an error.
2. **Android only, until attributed:** read the Play Install Referrer (`com.android.installreferrer:installreferrer`).
   Parse `click_id` out of the raw string. If the API fails or isn't available, send no `installReferrer`
   this launch and try again next launch. Once a response has said `attributed`, stop reading it.
3. Build and send `POST /v1/init` (section 4).
4. On `200`: store `attribution`; if `attribution.type == "attributed"`, set the `attributed` flag. If
   `deepLink` is non-null, deliver it to the listener with `isDeferred = true`. The server sends it at most
   once per install, so the SDK never stores or re-delivers it.
5. On failure: section 5. The next app launch tries again from step 1.

One init per process launch. `handleDeepLink` calls made before init finishes are queued and sent after
it, so the install exists on the server first.

## 4. Requests and signing

Exactly as [`dropp-attribution` docs/api/sdk-api.md](../../dropp-attribution/docs/api/sdk-api.md):

```
X-Key-Id:    <keyId>
X-Timestamp: <unix seconds>
X-Signature: hex(HMAC_SHA256(key = UTF-8 secret, msg = timestamp + "\n" + hex(SHA256(body bytes))))
Content-Type: application/json
```

- Serialize the body **once** to bytes, sign those bytes, send those bytes.
- Timestamp in **seconds**, never milliseconds.
- Lower-case hex.
- Timeouts: 10 s connect, 10 s read.

### `/v1/init` body

| Field | Android | iOS |
| --- | --- | --- |
| `installId` | stored UUID | stored UUID |
| `platform` | `"android"` | `"ios"` |
| `appVersion` | `versionName` (fallback `"unknown"`) | `CFBundleShortVersionString` (fallback `"unknown"`) |
| `sdkVersion` | section 1 | section 1 |
| `device.model` | `Build.MODEL` | hardware identifier from `utsname.machine`, e.g. `iPhone16,1` |
| `device.osVersion` | `Build.VERSION.RELEASE` | `UIDevice.current.systemVersion` |
| `device.locale` | BCP 47, e.g. `en-IN` | BCP 47, e.g. `en-IN` |
| `device.timezone` | IANA name, e.g. `Asia/Kolkata` | `TimeZone.current.identifier` |
| `device.screen` | `{ w, h, dpr }` from display metrics, integer pixels | `{ w, h, dpr }` in pixels (`bounds × scale`) |
| `installReferrer` | `{ raw, clickId?, referrerClickTs?, installBeginTs? }` until attributed | never sent |
| `reinstallKey` | never sent | Keychain UUID (section 6), on every init; left out if the Keychain can't be read |

Truncate strings to the contract's max lengths (model 100, osVersion 32, locale 35, timezone 64) rather
than letting the server reject the request.

## 5. Errors and retries

| Response | SDK does |
| --- | --- |
| Network error, timeout, `5xx`, `429` | Retry up to 3 times in this launch, backoff 1 s, 2 s, 4 s (± 20% jitter). Then give up until next launch. |
| `401 stale_timestamp` | Same as above, and log "Device clock looks wrong" in debug mode. |
| `401 invalid_key` | Stop. No retries this launch. Log loudly in debug mode: the key is unknown, revoked or the app was deleted. |
| `400 platform_mismatch` | Stop. Log: "This is a <platform> key, used in an <other> app". |
| Any other `4xx` | Stop. Log the `error.code`, `message` and `details`. It's an SDK bug or bad config, and retrying won't help. |

Errors never reach the host app as exceptions. Public calls never throw (except the config validation
below) and never block the main thread.

`initialize` with an empty `keyId`, a `keyId` not starting with `ak_`, or an empty `secret` logs an error
and disables the SDK (in debug builds of the host app it may throw / assert, so the mistake is caught
early).

## 6. Storage

| Key | Value |
| --- | --- |
| `installId` | UUID string |
| `attributed` | boolean |
| `attribution` | the last attribution JSON |
| `trackingEnabled` | boolean, absent = `true` |

Android: a JSON file `dropplink.json` in `Context.noBackupFilesDir`. iOS: `UserDefaults(suiteName: "app.ondropp.dropplink")`.

The event queue (section 11) is a separate JSON file, `dropplink-queue.json`, in the same directory on
Android and in `Application Support/Dropplink/` on iOS (excluded from backup). It is rewritten atomically
(write to a temp file, then rename) on every change, so a kill mid-write never corrupts it. A file that
fails to parse is discarded with a debug log, never a crash.
The secret is never stored by the SDK; it lives in the app's build config.

iOS also keeps `reinstallKey`, a lower-case UUID, in the Keychain (generic password, service
`app.ondropp.dropplink`, account `reinstallKey`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, not
synchronizable). It survives the app being deleted, unlike UserDefaults, so a reinstall arrives with a new
`installId` and the old key: the server marks the install `reinstallOf` the earlier one and doesn't bill it.
It is never shared with other apps, never leaves the device through iCloud or a backup, and the server
stores only a hash scoped to the app. Android has no storage that survives uninstall, so it sends none.

Why `noBackupFilesDir` on Android: Auto Backup restores `SharedPreferences` onto a new phone, and two
devices would then share one install id. Files in `noBackupFilesDir` are never backed up, so brands don't
need to edit their backup rules.

## 7. Deep links

Two sources, one listener:

| Source | How it arrives | `isDeferred` | `url` |
| --- | --- | --- | --- |
| Fresh install from a link | `deepLink` in the `/v1/init` response | `true` | `null` |
| App already installed, link tapped | OS opens the app with the URL → app calls `handleDeepLink(url)` → `POST /v1/deeplink` | `false` | the URL |

- `/v1/deeplink` returning `{ clickId: null, deepLink: null }` means the URL isn't a Dropplink link for this
  app: deliver nothing.
- `clickId` set but `deepLink: null` means the link has no deep link path: deliver nothing (the click is
  still recorded server-side).
- `redirectUrl` set means the link has a custom redirect and must not stay in the app (it was shared as
  `/w/<code>`, but the OS opened the app anyway): open `redirectUrl` in a browser, never through the app's
  own link handling, and deliver nothing. Android does this; iOS doesn't yet (the AASA excludes `/w/*`).
- Listener callbacks run on the main thread / main isolate / JS thread.
- If no listener is set yet, keep the **latest** pending link in memory and deliver it as soon as one is set.
  Never persist it.

## 8. Logging

Off unless `debug: true`. Tag / subsystem `Dropplink`. On every init in debug mode, log:

```
Dropplink: install id 6f1c2a9e-… (paste into Dropplink → Install debugger)
Dropplink: init 200 attributed via install_referrer, link 6711a0…, deep link /product/123
```

Never log the secret, the signature or full request bodies. Device details and the install id are fine.

## 9. Rules every SDK follows

1. **Never crash or slow the host app.** All work off the main thread; every failure caught.
2. **No third-party dependencies** beyond what the platform requires (Android: the Play Install Referrer
   library). Use the platform's HTTP, JSON and crypto. Fewer dependencies, fewer conflicts in brands' apps.
3. **Small public surface.** Only section 2 is public. Everything else is `internal` / not exported, so it
   can change without a major version.
4. **Unknown response fields are ignored**, so the server can add fields without breaking old SDKs.
5. **Privacy:** no advertising ids, no contacts, no location. Only what section 4 lists. Everything an SDK
   sends or stores is listed for brands in [privacy.md](./privacy.md); a change here updates it, and
   [store-disclosures.md](./store-disclosures.md) and the iOS privacy manifest when a data type changes.
6. **Semantic versioning.** Breaking a section 2 API is a major version.

## 10. Testing

Every native SDK has unit tests that:

1. Reproduce every `signature` in `contract/hmac/vectors.json`.
2. Build an init body and check it has the fields and types of `contract/init/request.<platform>.json`.
3. Parse `contract/init/response.attributed.json`, `response.organic.json` and every `deeplink/response.*.json`.
4. Check the retry rules of section 5 against a fake HTTP layer.
5. Check a pending deep link is delivered once a listener is set.
6. Build an events body and an identify body matching `contract/events/request.json` and
   `contract/identify/request.json` / `request.logout.json`; parse `contract/events/response.partial.json`.
7. Check the queue rules of section 11: the response table, the caps and drop order, ordering of
   identify before later events, persistence across a restart, and `setTrackingEnabled(false)`.
8. Check local validation against each event in `contract/events/invalid/`: `name-not-snake-case` and
   `negative-revenue` are dropped; `currency-lower-case` is upper-cased and `three-decimals` rounded
   (section 11), so both are sent fixed; `event-id-not-uuid` and `ts-not-integer` can't happen because
   the SDK creates `eventId` and `ts` itself. A new fixture with no expectation fails the test.

Wrappers test their bridge (method names, argument conversion) with the platform's mocking tools.

`scripts/sync-contract.sh` re-copies the fixtures from the server repo. Run it whenever the server's
`npm run fixtures` output changes, and commit the result.

## 11. Events, revenue and users

Server side: `/v1/events` and `/v1/identify` in
[`dropp-attribution` docs/api/sdk-api.md](../../dropp-attribution/docs/api/sdk-api.md). Revenue the app
reports is shown as **app-reported**. Revenue that pays creators comes from the brand's server
(`/v1/s2s/events`), so the docs tell brands to send purchases from their backend and use `track` for the
funnel.

### `track`

The SDK creates the `eventId` (UUID v4) and `ts` (unix **seconds**, device clock) when `track` is called,
and stores both with the event, so every retry sends the same values. It then checks the event locally
and, if it's invalid, logs why (debug mode) and drops it, instead of letting the server reject it:

| Rule | Locally |
| --- | --- |
| `name` matches `^[a-z][a-z0-9_]{0,63}$` | Drop the event |
| At most 20 props; keys `^[A-Za-z0-9_]{1,40}$` | Drop the bad keys; keep 20 valid ones (the first 20 by insertion order where the platform's map keeps order, else by sorted key, as on iOS) |
| Prop values: string ≤ 256 chars, finite number, boolean, null | Truncate long strings to 256; drop other value types (lists, maps, NaN) |
| Prop value contains an email or is a phone number (server's `pii.ts` rules) | Drop the prop (the server would drop it anyway) |
| `revenue.amount` finite and ≥ 0 | Drop the event (refunds come from the brand's server) |
| `revenue.amount` more than 2 decimals | Round half-up to 2 decimals |
| `revenue.currency` | Trim and upper-case; must then match `^[A-Z]{3}$`, else drop the event |
| `revenue.orderId` 1–128 chars | Empty → omitted; longer → drop the event |

The server's PII rules, ported exactly: an email is `[^\s@]+@[^\s@]+\.[^\s@]{2,}` anywhere in the value; a
phone is the whole value, after removing spaces, `(`, `)`, `.` and `-`, matching `^\+\d{10,15}$` or
`^(?:0|91)?[6-9]\d{9}$`.

### `identify` and `logout`

- `userId` is trimmed; 1–128 chars, and not an email or a phone number (same rules), else the call is
  dropped with a debug log. Brands should pass an opaque id.
- `email`: trimmed, lower-cased, must contain `@`; sent as `traits.emailHash` = lower-case hex
  SHA-256 of the UTF-8 bytes. `phone`: spaces, `-`, `(`, `)` and `.` removed; must then match
  `^\+[1-9]\d{7,14}$` (E.164), else that trait is dropped with a debug log. Sent as `traits.phoneHash`.
  Plain values never leave the device and are never stored.
- Calling `identify` with the same user id as the last one queued or sent is a no-op (traits included),
  so brands can call it on every launch. The last identified user id is kept in the queue file's
  metadata. The server allows 5 identifies a minute per install, so this matters.
- `logout()` queues `{ userId: null }` (no traits) and forgets the last user id.

### Contacts and push (Engage)

Server side: `POST /v1/contact` and `POST /v1/push/device` in
[`dropp-attribution` docs/api/sdk-api.md](../../dropp-attribution/docs/api/sdk-api.md). Contacts belong to
the identified user, so a contact call before `identify` (no `lastUserId`) is dropped with a debug log. The
push token belongs to the device and needs no login (push-plan section 4.1): an app without accounts still
gets push, and after `identify` the server reaches the phone as that user.

- Each call appends a `contact` entry to the queue, after the identify it belongs to. When the last entry
  in the queue is already a `contact`, the new fields are merged into it instead (later values win;
  `consent` is merged per channel, `profile` per field and its `custom` per key), so a burst of calls sends one request.
- `profile` (push-plan 4.4, P-5): dropped with a debug log without a 1–64 character `consentVersion`; a field that
  breaks the rules in [user-profiles.md](./user-profiles.md#fields) is left out with a debug log, the rest sent.
  `clearProfile` sends `"profile": null`. Minors, sensitive keys and the app setting are the server's job.
- An entry holds only the fields the app set: absent means "leave as it is", `null` means "remove".
- `email`: trimmed, lower-cased; must match `^[^\s@]+@[^\s@]+\.[^\s@]{2,}$` and be at most 254 chars, else
  the call is dropped with a debug log. `phone`: spaces, `-`, `(`, `)` and `.` removed; must then match
  `^\+[1-9]\d{7,14}$` or `^[6-9]\d{9}$` (an Indian mobile; the server adds `+91`). `version`: trimmed,
  1–64 chars, else omitted. `consent` with no channel set is ignored.
- Unlike identify traits, the plain email and phone are sent (the server encrypts them) and sit in the
  queue file, in the app's private no-backup storage, until sent. Never logged.
- **Push.** The token (16–4096 chars, else dropped) is kept in the queue file's metadata (`pushToken`,
  `pushProvider`: `fcm` or `apns`, the APNs token as lower-case hex),
  across logout and `setTrackingEnabled(false)`. A `push_device` entry `{ push: { token, provider,
  permission } }` is queued, logged in or not, when the token or the permission differs from the last one
  queued (`pushSent`, `d:<provider>:<token>|<permission>`), or the last was queued 30 days ago or more
  (`pushSentAt`, Unix seconds), so the server sees a live token refreshed well inside its 270-day expiry. It is
  sent alone to `/v1/push/device`; a newer `push_device` entry replaces one still waiting. `permission` is
  whether the phone shows notifications now (Android: `NotificationManager.areNotificationsEnabled()`, API 24+,
  else `true`; iOS: authorization `authorized`, `provisional` or `ephemeral`). The SDK checks it after every
  successful init, whenever the app comes to the foreground and when tracking is turned back on. Identify and
  logout don't touch it: the server moves the device between the user and the device. `setPushToken(null)`
  queues `push: null` and forgets the token. A `pushSent` without the `d:` prefix (an SDK from before the
  device endpoint) never matches, so an upgraded app registers its token once.
- **Launch pickup.** After every successful init, when the app includes Firebase Messaging, the SDK reads
  its current FCM token itself, with no compile-time dependency on Firebase (Android: reflection on
  `FirebaseMessaging.getInstance().getToken()`, awaited up to 10 s on a background thread; iOS:
  `FIRMessaging.messaging().FCMToken` when `FIRApp.defaultApp` exists). When it differs from the stored
  token it replaces it (provider `fcm`), then the permission check above runs, so a token rotated while the
  app was closed reaches the server even if the app never forwarded it. No Firebase, Firebase not
  configured, no token yet or a timeout: nothing happens, and it is tried again on the next launch. It is
  skipped after the app's `setPushToken(null)` (persisted as `pushAutoOff` in the queue file, kept on
  `setTrackingEnabled(false)`, cleared by the app's next non-null `setPushToken`) and, on iOS, while the
  stored token is an APNs one (the app sends through APNs directly; an FCM token as well would deliver
  twice). A token rotated while the app runs still needs the app's `setPushToken` (`onNewToken`,
  `onTokenRefresh`), or waits for the next launch. Android consumer ProGuard rules keep the two
  Firebase methods it calls.
- Sent alone to `/v1/contact`, like an identify. `200`: remove it; log each `warnings` entry
  (`consent_unsubscribed`: the user unsubscribed from that channel, only the brand's server can opt them
  back in). `400 invalid_email` / `invalid_phone` and `409 not_identified` fall under "other `4xx`": remove
  and log. Everything else as for events.
- `setTrackingEnabled(false)` stops contact calls too, and clears `pushSent` with the queue. When a push token is
  stored, it then queues one `push_device` entry `{ "tracking": false }`, sent to `/v1/push/device` while tracking
  is off (the only request that is): the server keeps the token but stops marketing to the phone (push-plan 4.4,
  P-3). A second `false` sends nothing. `setTrackingEnabled(true)` queues the token again, which tells the server
  tracking is back on.

### Push opens

Every push Dropplink sends carries, in its data payload, `dropplink_mid` (the message id) and, when the
message has a link, `dropplink_link` (an `https` Dropplink link). The app passes the tapped
notification's payload to `handlePushOpen`: Android the intent the tap opens (its extras) or
`RemoteMessage.data`; iOS `response.notification.request.content.userInfo` from
`userNotificationCenter(_:didReceive:withCompletionHandler:)`; Flutter and React Native the message's data map
(only string values are passed to the native SDK).

- Not Dropplink's: `dropplink_mid` missing, or not 1–64 of `A-Z a-z 0-9 _ -` after trimming. Returns
  `false` and does nothing else, so the app handles its own notifications.
- Dropplink's: returns `true` and tracks `dropplink_push_open` with `props: { message_id }`, through the
  normal queue (so it obeys `setTrackingEnabled`, carries the identified user and is retried). The
  same message id is recorded once per launch (the last 50 are remembered), since activities can be
  given the same intent again.
- `dropplink_link`, when it is `http(s)`, is then handled exactly like `handleDeepLink`: resolved
  through `/v1/deeplink` and delivered to the deep link listener. Other schemes are ignored.
- The server counts these events per message for the message's open rate.

### Push rendering

Android only, when `DropplinkConfig.renderPushes` is `true`. The device registers with `push.render: true`
on `/v1/push/device`, and the push-key memo includes it, so turning it on re-sends the token. From then on
the server sends that device data-only FCM messages (no `notification` block) whose data adds:

| Key | Value |
|---|---|
| `dropplink_render` | `"1"` |
| `dropplink_title`, `dropplink_body` | The notification text |
| `dropplink_image` | `https` image URL (optional) |
| `dropplink_sound` | `default` or a sound file name (optional; absent means silent) |
| `dropplink_channel` | Android notification channel (optional) |
| `dropplink_tag` | Collapse key: a newer push with the same tag replaces the older one (optional) |

`handlePushMessage(context, data)` returns `false` unless `dropplink_render` is `"1"` and the message id
and title are valid. Otherwise it draws the notification (tap: the launcher activity with the data as
extras; delete intent: the SDK's dismiss receiver) and returns `true`. Flutter and React Native forward
string values only, and only when `dropplink_render` is `"1"`; on iOS they return `false`.

### Push receipts

`dropplink_push_delivered` and `dropplink_push_dismiss`, with `props: { message_id }`, through the normal
queue. Each (event, message) pair is tracked once per launch.

- Android: delivered when `handlePushMessage` showed the notification (not when the app's notifications
  are off); dismissed from the delete intent. Without an initialized SDK in the process, receipts are
  written to `dropplink-receipts.json` (no-backup storage, at most 200) and tracked at the next `start`.
- iOS: every Dropplink push has `mutable-content: 1` and `category: "dropplink"`. The
  `DropplinkNotificationService` extension appends the message id to the App Group's UserDefaults key
  `dropplink.delivered` (at most 200). The app drains it, when `DropplinkConfig.appGroup` is set, at init
  and on every foreground (with the push-token sync). `initialize` adds the `dropplink` category with
  `.customDismissAction` to the app's categories. `handleNotificationResponse` tracks the dismissal for
  `UNNotificationDismissActionIdentifier` and handles any other action as `handlePushOpen`.

Setup for apps: [push-receipts.md](./push-receipts.md).

### The queue

`track`, `identify` and `logout` append an entry to the on-disk queue and return. Entries keep their
order, so an identify always reaches the server before the events tracked after it.

```
{ "v": 1, "lastUserId": "user_8812" | null,
  "items": [ { "kind": "event", "eventId", "name", "ts", "props"?, "revenue"? },
             { "kind": "identify", "userId": "user_8812" | null, "traits"? },
             { "kind": "contact", "email"?, "phone"?, "consent"?, "consentVersion"?, "push"? } ],
  "pushToken"?: "…", "pushProvider"?: "fcm" | "apns", "pushSent"?: "d:<provider>:<token>|<permission>",
  "pushSentAt"?: 1766700000, "pushAutoOff"?: true }
```

**When it sends:** 1 s after the last `track`/`identify` (debounce), when the app goes to the background,
and right after every successful `/v1/init`. Never before this launch's init has succeeded, because the
server must know the install. One flush at a time.

**A flush** takes items from the head: an `identify` is sent alone to `/v1/identify`, a `contact` alone to
`/v1/contact`; otherwise up to 100
consecutive events (stopping before the next identify or contact) and at most 60 KB of body go in one
`/v1/events` request. It repeats until the queue is empty or a request fails.

| Response | Do |
| --- | --- |
| `200` (events) | Remove every event in the batch: accepted, duplicates and rejected. Log each `rejected` entry and each `warnings` entry in debug mode. |
| `200` (identify) | Remove it. |
| `429`, `503`, other `5xx`, network error, timeout | Keep everything. Retry with exponential backoff: 1 s, 2 s, 4 s … capped at 5 min, ± 20% jitter. A `Retry-After` header (seconds) wins when it is longer. |
| `401 stale_timestamp` | As above, and log "Device clock looks wrong". |
| Other `401` | Keep everything; stop sending until the next launch. Log loudly. |
| `404 unknown_install` | Run `/v1/init` again, then retry. If that init fails, or the retry gets `404 unknown_install` again, back off as for `503` (never loop init → events). |
| `400`, or any other `4xx` (`403`, `413`, a `404` that isn't `unknown_install`) | The batch is malformed (an SDK bug) or the identify was refused: remove that batch / identify and log the `error`. Keeping it would block everything queued behind it. |
| Anything else (e.g. `3xx`) | As for `503`. |

The backoff resets after any `200`. Retries continue for as long as the process lives; whatever is left
is sent on the next launch.

**Caps:** at most 1,000 events and 1 MB in the file. When adding an event would exceed either, drop the
oldest **non-revenue** event first; if only revenue events are left, drop the new event if it has no
revenue, else the oldest revenue event. Identify and contact entries are never dropped. On load and before every
flush, drop events whose `ts` is more than 7 days old (the server rejects them).

**`setTrackingEnabled(false)`** empties the queue (and `lastUserId`), stops `track`, `identify`, `logout`
and flushing (except the one tracking-off notice, Contacts and push), and persists the setting. `setTrackingEnabled(true)` resumes; nothing tracked while it was
off is recovered.

### Logging (debug mode)

```
Dropplink: track add_to_cart (queued, 3 waiting)
Dropplink: events 200: 3 accepted, 0 duplicates, 0 rejected
Dropplink: event "Add To Cart" dropped: name must be snake_case, e.g. add_to_cart
Dropplink: identify user_8812 sent
```

Never log prop values, email, phone, or hashes.

## 12. Web

A website has no install and can't keep a secret, so the web SDK has two halves with two keys. The wire
contract is dropp-attribution's [web-api.md](../../dropp-attribution/docs/api/web-api.md) (the script) and
[s2s-api.md](../../dropp-attribution/docs/api/s2s-api.md) (orders).

| Half | Import | Key | Sends |
| --- | --- | --- | --- |
| Script | `dist/dropplink.min.js` (served as `/_d/s.js` on the app's link domain; sets `window.dropplink`), or `init(config)` from `@ondropp/dropplink-web` | The app's web key `pk_<16 hex>`: public, accepted only from the app's `web.domains` | Behaviour: page views, engaged time, funnel events, an unverified identify. Never money. |
| Server | `@ondropp/dropplink-web/server` | The server key `sk_<id>.<secret>` | Orders and refunds (`/v1/s2s/events` with `visitorId` or `clickId`), deletion |

### Script

**Start.** No-op without `window` (SSR), without a key matching `^pk_[a-f0-9]{16}$` (logs an error), or when
`navigator.webdriver` is true. Config: `key`, `endpoint`, `consent` (`granted` | `required`), `spa`,
`cookieDomain`, `respectGlobalPrivacyControl` (default `true`), `debug`. The script tag reads them from `window.DropplinkConfig` or its `data-*` attributes, and
when served as `…/s.js` with no endpoint given, sends to `…/e` on the same origin. Calls queued before load in
`window.dropplink.q` are replayed in order.

**Storage** (localStorage, all JSON): `dl_vid` (visitor UUID), `dl_sess` (`{ id, last, click? }`), `dl_click`
(`{ id, t }`), `dl_q` (`{ v: 1, items: [{ qid, at, item }] }`), `dl_uid`, `dl_consent`. Cookies, first-party,
`path=/`, `samesite=lax`, `secure` on https, optional `domain`: `dropp_vid` (395 days) and `dropp_click_id`
(30 days).

**Landing.** UTM tags (`source`, `medium`, `campaign`, `content`, `term`, ≤ 128 chars) and `dropp_click_id` are
read from the URL. A valid click is saved only if none is saved yet (first touch, 30 days); with consent
`required` it is held in memory until `grant()` (below). `dropp_click_id` is then removed from the address bar with `history.replaceState`, keeping
`history.state`; UTM tags stay.

**Sessions.** A session continues while the last activity is under 30 minutes old, unless this page load
landed with a click different from the session's, or (without a click) with UTM tags. The first event of a page
load carries `utm` and `clickId`; the first event of a new session also carries `referrer`.

**Page views.** One on start, and (unless `spa: false`) after `pushState`, `replaceState` and `popstate` when
`pathname + search` changed. `path` is `location.pathname` (≤ 512), `title` ≤ 200.

**Engaged time.** Visible time on the page, sent as an `engage` item (own UUID) when the URL changes or the page
is hidden, if at least 1 s.

**Calls.** `track(name, props?)` (name `^[a-z][a-z0-9_]{0,63}$`; props cleaned as in section 11, including the
PII rules), `identify(userId)` (1–128 chars, not an email or phone; sent once per change), `logout()`,
`grant()`, `revoke()` (clears every key and both cookies), `getVisitorId()` (`null` before consent),
`getClickId()`, `flush()`.

**Consent `required`.** Until `grant()` nothing is written to localStorage or cookies: the session, the
identified user id and the landing's click (or one already stored, which is read but not rewritten) live in
memory, no visitor id is created, items wait in memory (the latest 50; the first carries the click as usual)
and nothing is sent. `getClickId()` returns the click held in memory. `grant()` persists them (the click as
`dl_click` with its landing time and the `dropp_click_id` cookie for the rest of its 30 days, if none is stored
yet) and sends. `revoke()` also forgets the click held in memory. With consent `granted` the click is stored at
once, as described under Landing.

**Global Privacy Control.** Unless `respectGlobalPrivacyControl` is `false`, when `navigator.globalPrivacyControl
=== true` the script behaves as if consent were never granted, and more strictly: on start it clears every key
except `dl_consent` and both cookies; it stores nothing (not even the click), queues nothing, sends nothing;
`grant()` is ignored (logged in debug mode), `revoke()` clears without writing `dl_consent`; `getVisitorId()`
and `getClickId()` return `null`. Page views and sessions still run in memory, and `dropp_click_id` is still
removed from the address bar. The script tag reads it as `data-respect-global-privacy-control="false"`.

**Queue and sending.** At most 200 items (dropping page views and engage items first), items older than 24 h
dropped. A flush 2 s after the last item, at once from 20 items; on hide or `pagehide`, one batch with
`keepalive`. A batch is ≤ 50 items and ≤ 60,000 characters: `{ key, visitorId, sdkVersion: "<version>-web",
items }`, posted with `fetch` as `text/plain;charset=UTF-8` (no preflight), `credentials: "omit"`.

| Response | Do |
| --- | --- |
| `2xx` | Remove the batch; reset the backoff |
| `0`, `404`, `405`, `502` from a custom endpoint | Retry the same batch on the default endpoint (the API host) |
| `401`, `403` | Stop sending this page view; log the server's message |
| `400`, `413` | Remove the batch (it would block the rest) |
| Anything else, or no response | Keep it; retry after max(`Retry-After`, backoff): 2 s doubling, up to 5 min, ± 20% |

### Server

| Call | Does |
| --- | --- |
| `new DropplinkServer({ serverKey, baseUrl?, timeoutMs?, maxRetries?, fetch? })` | Throws if `serverKey` isn't `sk_<16 hex>.<secret>`, or in a browser. |
| `track(event \| events)` | `POST /v1/s2s/events`. `ts` may be a `Date`. Empty ids are left out; a malformed `clickId` or `visitorId` is left out with an `unknown_click` / `unknown_visitor` warning, because the server would reject the whole event. Batches of ≤ 100 events and 60 KB; `rejected[].index` maps back to the caller's list. |
| `deleteUser(userId)`, `getDeletion(requestId)` | `DELETE /v1/s2s/users/:userId`, `GET /v1/s2s/deletions/:requestId` |
| `readVisitorId(cookieHeader)`, `readClickId(cookieHeader)` | The valid `dropp_vid` / `dropp_click_id` from a `Cookie` header, or `null` |

Retries: network errors, timeouts (10 s), `429` and `5xx`, `maxRetries` (default 3) times, 1 s / 2 s / 4 s ± 20%,
a longer `Retry-After` winning (≤ 60 s); then, and at once for other statuses, throws `DropplinkError`. The
server half throws, unlike the app SDKs: it runs in the brand's backend, where a lost order must be visible.

### Release

`scripts/sync-web-script.sh` builds the script and copies it to dropp-attribution's `assets/dropplink-web.js`,
which the server serves as `/_d/s.js`. Its first line must be `/* dropplink-web <version> …` (checked by the
server's tests).

### Testing

The script runs in jsdom against `contract/web/request.json` (shape), with a fake `fetch` and fake timers: the
landing, first touch, sessions, SPA page views and engaged time, validation, consent, Global Privacy Control, the response table and
the fallback. The server half is tested against `contract/s2s/*` and `contract/schemas/s2s-events-*.json`.

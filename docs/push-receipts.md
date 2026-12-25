# Push delivery and dismiss receipts

A broadcast report counts **sent** (the provider accepted the push), **opened** (`handlePushOpen`) and,
with this setup, **delivered** (the push reached the phone) and **dismissed** (the user swiped it away).
Both are optional. A phone that isn't set up for them still gets every push; it just doesn't count
toward delivered or dismissed, so the delivered count is a floor.

| Platform | Delivered | Dismissed | What you add |
|---|---|---|---|
| Android | yes | yes | `renderPushes = true` and one line in your `FirebaseMessagingService` |
| iOS | yes | yes (native apps) | A Notification Service Extension and an App Group; `handleNotificationResponse` for dismissals |
| Flutter / React Native, Android | yes | yes | `renderPushes: true` and `handlePushMessage` in the foreground and background handlers |
| Flutter / React Native, iOS | yes | no | The same Notification Service Extension |

The events are `dropplink_push_delivered` and `dropplink_push_dismiss` with `props: { message_id }`. They
go through the normal queue, so they obey `setTrackingEnabled(false)`, like `dropplink_push_open`.

## Android

A normal FCM notification is drawn by the system while the app is in the background, and the app is never
told. So a phone that opts in gets Dropplink pushes as **data messages**: FCM hands them to your
`FirebaseMessagingService` every time, and the SDK draws the notification and records the delivery.

```kotlin
Dropplink.initialize(this, DropplinkConfig(keyId = "ak_…", secret = BuildConfig.DROPPLINK_SECRET, renderPushes = true))

class MyMessagingService : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        if (Dropplink.handlePushMessage(this, message.data)) return
        // your own messages
    }
    override fun onNewToken(token: String) = Dropplink.setPushToken(token)
}
```

- **Turn it on only with the handler in place.** `renderPushes = true` tells the server this phone draws
  Dropplink pushes itself. If nothing calls `handlePushMessage`, they won't show. The setting goes to
  the server with the push token. An app update that adds or removes it changes how the next push is sent.
- **The notification.** It shows the title, body and image (downloaded with a 5 s timeout), using the
  message's Android channel if your app created it. Otherwise it uses your FCM default channel
  (`com.google.firebase.messaging.default_notification_channel_id`), or a "Notifications" channel the SDK
  creates. The small icon is your FCM default notification icon
  (`com.google.firebase.messaging.default_notification_icon`), or else the app icon. A tap opens your
  launcher activity with the message's data as extras, so `handlePushOpen(intent)` records the open as
  before.
- **Delivered** is recorded only when the notification was shown. Nothing is recorded when the user turned
  the app's notifications off. **Dismissed** comes from the notification's delete intent
  (`PushDismissReceiver`, declared in the SDK's manifest).
- **Before `initialize`.** FCM can start your process for a push before your code initializes the SDK.
  This always happens in a killed Flutter or React Native app. The SDK still draws the notification,
  keeps the receipt in a small file, and sends it at the next start.

## iOS

iOS draws the notification itself. Dropplink pushes carry `mutable-content: 1`, so iOS first runs your
app's **Notification Service Extension**, which records the delivery in an App Group the app shares. The
app sends it as `dropplink_push_delivered` at its next launch or foreground. The extension also attaches
the message's image.

1. In Xcode, add a **Notification Service Extension** target.
2. Add the same **App Group** (e.g. `group.com.brand.shop`) to the app and the extension (Signing &
   Capabilities).
3. Add the extension library: SwiftPM product `DropplinkNotificationService`, or
   `pod 'Dropplink/NotificationService'` in the extension's target.
4. Make the extension's class Dropplink's, and name the group in the extension's `Info.plist`
   (`DropplinkAppGroup` = `group.com.brand.shop`):

   ```swift
   import DropplinkNotificationService
   class NotificationService: DropplinkNotificationService {}
   ```

   If you already have an extension, call `DropplinkDelivery.record(userInfo:appGroup:)` and
   `DropplinkDelivery.attachImage(to:done:)` from your `didReceive` instead.
5. Pass the group to the app's SDK: `DropplinkConfig(keyId: "ak_…", secret: "…", appGroup: "group.com.brand.shop")`.

**Dismissals.** Dropplink pushes use the `dropplink` notification category. `initialize` registers it
with `.customDismissAction`, alongside your own categories, so iOS tells your notification delegate about
a swipe-away. Pass the whole response instead of its `userInfo`:

```swift
func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                            withCompletionHandler completionHandler: @escaping () -> Void) {
    Dropplink.handleNotificationResponse(response)   // a tap records the open, a swipe-away the dismissal
    completionHandler()
}
```

`handlePushOpen(userInfo:)` still works, but records opens only.

## Flutter

```dart
await Dropplink.initialize(keyId: …, secret: …, renderPushes: true, appGroup: 'group.com.brand.shop');

FirebaseMessaging.onMessage.listen((m) => Dropplink.handlePushMessage(m.data));

@pragma('vm:entry-point')
Future<void> _background(RemoteMessage m) async {
  await Dropplink.handlePushMessage(m.data);
}
FirebaseMessaging.onBackgroundMessage(_background);
```

`handlePushMessage` draws the push on Android and returns `true` for Dropplink's messages, so don't
show those yourself. It always returns `false` on iOS. For iOS delivery receipts, add the Notification
Service Extension as above (in `ios/`, with the `Dropplink/NotificationService` pod). Dismissals on iOS
are not reported through Flutter.

## React Native

```ts
await Dropplink.initialize({ keyId, secret, renderPushes: true, appGroup: 'group.com.brand.shop' });

messaging().onMessage((m) => Dropplink.handlePushMessage(m.data));
messaging().setBackgroundMessageHandler((m) => Dropplink.handlePushMessage(m.data).then(() => undefined));
```

This works the same way as Flutter: Android draws and reports; iOS needs the extension for delivery and
doesn't report dismissals.

## What the server sends

For the wire format, see the [spec, section 11 (Push rendering, Push receipts)](./sdk-spec.md#push-rendering).

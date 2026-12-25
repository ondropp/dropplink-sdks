import { Linking, NativeEventEmitter, Platform } from 'react-native';
import NativeDropplink, { DEEP_LINK_EVENT, type Spec } from './NativeDropplink';
import type {
  Attribution,
  Consent,
  Profile,
  DeepLink,
  DeepLinkListener,
  DropplinkConfig,
  EventProps,
  IdentifyTraits,
  Revenue,
  Subscription,
} from './types';

const LINKING_ERROR =
  `'@ondropp/dropplink-react-native' doesn't seem to be linked. Make sure:\n\n` +
  Platform.select({ ios: "- You have run 'pod install'\n", default: '' }) +
  '- You rebuilt the app after installing the package\n' +
  '- You are not using Expo Go (use a development build)\n';

function native(): Spec {
  if (!NativeDropplink) throw new Error(LINKING_ERROR);
  return NativeDropplink;
}

// Events and users must never throw into the host app (docs/sdk-spec.md section 2), not even when
// the module isn't linked: warn once in development and drop the call.
let warnedUnavailable = false;
function safely(call: (module: Spec) => void): void {
  try {
    call(native());
  } catch (e) {
    if (!warnedUnavailable && typeof __DEV__ !== 'undefined' && __DEV__) {
      warnedUnavailable = true;
      console.warn('Dropplink:', e instanceof Error ? e.message : e);
    }
  }
}

let emitter: NativeEventEmitter | undefined;
let listenerCount = 0;
let initialUrlHandled = false;

// Native maps cross the bridge with nulls for absent fields; normalise them to the TS types.

function toDeepLink(raw: Record<string, unknown>): DeepLink {
  return {
    path: String(raw.path ?? '/'),
    params: (raw.params as Record<string, string> | null) ?? {},
    url: (raw.url as string | null | undefined) ?? null,
    isDeferred: raw.isDeferred === true,
  };
}

function toAttribution(raw: Object | null): Attribution | null {
  if (raw == null) return null;
  const out: Record<string, unknown> = {};
  for (const [key, value] of Object.entries(raw)) {
    if (value != null) out[key] = value;
  }
  return out as Attribution;
}

export const Dropplink = {
  /**
   * Starts the SDK. Call once, as early as possible (top of `index.js`). Later calls are ignored
   * by the native SDK, as are calls after a native `Dropplink.initialize` in MainApplication /
   * AppDelegate.
   */
  initialize(config: DropplinkConfig): Promise<void> {
    return native().initializeSdk({
      keyId: config.keyId,
      secret: config.secret,
      debug: config.debug ?? false,
      baseUrl: config.baseUrl ?? null,
      renderPushes: config.renderPushes ?? false,
      appGroup: config.appGroup ?? null,
    });
  },

  /**
   * Receives every deep link: the deferred one after a fresh install and App Link / Universal
   * Link opens. The native SDK holds a link that arrives before the first listener is added and
   * delivers it then.
   */
  addDeepLinkListener(listener: DeepLinkListener): Subscription {
    const module = native();
    emitter ??= new NativeEventEmitter(module);
    const sub = emitter.addListener(DEEP_LINK_EVENT, (raw) =>
      listener(toDeepLink(raw as Record<string, unknown>))
    );
    if (listenerCount++ === 0) module.setDeepLinkListenerEnabled(true);

    let removed = false;
    return {
      remove() {
        if (removed) return;
        removed = true;
        sub.remove();
        if (--listenerCount === 0) module.setDeepLinkListenerEnabled(false);
      },
    };
  },

  /**
   * Reports an App Link / Universal Link the OS opened the app with. The result arrives on the
   * deep-link listener. Non-http(s) URLs are ignored natively.
   */
  handleDeepLink(url: string): Promise<void> {
    return native().handleDeepLink(url);
  },

  /** The last attribution the server returned, or `null` before the first successful init. */
  async getAttribution(): Promise<Attribution | null> {
    return toAttribution(await native().getAttribution());
  },

  /** This install's id, for the dashboard's Install debugger. */
  async getInstallId(): Promise<string | null> {
    return (await native().getInstallId()) ?? null;
  },

  /**
   * Forwards React Native `Linking` URLs (the launch URL and every later `url` event) to
   * `handleDeepLink`, so App Links / Universal Links work with one call. Returns an unsubscribe
   * function. The launch URL is forwarded once per JS context, however often this is called.
   */
  listenToLinking(): () => void {
    const forward = (url: string | null | undefined) => {
      if (url) Dropplink.handleDeepLink(url).catch(() => {});
    };

    // The launch URL is a one-off for this JS context, not tied to the subscription: forward it
    // even if unsubscribed meanwhile (e.g. a StrictMode mount/unmount/mount).
    if (!initialUrlHandled) {
      initialUrlHandled = true;
      Linking.getInitialURL()
        .then(forward)
        .catch(() => {});
    }
    const sub = Linking.addEventListener('url', ({ url }) => forward(url));
    return () => sub.remove();
  },

  /**
   * Records an in-app event, e.g. `track('add_to_cart', { props: { sku: 'A1' } })`. The native SDK
   * validates it (invalid events are dropped with a debug log), queues it on disk and sends it in
   * the background. Never throws.
   */
  track(
    name: string,
    options?: { props?: EventProps; revenue?: Revenue }
  ): void {
    const revenue = options?.revenue;
    safely((m) =>
      m.track(
        name,
        options?.props ?? null,
        revenue
          ? {
              amount: revenue.amount,
              currency: revenue.currency,
              orderId: revenue.orderId ?? null,
            }
          : null
      )
    );
  },

  /**
   * Links the brand's own user id to this install. Call after sign-up / login; calling again with
   * the same id is a no-op natively, so calling it on every launch is fine. `email` and `phone`
   * are hashed on the device. Never throws.
   */
  identify(userId: string, traits?: IdentifyTraits): void {
    safely((m) =>
      m.identify(userId, traits?.email ?? null, traits?.phone ?? null)
    );
  },

  /** Unlinks the user; later events carry no user. Never throws. */
  logout(): void {
    safely((m) => m.logout());
  },

  /**
   * The logged-in user's email, for re-engagement messages. Call after `identify`; `null` removes
   * it. Sent to Dropplink (encrypted there), unlike identify's hashed traits. Never throws.
   */
  setEmail(email: string | null): void {
    safely((m) => m.setEmail(email));
  },

  /** The logged-in user's phone, international format. Call after `identify`; `null` removes it. */
  setPhone(phone: string | null): void {
    safely((m) => m.setPhone(phone));
  },

  /**
   * What the user chose on your consent screen. Pass only the channels the user saw a choice for.
   * A user who unsubscribed from a channel can't be opted back in from the app (only from your
   * server). Call after `identify`. Never throws.
   */
  setConsent(consent: Consent): void {
    const out: Record<string, boolean | string> = {};
    if (typeof consent.email === 'boolean') out.email = consent.email;
    if (typeof consent.sms === 'boolean') out.sms = consent.sms;
    if (typeof consent.whatsapp === 'boolean') out.whatsapp = consent.whatsapp;
    if (typeof consent.version === 'string') out.version = consent.version;
    safely((m) => m.setConsent(out));
  },

  /**
   * The logged-in user's profile: name, gender, birth year, city, language and custom fields, for
   * demographics, targeting and `{{user.first_name}}` in messages. Call after `identify`; only the
   * keys given are sent, merged with earlier ones, and `null` removes one. Needs user profiles turned
   * on for the app in the dashboard, and your users' consent (see {@link Profile}). Never throws.
   */
  setProfile(profile: Profile): void {
    if (!profile || typeof profile.consentVersion !== 'string') return;
    const out: Record<string, unknown> = { consentVersion: profile.consentVersion };
    const remove: string[] = [];
    for (const key of ['name', 'gender', 'city', 'language'] as const) {
      const v = profile[key];
      if (v === null) remove.push(key);
      else if (typeof v === 'string') out[key] = v;
    }
    if (profile.birthYear === null) remove.push('birthYear');
    else if (typeof profile.birthYear === 'number' && Number.isInteger(profile.birthYear)) out.birthYear = profile.birthYear;
    const custom: Record<string, string | number | boolean> = {};
    const removeCustom: string[] = [];
    for (const [k, v] of Object.entries(profile.custom ?? {})) {
      if (v === null) removeCustom.push(k);
      else if (typeof v === 'string' || typeof v === 'boolean' || (typeof v === 'number' && Number.isFinite(v))) custom[k] = v;
    }
    if (Object.keys(custom).length) out.custom = custom;
    if (remove.length) out.remove = remove;
    if (removeCustom.length) out.removeCustom = removeCustom;
    safely((m) => m.setProfile(out));
  },

  /** Removes the logged-in user's whole profile, e.g. when they withdraw consent. Never throws. */
  clearProfile(): void {
    safely((m) => m.clearProfile());
  },

  /**
   * This device's FCM token (`messaging().getToken()` and `onTokenRefresh`), on Android and iOS.
   * Sent at once, with or without a login (an app without accounts still gets push), with whether
   * notifications are allowed (checked natively at launch and when the app comes to the foreground);
   * after `identify` the server reaches this phone as that user. `null` removes it.
   */
  setPushToken(token: string | null): void {
    safely((m) => m.setPushToken(token, 'fcm'));
  },

  /** iOS apps that send through APNs directly: the device token as hex. Ignored on Android. */
  setApnsToken(hexToken: string | null): void {
    safely((m) => m.setPushToken(hexToken, 'apns'));
  },

  /**
   * Reports a tap on a notification: pass its data (`remoteMessage.data` from
   * `messaging().onNotificationOpenedApp` and `getInitialNotification()`, or your push library's payload).
   * For a Dropplink message it records the open (`dropplink_push_open`, which the message's reports count) and
   * opens the message's link through the deep link listener. Resolves whether the notification was
   * Dropplink's. Only string values are read. Never rejects.
   */
  /**
   * Android: draws a Dropplink push and records its delivery. Call from `messaging().onMessage` and
   * `setBackgroundMessageHandler` with `remoteMessage.data`, and set `renderPushes: true`. Works in a headless
   * task before `initialize`. Resolves whether the message was Dropplink's (then don't show it yourself). Always
   * `false` on iOS, where the system draws pushes. Never rejects.
   */
  async handlePushMessage(data: Record<string, unknown> | null | undefined): Promise<boolean> {
    if (!data || data.dropplink_render !== '1') return false;
    const strings: Record<string, string> = {};
    for (const [key, value] of Object.entries(data)) {
      if (typeof value === 'string') strings[key] = value;
    }
    try {
      return (await native().handlePushMessage(strings)) === true;
    } catch {
      return false;
    }
  },

  async handlePushOpen(data: Record<string, unknown> | null | undefined): Promise<boolean> {
    if (!data || typeof data.dropplink_mid !== 'string') return false;
    const strings: Record<string, string> = {};
    for (const [key, value] of Object.entries(data)) {
      if (typeof value === 'string') strings[key] = value;
    }
    try {
      return (await native().handlePushOpen(strings)) === true;
    } catch {
      return false;
    }
  },

  /**
   * `false` clears the native event queue and stops events, identify and the contact calls until set back to `true`
   * (for consent). Persisted natively across launches. Attribution and deep links keep working.
   */
  setTrackingEnabled(enabled: boolean): void {
    safely((m) => m.setTrackingEnabled(enabled));
  },

  /**
   * The current setting (default `true`). Resolves `false` if the native module isn't linked or
   * fails, since nothing is tracked then. Never rejects.
   */
  async isTrackingEnabled(): Promise<boolean> {
    try {
      return (await native().isTrackingEnabled()) === true;
    } catch {
      return false;
    }
  },
};

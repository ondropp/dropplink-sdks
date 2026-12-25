import { TurboModuleRegistry, type TurboModule } from 'react-native';

/**
 * The native module's interface. Implemented by `RNDropplinkModule` (Kotlin) and `RNDropplink`
 * (Swift) as classic native modules, which RN 0.76+ serves through the TurboModule interop layer.
 * See README "Architecture".
 */
export interface Spec extends TurboModule {
  /** `baseUrl: null` lets the native SDK apply its default. `platformWrapper` is set natively. */
  initializeSdk(config: {
    keyId: string;
    secret: string;
    debug: boolean;
    baseUrl: string | null;
    renderPushes: boolean;
    appGroup: string | null;
  }): Promise<void>;
  handleDeepLink(url: string): Promise<void>;
  getAttribution(): Promise<Object | null>;
  getInstallId(): Promise<string | null>;
  /**
   * `true` installs the native deep-link listener (delivering any link the native SDK buffered),
   * `false` removes it so the native SDK buffers again.
   */
  setDeepLinkListenerEnabled(enabled: boolean): void;

  // Events and users (docs/sdk-spec.md section 11). Fire-and-forget: the native SDK validates,
  // queues and sends. `null` stands for an omitted optional argument.
  /** `props` values keep their JS type (string, number, boolean, null); native drops the rest. */
  track(
    name: string,
    props: Object | null,
    revenue: { amount: number; currency: string; orderId: string | null } | null
  ): void;
  identify(userId: string, email: string | null, phone: string | null): void;
  logout(): void;
  // Contacts and push (docs/sdk-spec.md section 11, Contacts). `null` removes the value.
  setEmail(email: string | null): void;
  setPhone(phone: string | null): void;
  /** Only the keys given are sent: `email`, `sms`, `whatsapp` (booleans), `version` (string). */
  setConsent(consent: Object): void;
  /**
   * `consentVersion`, `name`, `gender`, `birthYear`, `city`, `language`, `custom` (values set),
   * `remove` (built-in field names to clear), `removeCustom` (custom keys to clear).
   */
  setProfile(profile: Object): void;
  clearProfile(): void;
  /** `provider` is `fcm` or `apns` (hex token, iOS only). */
  setPushToken(token: string | null, provider: string): void;
  /** A notification's string data; resolves whether it was a Dropplink message. */
  handlePushOpen(data: Object): Promise<boolean>;
  /** Android draws a Dropplink data message; resolves whether it was one. iOS resolves false. */
  handlePushMessage(data: Object): Promise<boolean>;
  setTrackingEnabled(enabled: boolean): void;
  isTrackingEnabled(): Promise<boolean>;

  // Required by NativeEventEmitter.
  addListener(eventName: string): void;
  removeListeners(count: number): void;
}

export const MODULE_NAME = 'RNDropplink';
export const DEEP_LINK_EVENT = 'DropplinkDeepLink';

// `get` (not `getEnforcing`) so importing the package never throws, e.g. in Jest or on web.
// TurboModuleRegistry falls back to NativeModules and the interop layer by itself.
export default TurboModuleRegistry.get<Spec>(MODULE_NAME);

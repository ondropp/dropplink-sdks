/** Options for {@link Dropplink.initialize}. See docs/sdk-spec.md section 2. */
export type DropplinkConfig = {
  /** `ak_…` SDK key id for this platform, from the Dropplink dashboard. */
  keyId: string;
  /** The key's secret. Load it from build config; never commit it. */
  secret: string;
  /** Turns on native logging (tag `Dropplink`). Never ship `true`. Default `false`. */
  debug?: boolean;
  /** Defaults to `https://attribution.ondropp.app` (the native SDK's default). */
  baseUrl?: string;
  /**
   * Android: `true` once your messaging handlers pass messages to {@link Dropplink.handlePushMessage}; Dropplink then
   * sends data messages the SDK draws, with delivery and dismiss receipts. Default `false`.
   */
  renderPushes?: boolean;
  /** iOS: the App Group shared with your Notification Service Extension, for delivery receipts. */
  appGroup?: string;
};

/**
 * A resolved deep link: the deferred one after a fresh install (`isDeferred: true`, `url: null`)
 * or an App Link / Universal Link open (`isDeferred: false`, `url` set).
 */
export type DeepLink = {
  path: string;
  params: Record<string, string>;
  url: string | null;
  isDeferred: boolean;
};

/** The last attribution the server returned. */
export type Attribution = {
  type: 'attributed' | 'organic';
  method: 'install_referrer' | 'fingerprint' | 'none';
  clickId?: string;
  linkId?: string;
  campaignId?: string;
  creatorId?: string;
  source?: string;
  confidence?: number;
  /** ISO 8601 timestamp. */
  attributedAt?: string;
};

export type DeepLinkListener = (link: DeepLink) => void;

export type Subscription = { remove(): void };

/**
 * Properties for {@link Dropplink.track}. At most 20; keys `^[A-Za-z0-9_]{1,40}$`. The native SDK
 * drops invalid keys and values (and anything that looks like an email or phone number).
 */
export type EventProps = Record<string, string | number | boolean | null>;

/**
 * Revenue the app reports with an event, shown as app-reported in the dashboard. Purchases that pay
 * creators should come from the brand's server (`/v1/s2s/events`) instead.
 */
export type Revenue = {
  /** Finite and >= 0; rounded to 2 decimals natively. */
  amount: number;
  /** ISO 4217 code, e.g. `INR`. */
  currency: string;
  /** 1–128 chars. */
  orderId?: string;
};

/** What the user chose on the app's consent screen; only the channels the user saw a choice for. */
export type Consent = {
  email?: boolean;
  sms?: boolean;
  whatsapp?: boolean;
  /** The version of the consent text the user saw, e.g. `'2026-12-01'`. */
  version?: string;
};

export type Gender = 'female' | 'male' | 'non_binary' | 'other' | 'prefer_not_to_say';

/**
 * What you know about the logged-in user, for demographics, targeting and personalised messages
 * (`{{user.first_name}}`) on every channel. Only the keys given are sent; `null` removes a field.
 *
 * You collect this data and your users' consent to it, and you are responsible for both. Turn user
 * profiles on for the app in the Dropplink dashboard first; until then the server ignores them. Never
 * send profiles of users under 18, and never sensitive data (health, religion, caste, sexuality,
 * politics, ID or bank numbers) in custom fields.
 */
export type Profile = {
  /** The consent text the user agreed to, e.g. `'2026-12-01'`: required. */
  consentVersion: string;
  /** Stored encrypted, shown masked. */
  name?: string | null;
  gender?: Gender | null;
  /** The year only, never a full date of birth. */
  birthYear?: number | null;
  city?: string | null;
  /** ISO 639-1 code, e.g. `'hi'`. */
  language?: string | null;
  /** Up to 30 per user; keys snake_case. `null` removes one. */
  custom?: Record<string, string | number | boolean | null>;
};

/** Optional traits for {@link Dropplink.identify}. Hashed (SHA-256) on the device before sending. */
export type IdentifyTraits = {
  email?: string;
  /** E.164, e.g. `+919812345678`. */
  phone?: string;
};

import 'package:flutter/foundation.dart';

/// A deep link delivered by Dropplink.
///
/// Either the deferred link the server returns after a fresh install
/// ([isDeferred] is `true`, [url] is `null`), or an App Link / Universal Link
/// the app was opened with ([isDeferred] is `false`, [url] is the opened URL).
@immutable
class DropplinkDeepLink {
  /// Creates a deep link. Apps normally receive these from
  /// `Dropplink.onDeepLink` rather than building them.
  const DropplinkDeepLink({
    required this.path,
    this.params = const <String, String>{},
    this.url,
    this.isDeferred = false,
  });

  /// Builds a deep link from the map the native SDK sends over the platform
  /// channel. Unknown keys are ignored.
  factory DropplinkDeepLink.fromMap(Map<Object?, Object?> map) {
    final rawParams = map['params'];
    return DropplinkDeepLink(
      path: map['path'] as String? ?? '/',
      params: rawParams is Map
          ? Map<String, String>.unmodifiable(<String, String>{
              for (final entry in rawParams.entries)
                if (entry.key != null && entry.value != null)
                  entry.key.toString(): entry.value.toString(),
            })
          : const <String, String>{},
      url: map['url'] as String?,
      isDeferred: map['isDeferred'] as bool? ?? false,
    );
  }

  /// The in-app path to open, e.g. `/product/123`.
  final String path;

  /// Query parameters configured on the link, e.g. `{ref: creator}`.
  final Map<String, String> params;

  /// The URL the app was opened with, or `null` for a deferred link.
  final String? url;

  /// `true` only for the link delivered after a fresh install.
  final bool isDeferred;

  @override
  bool operator ==(Object other) =>
      other is DropplinkDeepLink &&
      other.path == path &&
      mapEquals(other.params, params) &&
      other.url == url &&
      other.isDeferred == isDeferred;

  @override
  int get hashCode => Object.hash(
    path,
    Object.hashAllUnordered(
      params.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    url,
    isDeferred,
  );

  @override
  String toString() =>
      'DropplinkDeepLink(path: $path, params: $params, url: $url, '
      'isDeferred: $isDeferred)';
}

/// How this install was attributed, as last returned by the server.
@immutable
class DropplinkAttribution {
  /// Creates an attribution. Apps normally get one from
  /// `Dropplink.getAttribution` rather than building it.
  const DropplinkAttribution({
    required this.type,
    required this.method,
    this.clickId,
    this.linkId,
    this.campaignId,
    this.creatorId,
    this.source,
    this.confidence,
    this.attributedAt,
  });

  /// Builds an attribution from the map the native SDK sends over the
  /// platform channel (the same shape as the server's `attribution` object).
  /// Unknown keys are ignored.
  factory DropplinkAttribution.fromMap(Map<Object?, Object?> map) {
    return DropplinkAttribution(
      type: map['type'] as String? ?? 'organic',
      method: map['method'] as String? ?? 'none',
      clickId: map['clickId'] as String?,
      linkId: map['linkId'] as String?,
      campaignId: map['campaignId'] as String?,
      creatorId: map['creatorId'] as String?,
      source: map['source'] as String?,
      confidence: (map['confidence'] as num?)?.toDouble(),
      attributedAt: map['attributedAt'] as String?,
    );
  }

  /// `attributed` or `organic`.
  final String type;

  /// `install_referrer`, `fingerprint` or `none`.
  final String method;

  /// The click this install was matched to.
  final String? clickId;

  /// The Dropplink link that was clicked.
  final String? linkId;

  /// The campaign the link belongs to.
  final String? campaignId;

  /// The creator the link belongs to.
  final String? creatorId;

  /// Where the click came from, e.g. `instagram`.
  final String? source;

  /// Match confidence from 0 to 1 (`1` for install referrer matches).
  final double? confidence;

  /// When the install was attributed, as an ISO 8601 string.
  final String? attributedAt;

  /// Whether [type] is `attributed`.
  bool get isAttributed => type == 'attributed';

  @override
  bool operator ==(Object other) =>
      other is DropplinkAttribution &&
      other.type == type &&
      other.method == method &&
      other.clickId == clickId &&
      other.linkId == linkId &&
      other.campaignId == campaignId &&
      other.creatorId == creatorId &&
      other.source == source &&
      other.confidence == confidence &&
      other.attributedAt == attributedAt;

  @override
  int get hashCode => Object.hash(
    type,
    method,
    clickId,
    linkId,
    campaignId,
    creatorId,
    source,
    confidence,
    attributedAt,
  );

  @override
  String toString() =>
      'DropplinkAttribution(type: $type, method: $method, clickId: $clickId, '
      'linkId: $linkId, campaignId: $campaignId, creatorId: $creatorId, '
      'source: $source, confidence: $confidence, attributedAt: $attributedAt)';
}

/// Revenue attached to an event sent with `Dropplink.track`.
///
/// Shown in the dashboard as **app-reported**. Purchases that pay creators
/// should be sent from your server (`/v1/s2s/events`) instead.
@immutable
class Revenue {
  /// Creates a revenue amount, e.g. `Revenue(amount: 499.0, currency: 'INR')`.
  ///
  /// The native SDK checks it when the event is tracked: [amount] must be
  /// finite and not negative (rounded to 2 decimals), [currency] an ISO 4217
  /// code (trimmed and upper-cased), [orderId] at most 128 characters.
  /// Otherwise the event is dropped, with a log in debug mode.
  const Revenue({required this.amount, required this.currency, this.orderId});

  /// The amount in [currency], e.g. `499.0`.
  final double amount;

  /// ISO 4217 currency code, e.g. `INR`.
  final String currency;

  /// Your order id, used by the server to de-duplicate purchases.
  final String? orderId;

  /// The map sent to the native SDK over the platform channel. A null
  /// [orderId] is left out.
  Map<String, Object?> toMap() => <String, Object?>{
    'amount': amount,
    'currency': currency,
    'orderId': ?orderId,
  };

  @override
  bool operator ==(Object other) =>
      other is Revenue &&
      other.amount == amount &&
      other.currency == currency &&
      other.orderId == orderId;

  @override
  int get hashCode => Object.hash(amount, currency, orderId);

  @override
  String toString() =>
      'Revenue(amount: $amount, currency: $currency, orderId: $orderId)';
}

/// A user's gender, as your app asked it.
enum DropplinkGender {
  /// Female.
  female('female'),

  /// Male.
  male('male'),

  /// Non-binary.
  nonBinary('non_binary'),

  /// Another gender.
  other('other'),

  /// The user chose not to say.
  preferNotToSay('prefer_not_to_say');

  const DropplinkGender(this.wire);

  /// The value sent to Dropplink.
  final String wire;
}

/// Built-in profile fields [DropplinkProfile.remove] can clear.
enum DropplinkProfileField {
  /// The name.
  name('name'),

  /// The gender.
  gender('gender'),

  /// The birth year.
  birthYear('birthYear'),

  /// The city.
  city('city'),

  /// The language.
  language('language');

  const DropplinkProfileField(this.wire);

  /// The field's name on the wire.
  final String wire;
}

/// What you know about the logged-in user, for demographics, targeting and
/// personalised messages (`{{user.first_name}}`) on every channel. Only the
/// fields you set are sent; list a field in [remove] to clear it.
///
/// You collect this data and your users' consent to it, and you are
/// responsible for both. Turn user profiles on for the app in the Dropplink
/// dashboard first; until then the server ignores them. Never send profiles of
/// users under 18, and never sensitive data (health, religion, caste,
/// sexuality, politics, ID or bank numbers) in custom fields.
@immutable
class DropplinkProfile {
  /// [consentVersion] names the consent text the user agreed to, e.g.
  /// `'2026-12-01'`: required, it is how you confirm you have consent.
  /// [custom] values are `String`, `num` or `bool`; up to 30 per user, keys
  /// snake_case.
  const DropplinkProfile({
    required this.consentVersion,
    this.name,
    this.gender,
    this.birthYear,
    this.city,
    this.language,
    this.custom = const <String, Object>{},
    this.remove = const <DropplinkProfileField>{},
    this.removeCustom = const <String>{},
  });

  /// The consent text the user agreed to.
  final String consentVersion;

  /// Full name; Dropplink stores it encrypted and shows it masked.
  final String? name;

  /// Gender.
  final DropplinkGender? gender;

  /// The year only, never a full date of birth.
  final int? birthYear;

  /// City.
  final String? city;

  /// ISO 639-1 code, e.g. `'hi'`.
  final String? language;

  /// Custom fields to set.
  final Map<String, Object> custom;

  /// Built-in fields to clear.
  final Set<DropplinkProfileField> remove;

  /// Custom fields to clear.
  final Set<String> removeCustom;

  /// The map sent over the platform channel.
  Map<String, Object?> toMap() => <String, Object?>{
    'consentVersion': consentVersion,
    'name': ?name,
    'gender': ?gender?.wire,
    'birthYear': ?birthYear,
    'city': ?city,
    'language': ?language,
    if (custom.isNotEmpty)
      'custom': <String, Object>{
        for (final e in custom.entries)
          if (e.value is String || e.value is num || e.value is bool)
            e.key: e.value,
      },
    if (remove.isNotEmpty) 'remove': [for (final f in remove) f.wire],
    if (removeCustom.isNotEmpty) 'removeCustom': removeCustom.toList(),
  };
}

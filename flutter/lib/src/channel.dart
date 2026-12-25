import 'package:flutter/services.dart';

import 'models.dart';

/// The platform-channel bridge to the native Dropplink SDKs.
///
/// Internal: not exported from `package:dropplink_flutter/dropplink_flutter.dart`. All logic
/// (signing, storage, retries, link buffering) lives in the native SDKs; this
/// class only forwards calls and converts results.
class DropplinkChannel {
  /// Creates the bridge. Tests can pass their own channels.
  DropplinkChannel({
    MethodChannel methods = const MethodChannel(methodChannelName),
    EventChannel deepLinks = const EventChannel(eventChannelName),
  }) : _methods = methods,
       _deepLinks = deepLinks;

  /// Name of the method channel shared with the native plugins.
  static const String methodChannelName = 'app.ondropp.dropplink/methods';

  /// Name of the event channel that streams deep links.
  static const String eventChannelName = 'app.ondropp.dropplink/deeplinks';

  final MethodChannel _methods;
  final EventChannel _deepLinks;
  Stream<DropplinkDeepLink>? _deepLinkStream;

  /// Calls the native `initialize`.
  Future<void> initialize({
    required String keyId,
    required String secret,
    required bool debug,
    String? baseUrl,
    bool renderPushes = false,
    String? appGroup,
  }) {
    return _methods.invokeMethod<void>('initialize', <String, Object?>{
      'keyId': keyId,
      'secret': secret,
      'debug': debug,
      'baseUrl': ?baseUrl,
      if (renderPushes) 'renderPushes': true,
      'appGroup': ?appGroup,
    });
  }

  /// Deep links from the native listener. Broadcast, created once.
  ///
  /// The native listener is attached when the first Dart subscriber listens
  /// and detached when the last one cancels; while detached, the native SDK
  /// holds the latest pending link and delivers it on the next listen.
  Stream<DropplinkDeepLink> get deepLinks => _deepLinkStream ??= _deepLinks
      .receiveBroadcastStream()
      .where((event) => event is Map)
      .map(
        (event) => DropplinkDeepLink.fromMap(event as Map<Object?, Object?>),
      );

  /// Calls the native `handleDeepLink`.
  Future<void> handleDeepLink(String url) {
    return _methods.invokeMethod<void>('handleDeepLink', <String, Object?>{
      'url': url,
    });
  }

  /// Calls the native `getAttribution`.
  Future<DropplinkAttribution?> getAttribution() async {
    final map = await _methods.invokeMapMethod<Object?, Object?>(
      'getAttribution',
    );
    return map == null ? null : DropplinkAttribution.fromMap(map);
  }

  /// Calls the native `getInstallId`.
  Future<String?> getInstallId() {
    return _methods.invokeMethod<String>('getInstallId');
  }

  /// Calls the native `track`. Null [props] and [revenue] are left out.
  Future<void> track(
    String name, {
    Map<String, Object?>? props,
    Revenue? revenue,
  }) {
    return _methods.invokeMethod<void>('track', <String, Object?>{
      'name': name,
      'props': ?props,
      'revenue': ?revenue?.toMap(),
    });
  }

  /// Calls the native `identify`. Null [email] and [phone] are left out.
  Future<void> identify(String userId, {String? email, String? phone}) {
    return _methods.invokeMethod<void>('identify', <String, Object?>{
      'userId': userId,
      'email': ?email,
      'phone': ?phone,
    });
  }

  /// Calls the native `logout`.
  Future<void> logout() => _methods.invokeMethod<void>('logout');

  /// Calls the native `setEmail`; a null [email] removes it.
  Future<void> setEmail(String? email) => _methods.invokeMethod<void>(
    'setEmail',
    <String, Object?>{'email': email},
  );

  /// Calls the native `setPhone`; a null [phone] removes it.
  Future<void> setPhone(String? phone) => _methods.invokeMethod<void>(
    'setPhone',
    <String, Object?>{'phone': phone},
  );

  /// Calls the native `setConsent`. Null channels are left out.
  Future<void> setConsent({
    bool? email,
    bool? sms,
    bool? whatsapp,
    String? version,
  }) {
    return _methods.invokeMethod<void>('setConsent', <String, Object?>{
      'email': ?email,
      'sms': ?sms,
      'whatsapp': ?whatsapp,
      'version': ?version,
    });
  }

  /// Calls the native `setProfile` with [DropplinkProfile.toMap].
  Future<void> setProfile(Map<String, Object?> profile) =>
      _methods.invokeMethod<void>('setProfile', profile);

  /// Calls the native `clearProfile`.
  Future<void> clearProfile() => _methods.invokeMethod<void>('clearProfile');

  /// Calls the native `setPushToken` with [provider] `fcm` or `apns`; a null
  /// [token] removes it.
  Future<void> setPushToken(String? token, {required String provider}) {
    return _methods.invokeMethod<void>('setPushToken', <String, Object?>{
      'token': token,
      'provider': provider,
    });
  }

  /// Calls the native `handlePushMessage` (Android draws the push); `true` when
  /// it was a Dropplink message.
  Future<bool> handlePushMessage(Map<String, String> data) async {
    final handled = await _methods.invokeMethod<bool>(
      'handlePushMessage',
      <String, Object?>{'data': data},
    );
    return handled ?? false;
  }

  /// Calls the native `handlePushOpen` with a notification's data; `true` when
  /// it was a Dropplink message.
  Future<bool> handlePushOpen(Map<String, String> data) async {
    final handled = await _methods.invokeMethod<bool>(
      'handlePushOpen',
      <String, Object?>{'data': data},
    );
    return handled ?? false;
  }

  /// Calls the native `setTrackingEnabled`.
  Future<void> setTrackingEnabled(bool enabled) {
    return _methods.invokeMethod<void>('setTrackingEnabled', <String, Object?>{
      'enabled': enabled,
    });
  }

  /// Calls the native `isTrackingEnabled`. `null` (no answer) reads as the
  /// native default, `true`.
  Future<bool> isTrackingEnabled() async {
    return await _methods.invokeMethod<bool>('isTrackingEnabled') ?? true;
  }
}

#import <React/RCTBridgeModule.h>
#import <React/RCTEventEmitter.h>

// Exposes the Swift class in RNDropplink.swift to React Native. Selectors must match its @objc names.
@interface RCT_EXTERN_MODULE(RNDropplink, RCTEventEmitter)

RCT_EXTERN_METHOD(initializeSdk:(NSDictionary *)config
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject)

RCT_EXTERN_METHOD(handleDeepLink:(NSString *)url
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject)

RCT_EXTERN_METHOD(getAttribution:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject)

RCT_EXTERN_METHOD(getInstallId:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject)

RCT_EXTERN_METHOD(setDeepLinkListenerEnabled:(BOOL)enabled)

RCT_EXTERN_METHOD(track:(NSString *)name
                  props:(nullable NSDictionary *)props
                  revenue:(nullable NSDictionary *)revenue)

RCT_EXTERN_METHOD(identify:(NSString *)userId
                  email:(nullable NSString *)email
                  phone:(nullable NSString *)phone)

RCT_EXTERN_METHOD(logout)

RCT_EXTERN_METHOD(setEmail:(nullable NSString *)email)

RCT_EXTERN_METHOD(setPhone:(nullable NSString *)phone)

RCT_EXTERN_METHOD(setConsent:(NSDictionary *)consent)
RCT_EXTERN_METHOD(setProfile:(NSDictionary *)profile)
RCT_EXTERN_METHOD(clearProfile)

RCT_EXTERN_METHOD(setPushToken:(nullable NSString *)token
                  provider:(NSString *)provider)

RCT_EXTERN_METHOD(handlePushMessage:(NSDictionary *)data
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject)

RCT_EXTERN_METHOD(handlePushOpen:(NSDictionary *)data
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject)

RCT_EXTERN_METHOD(setTrackingEnabled:(BOOL)enabled)

RCT_EXTERN_METHOD(isTrackingEnabled:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject)

// addListener: / removeListeners: are inherited from RCTEventEmitter.

@end

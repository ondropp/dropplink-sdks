package app.ondropp.dropplink.reactnative

import app.ondropp.dropplink.DeepLink
import app.ondropp.dropplink.DeepLinkListener
import app.ondropp.dropplink.Dropplink
import app.ondropp.dropplink.DropplinkConfig
import app.ondropp.dropplink.DropplinkProfile
import app.ondropp.dropplink.Revenue
import com.facebook.react.bridge.Arguments
import com.facebook.react.bridge.Promise
import com.facebook.react.bridge.ReactApplicationContext
import com.facebook.react.bridge.ReactContextBaseJavaModule
import com.facebook.react.bridge.ReactMethod
import com.facebook.react.bridge.ReadableMap
import com.facebook.react.bridge.ReadableType
import com.facebook.react.modules.core.DeviceEventManagerModule

/**
 * Thin bridge to the native Dropplink SDK. All behaviour (storage, signing, retries, pending-link
 * buffering) lives in `app.ondropp:dropplink-android`; this class only converts arguments.
 *
 * A classic native module: React Native 0.76+ serves it to JS through the TurboModule interop
 * layer under the New Architecture.
 */
class RNDropplinkModule(reactContext: ReactApplicationContext) :
    ReactContextBaseJavaModule(reactContext) {

    override fun getName(): String = NAME

    @ReactMethod
    fun initializeSdk(config: ReadableMap, promise: Promise) {
        try {
            val base = DropplinkConfig(
                keyId = config.stringOrNull("keyId").orEmpty(),
                secret = config.stringOrNull("secret").orEmpty(),
                debug = config.hasKey("debug") && !config.isNull("debug") && config.getBoolean("debug"),
                platformWrapper = PLATFORM_WRAPPER,
                renderPushes = config.hasKey("renderPushes") && !config.isNull("renderPushes") && config.getBoolean("renderPushes"),
            )
            // Leave the SDK's default baseUrl in place unless JS passed one.
            val sdkConfig = config.stringOrNull("baseUrl")?.let { base.copy(baseUrl = it) } ?: base
            Dropplink.initialize(reactApplicationContext.applicationContext, sdkConfig)
            promise.resolve(null)
        } catch (e: Exception) {
            // The SDK only throws for invalid config in debug builds of the host app.
            promise.reject("dropplink_initialize_failed", e.message, e)
        }
    }

    @ReactMethod
    fun handleDeepLink(url: String, promise: Promise) {
        Dropplink.handleDeepLink(url)
        promise.resolve(null)
    }

    @ReactMethod
    fun getAttribution(promise: Promise) {
        promise.resolve(Dropplink.getAttribution()?.let { Arguments.makeNativeMap(it.toMap()) })
    }

    @ReactMethod
    fun getInstallId(promise: Promise) {
        promise.resolve(Dropplink.getInstallId())
    }

    /**
     * JS calls this with `true` when its first deep-link listener is added (the SDK then delivers
     * any link it buffered) and `false` when the last one is removed (the SDK buffers again).
     */
    @ReactMethod
    fun setDeepLinkListenerEnabled(enabled: Boolean) {
        Dropplink.setDeepLinkListener(if (enabled) DeepLinkListener { emitDeepLink(it) } else null)
    }

    // Events and users (sdk-spec section 11). The SDK validates, queues and sends; it never throws.

    @ReactMethod
    fun track(name: String, props: ReadableMap?, revenue: ReadableMap?) {
        Dropplink.track(name, props?.toProps(), revenue?.toRevenue())
    }

    @ReactMethod
    fun identify(userId: String, email: String?, phone: String?) {
        Dropplink.identify(userId, email, phone)
    }

    @ReactMethod
    fun logout() {
        Dropplink.logout()
    }

    @ReactMethod
    fun setEmail(email: String?) {
        Dropplink.setEmail(email)
    }

    @ReactMethod
    fun setPhone(phone: String?) {
        Dropplink.setPhone(phone)
    }

    @ReactMethod
    fun setConsent(consent: ReadableMap) {
        fun flag(key: String): Boolean? =
            if (consent.hasKey(key) && consent.getType(key) == ReadableType.Boolean) consent.getBoolean(key) else null
        val version = if (consent.hasKey("version") && consent.getType("version") == ReadableType.String) consent.getString("version") else null
        Dropplink.setConsent(flag("email"), flag("sms"), flag("whatsapp"), version)
    }

    @ReactMethod
    fun setProfile(profile: ReadableMap) {
        val map = profile.toHashMap()
        val version = map["consentVersion"] as? String ?: return
        val b = DropplinkProfile.Builder(version)
        (map["name"] as? String)?.let { b.name(it) }
        (map["gender"] as? String)?.let { wire -> DropplinkProfile.Gender.values().firstOrNull { it.name.lowercase() == wire }?.let { b.gender(it) } }
        (map["birthYear"] as? Number)?.let { b.birthYear(it.toInt()) }
        (map["city"] as? String)?.let { b.city(it) }
        (map["language"] as? String)?.let { b.language(it) }
        (map["custom"] as? Map<*, *>)?.forEach { (k, v) ->
            val key = k as? String ?: return@forEach
            when (v) {
                is Boolean -> b.custom(key, v)
                // JS numbers arrive as doubles; whole numbers are sent as integers.
                is Number -> v.toDouble().let { d -> if (d % 1.0 == 0.0 && kotlin.math.abs(d) < 1e15) b.custom(key, d.toLong()) else b.custom(key, d) }
                is String -> b.custom(key, v)
            }
        }
        (map["remove"] as? List<*>)?.forEach { wire ->
            DropplinkProfile.Field.values().firstOrNull { (if (it == DropplinkProfile.Field.BIRTH_YEAR) "birthYear" else it.name.lowercase()) == wire }?.let { b.remove(it) }
        }
        (map["removeCustom"] as? List<*>)?.forEach { (it as? String)?.let { k -> b.removeCustom(k) } }
        Dropplink.setProfile(b.build())
    }

    @ReactMethod
    fun clearProfile() {
        Dropplink.clearProfile()
    }

    @ReactMethod
    fun setPushToken(token: String?, provider: String) {
        // Android sends through FCM only; an APNs token can't belong to this device.
        if (provider != "apns") Dropplink.setPushToken(token)
    }

    @ReactMethod
    fun handlePushMessage(data: ReadableMap, promise: Promise) {
        val strings = HashMap<String, String>()
        val keys = data.keySetIterator()
        while (keys.hasNextKey()) {
            val key = keys.nextKey()
            if (data.getType(key) == ReadableType.String) data.getString(key)?.let { strings[key] = it }
        }
        promise.resolve(Dropplink.handlePushMessage(reactApplicationContext.applicationContext, strings))
    }

    @ReactMethod
    fun handlePushOpen(data: ReadableMap, promise: Promise) {
        val strings = HashMap<String, String?>()
        val keys = data.keySetIterator()
        while (keys.hasNextKey()) {
            val key = keys.nextKey()
            if (data.getType(key) == ReadableType.String) strings[key] = data.getString(key)
        }
        promise.resolve(Dropplink.handlePushOpen(strings))
    }

    @ReactMethod
    fun setTrackingEnabled(enabled: Boolean) {
        Dropplink.setTrackingEnabled(enabled)
    }

    @ReactMethod
    fun isTrackingEnabled(promise: Promise) {
        promise.resolve(Dropplink.isTrackingEnabled())
    }

    // Required by NativeEventEmitter; subscription counting is done in JS.
    @ReactMethod
    fun addListener(@Suppress("UNUSED_PARAMETER") eventName: String) = Unit

    @ReactMethod
    fun removeListeners(@Suppress("UNUSED_PARAMETER") count: Double) = Unit

    override fun invalidate() {
        // JS context is going away (reload/teardown): let the SDK buffer links again.
        Dropplink.setDeepLinkListener(null)
        super.invalidate()
    }

    private fun emitDeepLink(link: DeepLink) {
        if (!reactApplicationContext.hasActiveReactInstance()) return
        reactApplicationContext
            .getJSModule(DeviceEventManagerModule.RCTDeviceEventEmitter::class.java)
            .emit(DEEP_LINK_EVENT, Arguments.makeNativeMap(link.toMap()))
    }

    private fun ReadableMap.stringOrNull(key: String): String? =
        if (hasKey(key) && !isNull(key)) getString(key) else null

    // Booleans stay Boolean and numbers Double, so the SDK sends `true`, not `1`. Lists and maps are
    // passed on as-is so the SDK drops them with its own debug log.
    private fun ReadableMap.toProps(): Map<String, Any?> {
        val out = LinkedHashMap<String, Any?>()
        val keys = keySetIterator()
        while (keys.hasNextKey()) {
            val key = keys.nextKey()
            out[key] = when (getType(key)) {
                ReadableType.Null -> null
                ReadableType.Boolean -> getBoolean(key)
                ReadableType.Number -> getDouble(key)
                ReadableType.String -> getString(key)
                ReadableType.Map -> getMap(key)?.toHashMap()
                ReadableType.Array -> getArray(key)?.toArrayList()
            }
        }
        return out
    }

    // A missing or mistyped amount / currency becomes NaN / "", which the SDK rejects (dropping the
    // event with a debug log), so validation stays in one place.
    private fun ReadableMap.toRevenue(): Revenue = Revenue(
        amount = if (isType("amount", ReadableType.Number)) getDouble("amount") else Double.NaN,
        currency = if (isType("currency", ReadableType.String)) getString("currency").orEmpty() else "",
        orderId = if (isType("orderId", ReadableType.String)) getString("orderId") else null,
    )

    private fun ReadableMap.isType(key: String, type: ReadableType): Boolean =
        hasKey(key) && getType(key) == type

    companion object {
        const val NAME = "RNDropplink"
        const val DEEP_LINK_EVENT = "DropplinkDeepLink"
        private const val PLATFORM_WRAPPER = "rn"
    }
}

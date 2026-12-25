package app.ondropp.dropplink.internal

import app.ondropp.dropplink.DropplinkConfig
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import kotlin.random.Random

/** Spec section 11, Contacts: setEmail / setPhone / setConsent / setPushToken through the queue. */
class ContactsCoreTest {

    @get:Rule
    val tmp = TemporaryFolder()

    private val config = DropplinkConfig(keyId = "ak_3f9c1e2a7b6d4c80", secret = "s3cret", baseUrl = "https://api.test")
    private val time = FakeScheduler()
    private val nowMs get() = 1_760_700_000_000L + time.nowMs
    private val logs = mutableListOf<String>()
    private val environment = FakeEnvironment()
    private val queueFile by lazy { tmp.root.resolve("dropplink-queue.json") }
    private val organic get() = Contract.text("init/response.organic.json")
    private val contactOk get() = Contract.text("contact/response.json")
    private val deviceOk get() = Contract.text("push-device/response.json")
    private val identifyOk = """{"installId":"x","userId":"u_123"}"""
    private val token = "fcm-token-example-0123456789abcdef"

    private fun core(http: HttpClient): DropplinkCore {
        val logger = Logger(enabled = true) { level, message -> logs += "$level $message" }
        return DropplinkCore(
            config = config,
            storage = Storage(tmp.root.resolve("dropplink.json")),
            http = http,
            environment = environment,
            dispatcher = DeepLinkDispatcher(DirectExecutor),
            logger = logger,
            background = DirectExecutor,
            queue = EventQueue(queueFile, logger) { nowMs / 1000 },
            io = DirectExecutor,
            scheduler = time.scheduler,
            retryPolicy = RetryPolicy(random = Random(7)),
            clockMs = { nowMs },
            sleep = {},
        )
    }

    private fun started(http: FakeHttpClient): DropplinkCore {
        http.enqueue(200, organic)
        return core(http).also { it.start() }
    }

    private val FakeHttpClient.paths get() = requests.map { it.url.removePrefix("https://api.test") }

    /** Body without installId, which every request carries. */
    private fun body(r: RecordedRequest): JSONObject = r.json.also { it.remove("installId") }

    @Test
    fun matchesTheContractFixtures() {
        val http = FakeHttpClient()
        val core = started(http)
        core.identify("u_123", null, null)
        core.setPushToken(token)
        core.setEmail("  Priya@Example.com ")
        core.setPhone("+91 98765-43210")
        core.setConsent(email = true, sms = false, whatsapp = null, version = "2026-12-01")
        core.setConsent(whatsapp = true, email = null, sms = null, version = null)
        http.enqueue(200, identifyOk)
        http.enqueue(200, deviceOk)
        http.enqueue(200, contactOk)
        time.advance(1_000)

        assertEquals(listOf("/v1/init", "/v1/identify", "/v1/push/device", "/v1/contact"), http.paths)
        val installId = http.requests[0].json.getString("installId")
        val device = http.requests[2].json
        assertEquals(installId, device.getString("installId"))
        val deviceFixture = Contract.json("push-device/request.json")
        device.put("installId", deviceFixture.getString("installId"))
        assertSameJson("", deviceFixture, device)
        val contact = http.requests[3].json
        val fixture = Contract.json("contact/request.json")
        contact.put("installId", fixture.getString("installId"))
        assertSameJson("", fixture, contact)
        assertTrue(logs.any { it.contains("contact sent (consent, consentVersion, email, phone)") })
        assertTrue(logs.any { it.contains("push token sent") })
        assertFalse("never logs values", logs.any { it.contains("priya") || it.contains("98765") || it.contains(token) })
    }

    @Test
    fun theTokenIsSentWithoutALoginAndContactCallsStillNeedOne() {
        val http = FakeHttpClient()
        val core = started(http)
        core.setEmail("priya@example.com")
        core.setPushToken(token)
        http.enqueue(200, deviceOk)
        time.advance(1_000)
        assertEquals(listOf("/v1/init", "/v1/push/device"), http.paths)
        assertEquals(token, body(http.requests[1]).getJSONObject("push").getString("token"))
        assertTrue(logs.any { it.contains("setEmail dropped: call identify first") })
    }

    @Test
    fun identifyAndLogoutDontResendTheTokenButPermissionChangesAndRemovalDo() {
        val http = FakeHttpClient()
        val core = started(http)
        core.setPushToken(token)
        http.enqueue(200, deviceOk)
        time.advance(1_000)

        // The server moves the device between user and device itself.
        core.identify("u_1", null, null)
        core.logout()
        core.identify("u_2", null, null)
        core.setPushToken(token)
        core.onForeground()
        repeat(3) { http.enqueue(200, identifyOk) }
        time.advance(5_000)
        assertEquals(listOf("/v1/identify", "/v1/identify", "/v1/identify"), http.paths.drop(2))

        // Notifications turned off in settings, noticed when the app comes back.
        environment.notifications = false
        core.onForeground()
        http.enqueue(200, deviceOk)
        time.advance(1_000)
        assertEquals("/v1/push/device", http.paths.last())
        assertFalse(body(http.requests.last()).getJSONObject("push").getBoolean("permission"))

        core.setPushToken(null)
        http.enqueue(200, deviceOk)
        time.advance(1_000)
        assertEquals(JSONObject.NULL, body(http.requests.last()).get("push"))
        assertTrue(logs.any { it.contains("push token removal sent") })
    }

    @Test
    fun theTokenAndWhatWasSentSurviveARestartAndAnUnchangedTokenGoesAgainAfterAMonth() {
        val http = FakeHttpClient()
        started(http).setPushToken(token)
        http.enqueue(200, deviceOk)
        time.advance(1_000)

        val http2 = FakeHttpClient()
        started(http2)
        time.advance(5_000)
        assertEquals(listOf("/v1/init"), http2.paths)

        environment.notifications = false
        val http3 = FakeHttpClient()
        http3.enqueue(200, organic)
        http3.enqueue(200, deviceOk)
        core(http3).start() // init checks the permission
        time.advance(1_000)
        assertEquals(listOf("/v1/init", "/v1/push/device"), http3.paths)

        time.advance(31L * 24 * 3600 * 1000)
        val http4 = FakeHttpClient()
        http4.enqueue(200, organic)
        http4.enqueue(200, deviceOk)
        core(http4).start()
        time.advance(1_000)
        assertEquals(listOf("/v1/init", "/v1/push/device"), http4.paths)
    }

    @Test
    fun anSdkUpgradedFromTheContactOnlyVersionRegistersItsTokenOnce() {
        queueFile.writeText(
            """{"v":1,"lastUserId":"u_1","items":[],"pushToken":"$token","pushProvider":"fcm","pushSent":"fcm:$token|true"}""",
        )
        val http = FakeHttpClient()
        http.enqueue(200, organic)
        http.enqueue(200, deviceOk)
        core(http).start()
        time.advance(1_000)
        assertEquals(listOf("/v1/init", "/v1/push/device"), http.paths)
        assertEquals(token, body(http.requests[1]).getJSONObject("push").getString("token"))
    }

    @Test
    fun eachLaunchPicksUpARotatedFirebaseTokenWithoutTheAppCallingSetPushToken() {
        val rotated = "fcm-token-rotated-9876543210fedcba"
        environment.firebaseToken = token
        val http = FakeHttpClient()
        http.enqueue(200, organic)
        http.enqueue(200, deviceOk)
        core(http).start()
        time.advance(1_000)
        assertEquals(listOf("/v1/init", "/v1/push/device"), http.paths) // no login needed
        assertEquals(token, body(http.requests[1]).getJSONObject("push").getString("token"))
        assertEquals("fcm", body(http.requests[1]).getJSONObject("push").getString("provider"))

        // Next launch, same token: nothing sent.
        val http2 = FakeHttpClient()
        started(http2)
        time.advance(5_000)
        assertEquals(listOf("/v1/init"), http2.paths)

        // Firebase rotated it while the app was closed: the next launch sends the new one.
        environment.firebaseToken = rotated
        val http3 = FakeHttpClient()
        http3.enqueue(200, organic)
        http3.enqueue(200, deviceOk)
        core(http3).start()
        time.advance(1_000)
        assertEquals(listOf("/v1/init", "/v1/push/device"), http3.paths)
        assertEquals(rotated, body(http3.requests[1]).getJSONObject("push").getString("token"))
        assertTrue(logs.any { it.contains("push token picked up from Firebase Messaging") })
    }

    @Test
    fun noFirebaseMeansNoPickup() {
        environment.firebaseToken = null
        val http = FakeHttpClient()
        started(http)
        time.advance(5_000)
        assertEquals(listOf("/v1/init"), http.paths)
        assertEquals(1, environment.firebaseTokenReads)
    }

    @Test
    fun afterTheAppRemovesItsTokenTheLaunchPickupStaysOffUntilItSetsOneAgain() {
        environment.firebaseToken = token
        val http = FakeHttpClient()
        http.enqueue(200, organic)
        http.enqueue(200, deviceOk)
        val core = core(http).also { it.start() }
        time.advance(1_000)
        core.setPushToken(null) // e.g. the user turned off notifications in the app
        http.enqueue(200, deviceOk)
        time.advance(1_000)
        assertEquals(JSONObject.NULL, body(http.requests.last()).get("push"))

        val http2 = FakeHttpClient()
        val second = started(http2)
        time.advance(5_000)
        assertEquals(listOf("/v1/init"), http2.paths) // not picked up again

        second.setPushToken(token) // the app turns it back on
        http2.enqueue(200, deviceOk)
        time.advance(1_000)
        assertEquals(listOf("/v1/init", "/v1/push/device"), http2.paths)
        val reads = environment.firebaseTokenReads
        val http3 = FakeHttpClient()
        started(http3)
        time.advance(5_000)
        assertEquals(reads + 1, environment.firebaseTokenReads) // pickup is on again
    }

    @Test
    fun invalidValuesAreDroppedLocally() {
        val http = FakeHttpClient()
        val core = started(http)
        core.identify("u_1", null, null)
        core.setEmail("not-an-email")
        core.setPhone("12345")
        core.setPushToken("short")
        core.setConsent(null, null, null, "v1")
        http.enqueue(200, identifyOk)
        time.advance(5_000)
        assertEquals(listOf("/v1/init", "/v1/identify"), http.paths)
        assertEquals(4, logs.count { it.contains("dropped") || it.contains("ignored") })
    }

    @Test
    fun aRefusedContactIsDroppedAndAnUnsubscribedWarningLogged() {
        val http = FakeHttpClient()
        val core = started(http)
        core.identify("u_1", null, null)
        core.setPhone("+919876543210")
        http.enqueue(200, identifyOk)
        http.enqueue(400, errorBody("invalid_phone"))
        time.advance(1_000)
        core.setConsent(email = true, sms = null, whatsapp = null, version = null)
        http.enqueue(200, """{"contact":{},"warnings":[{"code":"consent_unsubscribed","channel":"email","message":"The user unsubscribed"}]}""")
        time.advance(1_000)
        assertEquals(listOf("/v1/init", "/v1/identify", "/v1/contact", "/v1/contact"), http.paths)
        assertTrue(logs.any { it.contains("contact: dropped the queued contact update") })
        assertTrue(logs.any { it.contains("consent_unsubscribed (email)") })
    }

    @Test
    fun trackingOffStopsContactAndTokenCallsButKeepsTheToken() {
        val http = FakeHttpClient()
        val core = started(http)
        core.identify("u_1", null, null)
        core.setTrackingEnabled(false)
        core.setEmail("priya@example.com")
        core.setPushToken(token)
        time.advance(5_000)
        // No token had been sent yet, so there is nothing to tell the server.
        assertEquals(listOf("/v1/init"), http.paths)

        core.setTrackingEnabled(true) // the kept token goes at once
        http.enqueue(200, deviceOk)
        time.advance(1_000)
        assertEquals(listOf("/v1/init", "/v1/push/device"), http.paths)
    }

    @Test
    fun aProfileMatchesTheContractFixtureMergesAndCanBeCleared() {
        val http = FakeHttpClient()
        val core = started(http)
        http.enqueue(200, identifyOk)
        core.identify("u_123", null, null)
        time.advance(1_000)
        val profile = app.ondropp.dropplink.DropplinkProfile.Builder("2026-12-01")
            .name("Priya Sharma").gender(app.ondropp.dropplink.DropplinkProfile.Gender.FEMALE).birthYear(1994)
            .city("Pune").language("hi").custom("tier", "gold")
            .build()
        core.setProfile(profile.fields)
        // A second call before the flush merges into the same entry, custom per key.
        core.setProfile(app.ondropp.dropplink.DropplinkProfile.Builder("2026-12-01").custom("orders", 12).build().fields)
        http.enqueue(200, contactOk)
        time.advance(1_000)
        val sent = body(http.requests.last())
        val fixture = Contract.json("contact/request.profile.json").also { it.remove("installId") }
        assertEquals(fixture.getJSONObject("profile").toMap(), sent.getJSONObject("profile").toMap())

        core.clearProfile()
        http.enqueue(200, contactOk)
        time.advance(1_000)
        assertEquals(true, body(http.requests.last()).isNull("profile"))
    }

    @Test
    fun aProfileWithoutAConsentVersionIsDroppedAndBadFieldsAreLeftOut() {
        val http = FakeHttpClient()
        val core = started(http)
        http.enqueue(200, identifyOk)
        core.identify("u_123", null, null)
        time.advance(1_000)
        val before = http.paths.size
        core.setProfile(app.ondropp.dropplink.DropplinkProfile.Builder(" ").name("A").build().fields)
        time.advance(5_000)
        assertEquals(before, http.paths.size)

        core.setProfile(app.ondropp.dropplink.DropplinkProfile.Builder("v1").language("Hindi").birthYear(94).custom("Bad Key", "x").city("Pune").build().fields)
        http.enqueue(200, contactOk)
        time.advance(1_000)
        assertEquals("""{"consentVersion":"v1","city":"Pune"}""".let { org.json.JSONObject(it).toMap() }, body(http.requests.last()).getJSONObject("profile").toMap())
    }

    @Test
    fun trackingOffTellsTheServerOnceSoMarketingStopsAndTheTokenComesBackWhenItIsOn() {
        val http = FakeHttpClient()
        val core = started(http)
        http.enqueue(200, deviceOk)
        core.setPushToken(token)
        time.advance(1_000)
        assertEquals(listOf("/v1/init", "/v1/push/device"), http.paths)

        http.enqueue(200, deviceOk)
        core.setTrackingEnabled(false)
        time.advance(1_000)
        assertEquals(listOf("/v1/init", "/v1/push/device", "/v1/push/device"), http.paths)
        val off = Contract.json("push-device/request.tracking-off.json").also { it.remove("installId") }
        assertEquals(off.toString(), body(http.requests[2]).toString())

        // Nothing else while it is off: no events, no token, no second notice.
        core.track("viewed", null, null)
        core.setPushToken("$token-rotated")
        core.setTrackingEnabled(false)
        time.advance(60_000)
        assertEquals(3, http.paths.size)

        http.enqueue(200, deviceOk)
        core.setTrackingEnabled(true)
        time.advance(1_000)
        assertEquals(4, http.paths.size)
        assertEquals("$token-rotated", body(http.requests[3]).getJSONObject("push").getString("token"))
        assertEquals(false, body(http.requests[3]).has("tracking"))
    }
}

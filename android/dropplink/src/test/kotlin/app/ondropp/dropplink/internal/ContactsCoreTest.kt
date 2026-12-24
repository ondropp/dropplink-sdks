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
    fun matchesTheContractFixtureAndSendsOneMergedRequestAfterIdentify() {
        val http = FakeHttpClient()
        val core = started(http)
        core.identify("u_123", null, null)
        core.setPushToken(token)
        core.setEmail("  Priya@Example.com ")
        core.setPhone("+91 98765-43210")
        core.setConsent(email = true, sms = false, whatsapp = null, version = "2026-12-01")
        core.setConsent(whatsapp = true, email = null, sms = null, version = null)
        http.enqueue(200, identifyOk)
        http.enqueue(200, contactOk)
        time.advance(1_000)

        assertEquals(listOf("/v1/init", "/v1/identify", "/v1/contact"), http.paths)
        val request = http.requests[2].json
        assertEquals(http.requests[0].json.getString("installId"), request.getString("installId"))
        val fixture = Contract.json("contact/request.json")
        request.put("installId", fixture.getString("installId"))
        assertSameJson("", fixture, request)
        assertTrue(logs.any { it.contains("contact sent (consent, consentVersion, email, phone, push)") })
        assertFalse("never logs values", logs.any { it.contains("priya") || it.contains("98765") || it.contains(token) })
    }

    @Test
    fun contactCallsBeforeIdentifyAreDroppedButTheTokenWaitsForAUser() {
        val http = FakeHttpClient()
        val core = started(http)
        core.setEmail("priya@example.com")
        core.setPushToken(token)
        time.advance(5_000)
        assertEquals(listOf("/v1/init"), http.paths)
        assertTrue(logs.any { it.contains("setEmail dropped: call identify first") })

        core.identify("u_123", null, null)
        http.enqueue(200, identifyOk)
        http.enqueue(200, contactOk)
        time.advance(1_000)
        assertEquals(listOf("/v1/init", "/v1/identify", "/v1/contact"), http.paths)
        assertEquals(token, body(http.requests[2]).getJSONObject("push").getString("token"))
    }

    @Test
    fun theTokenIsSentAgainForEachNewUserAndWhenThePermissionChanges() {
        val http = FakeHttpClient()
        val core = started(http)
        core.identify("u_1", null, null)
        core.setPushToken(token)
        http.enqueue(200, identifyOk)
        http.enqueue(200, contactOk)
        time.advance(1_000)

        // Same token, same permission: nothing; foreground with no change: nothing.
        core.setPushToken(token)
        core.onForeground()
        time.advance(5_000)
        assertEquals(3, http.requests.size)

        // Notifications turned off in settings, noticed when the app comes back.
        environment.notifications = false
        core.onForeground()
        http.enqueue(200, contactOk)
        time.advance(1_000)
        assertFalse(body(http.requests[3]).getJSONObject("push").getBoolean("permission"))

        // Logout, then another user: the server detached the token, so it goes again.
        core.logout()
        core.identify("u_2", null, null)
        http.enqueue(200, identifyOk)
        http.enqueue(200, identifyOk)
        http.enqueue(200, contactOk)
        time.advance(1_000)
        assertEquals(listOf("/v1/identify", "/v1/identify", "/v1/contact"), http.paths.drop(4))
        assertEquals(JSONObject.NULL, http.requests[4].json.get("userId"))

        // Removing the token.
        core.setPushToken(null)
        http.enqueue(200, contactOk)
        time.advance(1_000)
        assertEquals(JSONObject.NULL, body(http.requests.last()).get("push"))
    }

    @Test
    fun theTokenAndWhatWasSentSurviveARestart() {
        val http = FakeHttpClient()
        val first = started(http)
        first.identify("u_1", null, null)
        first.setPushToken(token)
        http.enqueue(200, identifyOk)
        http.enqueue(200, contactOk)
        time.advance(1_000)

        val http2 = FakeHttpClient()
        val second = started(http2)
        second.identify("u_1", null, null) // same user: skipped
        time.advance(5_000)
        assertEquals(listOf("/v1/init"), http2.paths)

        environment.notifications = false
        val http3 = FakeHttpClient()
        http3.enqueue(200, organic)
        http3.enqueue(200, contactOk)
        core(http3).start() // init checks the permission
        time.advance(1_000)
        assertEquals(listOf("/v1/init", "/v1/contact"), http3.paths)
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
    fun trackingOffStopsContactCallsButKeepsTheToken() {
        val http = FakeHttpClient()
        val core = started(http)
        core.identify("u_1", null, null)
        core.setTrackingEnabled(false)
        core.setEmail("priya@example.com")
        core.setPushToken(token)
        time.advance(5_000)
        assertEquals(listOf("/v1/init"), http.paths)

        core.setTrackingEnabled(true)
        core.identify("u_1", null, null)
        http.enqueue(200, identifyOk)
        http.enqueue(200, contactOk)
        time.advance(1_000)
        assertEquals(listOf("/v1/init", "/v1/identify", "/v1/contact"), http.paths)
        assertTrue(body(http.requests[2]).has("push"))
    }
}

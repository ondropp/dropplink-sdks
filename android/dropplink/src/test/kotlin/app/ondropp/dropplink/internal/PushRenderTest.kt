package app.ondropp.dropplink.internal

import app.ondropp.dropplink.DropplinkConfig
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import kotlin.random.Random

/** Spec section 11, Push rendering: data messages the SDK draws, with delivery and dismiss receipts. */
class PushRenderTest {

    @get:Rule
    val tmp = TemporaryFolder()

    private val time = FakeScheduler()
    private val nowMs get() = 1_760_700_000_000L + time.nowMs
    private val environment = FakeEnvironment()
    private val organic get() = Contract.text("init/response.organic.json")
    private val deviceOk get() = Contract.text("push-device/response.json")
    private val token = "fcm-token-example-0123456789abcdef"

    private val message = mapOf(
        "dropplink_render" to "1",
        "dropplink_mid" to "bc_94e561642b6962c4737b",
        "dropplink_link" to "https://go.brand.com/sale",
        "dropplink_title" to "Sale",
        "dropplink_body" to "Up to 50% off",
        "dropplink_image" to "https://cdn.brand.com/sale.png",
        "dropplink_sound" to "chime",
        "dropplink_channel" to "offers",
        "dropplink_tag" to "sale",
        "screen" to "sale",
    )

    private fun started(http: FakeHttpClient, renderPushes: Boolean = true): DropplinkCore {
        http.enqueue(200, organic)
        val logger = Logger(enabled = true) { _, _ -> }
        return DropplinkCore(
            config = DropplinkConfig(keyId = "ak_3f9c1e2a7b6d4c80", secret = "s3cret", baseUrl = "https://api.test", renderPushes = renderPushes),
            storage = Storage(tmp.root.resolve("dropplink.json")),
            http = http,
            environment = environment,
            dispatcher = DeepLinkDispatcher(DirectExecutor),
            logger = logger,
            background = DirectExecutor,
            queue = EventQueue(tmp.root.resolve("dropplink-queue.json"), logger) { nowMs / 1000 },
            io = DirectExecutor,
            scheduler = time.scheduler,
            retryPolicy = RetryPolicy(random = Random(7)),
            clockMs = { nowMs },
            sleep = {},
        ).also { it.start() }
    }

    private val FakeHttpClient.paths get() = requests.map { it.url.removePrefix("https://api.test") }

    @Test
    fun parsesOnlyDropplinkDataMessages() {
        assertEquals(
            PushRender.Notice("bc_94e561642b6962c4737b", "Sale", "Up to 50% off", "https://cdn.brand.com/sale.png", "chime", "offers", "sale"),
            PushRender.parse(message::get),
        )
        // A notification message (no render flag), another sender's data, or a bad image are not drawn as given.
        assertNull(PushRender.parse((message - "dropplink_render")::get))
        assertNull(PushRender.parse(mapOf("dropplink_render" to "1", "title" to "Hi")::get))
        assertNull(PushRender.parse((message - "dropplink_title")::get))
        assertNull(PushRender.parse((message + ("dropplink_image" to "file:///etc/x"))::get)!!.image)
        assertNull(PushRender.parse((message + ("dropplink_sound" to "../x"))::get)!!.sound)
    }

    @Test
    fun registersTheDeviceAsRenderingOnlyWhenConfigured() {
        val http = FakeHttpClient()
        val core = started(http)
        core.setPushToken(token)
        http.enqueue(200, deviceOk)
        time.advance(1_000)
        assertEquals(listOf("/v1/init", "/v1/push/device"), http.paths)
        assertTrue(http.requests[1].json.getJSONObject("push").getBoolean("render"))

        val plain = FakeHttpClient()
        tmp.root.listFiles()?.forEach { it.delete() }
        val other = started(plain, renderPushes = false)
        other.setPushToken(token)
        plain.enqueue(200, deviceOk)
        time.advance(1_000)
        assertFalse(plain.requests[1].json.getJSONObject("push").has("render"))
    }

    @Test
    fun drawsTheMessageAndRecordsDeliveryOnceAndDismissal() {
        val http = FakeHttpClient()
        val core = started(http)
        assertTrue(core.handlePushMessage(message))
        assertTrue(core.handlePushMessage(message)) // FCM delivered it twice
        assertFalse(core.handlePushMessage(mapOf("title" to "not ours")))
        core.pushReceipt(PushRender.DISMISS_EVENT, "bc_94e561642b6962c4737b")
        assertEquals(2, environment.shown.size)
        http.enqueue(200, """{"accepted":2,"duplicates":0,"rejected":[]}""")
        time.advance(60_000)
        val events = http.requests.last().json.getJSONArray("events")
        val sent = (0 until events.length()).map { events.getJSONObject(it) }
        assertEquals(listOf("dropplink_push_delivered", "dropplink_push_dismiss"), sent.map { it.getString("name") })
        assertTrue(sent.all { it.getJSONObject("props").getString("message_id") == "bc_94e561642b6962c4737b" })
    }

    @Test
    fun sendsReceiptsKeptWhileTheSdkWasNotInitialized() {
        val file = tmp.root.resolve("receipts.json")
        val kept = PendingReceipts(file)
        kept.add(PushRender.DELIVERED_EVENT, "bc_1")
        kept.add(PushRender.DELIVERED_EVENT, "bc_1")
        kept.add(PushRender.DISMISS_EVENT, "bc_1")
        assertEquals(listOf(PushRender.DELIVERED_EVENT to "bc_1", PushRender.DISMISS_EVENT to "bc_1"), PendingReceipts(file).drain())
        assertEquals(emptyList<Pair<String, String>>(), PendingReceipts(file).drain())

        environment.pendingReceipts += PushRender.DELIVERED_EVENT to "bc_2"
        val http = FakeHttpClient()
        started(http)
        http.enqueue(200, """{"accepted":1,"duplicates":0,"rejected":[]}""")
        time.advance(60_000)
        val events = http.requests.last().json.getJSONArray("events")
        assertEquals("dropplink_push_delivered", events.getJSONObject(0).getString("name"))
        assertEquals("bc_2", events.getJSONObject(0).getJSONObject("props").getString("message_id"))
    }

    @Test
    fun recordsNoDeliveryWhenThePhoneHidesTheAppsNotifications() {
        val http = FakeHttpClient()
        val core = started(http)
        environment.notificationsShown = false
        assertTrue(core.handlePushMessage(message))
        time.advance(60_000)
        assertEquals(listOf("/v1/init"), http.paths)
    }
}

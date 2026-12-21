package online.ymessage.audio

import org.json.JSONObject
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** One answer awaited from the helper (CompletableFuture needs Android 7). */
internal class HelperAnswer {
    private val done = CountDownLatch(1)
    @Volatile private var value: JSONObject? = null

    /** [answer] null: the helper is gone, so nobody waits any longer. */
    fun complete(answer: JSONObject?) {
        value = answer
        done.countDown()
    }

    fun await(seconds: Long): JSONObject? = try {
        done.await(seconds, TimeUnit.SECONDS)
        value
    } catch (_: InterruptedException) { null }
}

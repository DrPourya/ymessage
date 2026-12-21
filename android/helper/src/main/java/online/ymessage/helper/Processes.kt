package online.ymessage.helper

import java.util.concurrent.TimeUnit

/** Waits up to [seconds] for the process to end; false when it still runs. (`Process.waitFor(timeout)` needs Android 8.) */
fun Process.endsWithin(seconds: Long): Boolean {
    val exit = Thread { runCatching { waitFor() } }.apply { isDaemon = true; start() }
    exit.join(TimeUnit.SECONDS.toMillis(seconds))
    return !exit.isAlive
}

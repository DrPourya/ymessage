package online.ymessage.client.ext

import online.ymessage.core.ext.EchoExtension
import online.ymessage.core.ext.YMExtension

/**
 * The extensions the Android client runs (protocol §7, docs/EXTENDING.md). Add yours here: ClientApp registers this
 * list, announces it in every sync and routes the Android phone's extension messages to it (main thread).
 */
fun clientExtensions(): List<YMExtension> = listOf(
    EchoExtension(),
)

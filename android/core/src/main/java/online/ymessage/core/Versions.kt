package online.ymessage.core

/** Release versions are dotted numbers ("1.4.0"); anything else is never an update. */
fun isNewerVersion(latest: String, current: String): Boolean {
    fun parts(v: String) = v.takeIf { it.matches(Regex("""\d{1,6}(\.\d{1,6}){0,3}""")) }?.split('.')?.map { it.toInt() }
    val a = parts(latest) ?: return false
    val b = parts(current) ?: return false
    for (i in 0 until maxOf(a.size, b.size)) {
        val d = a.getOrElse(i) { 0 } - b.getOrElse(i) { 0 }
        if (d != 0) return d > 0
    }
    return false
}

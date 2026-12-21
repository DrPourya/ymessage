package online.ymessage.ui

import android.content.Context
import android.graphics.Typeface

/** Vazirmatn, from assets because font resources need Android 8. */
internal object Fonts {
    private var regular: Typeface? = null
    private var bold: Typeface? = null

    fun regular(ctx: Context): Typeface = regular ?: load(ctx, "vazirmatn_regular").also { regular = it }
    fun bold(ctx: Context): Typeface = bold ?: load(ctx, "vazirmatn_bold").also { bold = it }

    private fun load(ctx: Context, name: String) = Typeface.createFromAsset(ctx.applicationContext.assets, "fonts/$name.ttf")
}

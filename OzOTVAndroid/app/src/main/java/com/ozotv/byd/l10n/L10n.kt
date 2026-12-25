package com.ozotv.byd.l10n

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.staticCompositionLocalOf
import kotlinx.serialization.json.Json
import java.util.Locale

/** Language code in use, such as "en" or "ar". */
val LocalLanguage = staticCompositionLocalOf { "en" }

/** Translates [key] (the English text) for the current language. `{1}`, `{2}`… are replaced by [args]. */
@Composable
@ReadOnlyComposable
fun tr(key: String, vararg args: Any): String = L10n.text(key, LocalLanguage.current, *args)

object L10n {
    /** Same languages as the iPhone and Apple TV apps, each named in its own language. */
    val languages: Map<String, String> = linkedMapOf(
        "en" to "English", "ar" to "العربية", "fr" to "Français", "es" to "Español", "de" to "Deutsch", "tr" to "Türkçe"
    )

    @Volatile
    private var tables: Map<String, Map<String, String>> = emptyMap()

    /** Reads the tables generated from the Apple apps' strings, plus Android-only ones. */
    fun load(context: Context) {
        if (tables.isNotEmpty()) return
        tables = languages.keys.filter { it != "en" }.associateWith { code ->
            runCatching {
                context.assets.open("l10n/$code.json").bufferedReader().use { Json.decodeFromString<Map<String, String>>(it.readText()) }
            }.getOrDefault(emptyMap())
        }
    }

    fun resolve(setting: String): String {
        val code = if (setting == "system") Locale.getDefault().language else setting
        return code.takeIf { it in languages } ?: "en"
    }

    fun text(key: String, language: String, vararg args: Any): String =
        args.foldIndexed(tables[language]?.get(key) ?: key) { index, text, arg -> text.replace("{${index + 1}}", arg.toString()) }
}

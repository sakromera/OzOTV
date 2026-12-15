package com.ozotv.byd.ui.theme

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import com.ozotv.byd.model.OzAccentTheme

data class OzPalette(
    val background: Color = Color(0xFF070A10),
    val surface: Color = Color(0xFF101624),
    val surfaceElevated: Color = Color(0xFF172033),
    val border: Color = Color(0xFF25324B),
    val textPrimary: Color = Color(0xFFF8FAFC),
    val textSecondary: Color = Color(0xFF94A3B8),
    val accent: Color = Color(0xFF22D3EE),
    val accentContainer: Color = Color(0xFF0E4A5C),
    val danger: Color = Color(0xFFF43F5E),
    val warning: Color = Color(0xFFF59E0B),
    val success: Color = Color(0xFF10B981)
)

fun paletteFor(theme: OzAccentTheme): OzPalette = when (theme) {
    OzAccentTheme.CYAN -> OzPalette(
        accent = Color(0xFF22D3EE),
        accentContainer = Color(0xFF0E4D5D)
    )
    OzAccentTheme.CRIMSON -> OzPalette(
        accent = Color(0xFFF4434E),
        accentContainer = Color(0xFF6B1822)
    )
    OzAccentTheme.AMBER -> OzPalette(
        accent = Color(0xFFF5B838),
        accentContainer = Color(0xFF69480F)
    )
    OzAccentTheme.EMERALD -> OzPalette(
        accent = Color(0xFF2CD67B),
        accentContainer = Color(0xFF115432)
    )
}

val LocalOzPalette = staticCompositionLocalOf { OzPalette() }

private val CarTypography = Typography(
    headlineLarge = TextStyle(fontSize = 32.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.5).sp),
    headlineMedium = TextStyle(fontSize = 26.sp, fontWeight = FontWeight.Bold),
    headlineSmall = TextStyle(fontSize = 22.sp, fontWeight = FontWeight.SemiBold),
    titleLarge = TextStyle(fontSize = 20.sp, fontWeight = FontWeight.SemiBold),
    titleMedium = TextStyle(fontSize = 17.sp, fontWeight = FontWeight.SemiBold),
    bodyLarge = TextStyle(fontSize = 16.sp, fontWeight = FontWeight.Normal),
    bodyMedium = TextStyle(fontSize = 14.sp, fontWeight = FontWeight.Normal),
    labelLarge = TextStyle(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
    labelMedium = TextStyle(fontSize = 13.sp, fontWeight = FontWeight.Medium)
)

@Composable
fun OzOTVTheme(
    accentTheme: OzAccentTheme,
    content: @Composable () -> Unit
) {
    val palette = paletteFor(accentTheme)
    val colorScheme = darkColorScheme(
        primary = palette.accent,
        onPrimary = Color(0xFF041017),
        primaryContainer = palette.accentContainer,
        onPrimaryContainer = palette.textPrimary,
        secondary = palette.accent,
        background = palette.background,
        onBackground = palette.textPrimary,
        surface = palette.surface,
        onSurface = palette.textPrimary,
        surfaceVariant = palette.surfaceElevated,
        onSurfaceVariant = palette.textSecondary,
        outline = palette.border,
        error = palette.danger
    )

    CompositionLocalProvider(LocalOzPalette provides palette) {
        MaterialTheme(
            colorScheme = colorScheme,
            typography = CarTypography,
            content = content
        )
    }
}

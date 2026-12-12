package io.github.mikachu1302.homehub.ui

import io.github.mikachu1302.homehub.R
import io.github.mikachu1302.homehub.core.Appearance
import io.github.mikachu1302.homehub.core.Backdrop
import io.github.mikachu1302.homehub.core.Corners
import io.github.mikachu1302.homehub.core.UiStyle

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Shapes
import androidx.compose.material3.TextButton
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlin.math.hypot

/**
 * The look, taken over from tv-remote unchanged (docs/DESIGN.md), so its screens can move in without changes. Every
 * composable reads [LocalTerm] (style + palette) or the Material colour scheme made from it, never a hard-coded colour.
 * Sizes that are the same in both styles live in [Dimens].
 */
object Dimens {
    val screenPadding = 16.dp
    val topPadding = 8.dp
    val gap = 12.dp
    val rowPadding = 16.dp
    val iconBox = 44.dp
    val toggleWidth = 84.dp
    val buttonHeight = 48.dp
    val menuEntryHeight = 72.dp
}

/**
 * One colour scheme. [primary] means "alive" (on, connected, focus, plus and minus keys),
 * [action] is the action (OK, the app that is open, the mic), [soft] a quiet third colour.
 */
data class Palette(
    val id: String,
    val name: String,
    val bg: Color,
    val surface: Color,
    /** Borders of controls: at least 3:1 against [bg]. */
    val border: Color,
    val text: Color,
    /** Secondary text: at least 4.5:1 against [bg]. */
    val dim: Color,
    val primary: Color,
    val action: Color,
    val soft: Color,
    val warn: Color,
    /** A palette with a rainbow in it (Pride): shown as dots in its chip and as the ring of the dial. */
    val stripes: List<Color>? = null,
)

private fun c(hex: Long) = Color(0xFF000000 or hex)

object Palettes {
    val Neon = Palette(
        "neon", "Neon", bg = c(0x07090A), surface = c(0x0E1411), border = c(0x3A6B49),
        text = c(0xC9FFD6), dim = c(0x86B995), primary = c(0x39FF14), action = c(0xFF2E97),
        soft = c(0xFF8FB7), warn = c(0xFFB454),
    )
    val Dracula = Palette(
        "dracula", "Dracula", bg = c(0x1E1F29), surface = c(0x282A36), border = c(0x6272A4),
        text = c(0xF8F8F2), dim = c(0xA4ADCF), primary = c(0x50FA7B), action = c(0xFF79C6),
        soft = c(0xBD93F9), warn = c(0xF1FA8C),
    )
    val Synthwave = Palette(
        "synthwave", "Synthwave", bg = c(0x120B24), surface = c(0x1D1238), border = c(0x7A58C9),
        text = c(0xF0E6FF), dim = c(0xB9A7E6), primary = c(0x36F9F6), action = c(0xFF3CAC),
        soft = c(0xFFE66D), warn = c(0xFFB454),
    )
    val Catppuccin = Palette(
        "catppuccin", "Catppuccin", bg = c(0x1E1E2E), surface = c(0x313244), border = c(0x6C7086),
        text = c(0xCDD6F4), dim = c(0xA6ADC8), primary = c(0xA6E3A1), action = c(0xCBA6F7),
        soft = c(0xF5C2E7), warn = c(0xF9E2AF),
    )
    val Gruvbox = Palette(
        "gruvbox", "Gruvbox", bg = c(0x1D2021), surface = c(0x282828), border = c(0x7C6F64),
        text = c(0xEBDBB2), dim = c(0xA89984), primary = c(0xB8BB26), action = c(0xFE8019),
        soft = c(0xFABD2F), warn = c(0xFF6B57),
    )
    val Tokyo = Palette(
        "tokyo", "Tokyo Night", bg = c(0x1A1B26), surface = c(0x24283B), border = c(0x6A73A0),
        text = c(0xC0CAF5), dim = c(0x9AA5CE), primary = c(0x7AA2F7), action = c(0xBB9AF7),
        soft = c(0x7DCFFF), warn = c(0xE0AF68),
    )
    val Nord = Palette(
        "nord", "Nord", bg = c(0x2E3440), surface = c(0x3B4252), border = c(0x7B88A1),
        text = c(0xECEFF4), dim = c(0xAEB7C8), primary = c(0xA3BE8C), action = c(0x88C0D0),
        soft = c(0xEBCB8B), warn = c(0xE8A08A),
    )
    val Amber = Palette(
        "amber", "Amber CRT", bg = c(0x0C0A05), surface = c(0x14100A), border = c(0x7A5A12),
        text = c(0xFFD98A), dim = c(0xC49A3C), primary = c(0xFFB000), action = c(0xFF6A00),
        soft = c(0xFFD166), warn = c(0xFF4D4D),
    )
    val Matrix = Palette(
        "matrix", "Matrix", bg = c(0x020A04), surface = c(0x06140A), border = c(0x1F7A3A),
        text = c(0xB8FFC8), dim = c(0x5FD47B), primary = c(0x00FF41), action = c(0xCCFF00),
        soft = c(0x00CC66), warn = c(0xFFD23F),
    )

    /** Inspired by the Progress Pride flag: light blue and pink as the accents, the six stripes as the rainbow. */
    val Pride = Palette(
        "pride", "Pride", bg = c(0x100E17), surface = c(0x1B1826), border = c(0x7B6FA0),
        text = c(0xF6F2FF), dim = c(0xC2B8DE), primary = c(0x74D7EE), action = c(0xFF7EB3),
        soft = c(0xFFED00), warn = c(0xFF8C00),
        stripes = listOf(c(0xFF4B4B), c(0xFF8C00), c(0xFFED00), c(0x2FD05B), c(0x3D7BFF), c(0xA24BD6)),
    )

    val all = listOf(Neon, Dracula, Synthwave, Catppuccin, Gruvbox, Tokyo, Nord, Amber, Matrix, Pride)

    fun byId(id: String?): Palette = all.firstOrNull { it.id == id } ?: Neon
}

val VT323 = FontFamily(Font(R.font.vt323_regular, FontWeight.Normal))

val FiraCode = FontFamily(
    Font(R.font.fira_code, FontWeight.Normal, variationSettings = FontVariation.Settings(FontVariation.weight(400))),
    Font(R.font.fira_code, FontWeight.Bold, variationSettings = FontVariation.Settings(FontVariation.weight(700))),
)

/** What every composable asks for: the style, the colours, and what follows from them. */
class TermTheme(
    val style: UiStyle, val palette: Palette, val scanlines: Boolean, val corners: Corners = Corners.Auto,
    val backdrop: Backdrop = Backdrop.Glow, val keyScale: Float = 1f,
) {
    val crt get() = style == UiStyle.Crt
    val font: FontFamily get() = if (crt) VT323 else FiraCode

    /** Square corners: what the user chose, or the style's own (square for Neon CRT) when it follows the style. */
    val square get() = when (corners) {
        Corners.Square -> true
        Corners.Round -> false
        Corners.Auto -> crt
    }

    /** A key height or size [d] as the user's key size makes it. */
    fun key(d: Dp): Dp = d * keyScale

    /** [round] with rounded corners, a rectangle with square ones: for the shapes that are only round in the glass layout. */
    fun shape(round: Shape): Shape = if (square) RectangleShape else round

    /** Shape of keys, tiles and panes. */
    val controlShape: Shape get() = if (square) RectangleShape else RoundedCornerShape(16.dp)

    val buttonShape: Shape get() = if (square) RectangleShape else RoundedCornerShape(12.dp)

    /** VT323 is drawn small: text is scaled up so its size matches the other font. */
    val fontScale: Float get() = if (crt) 1.3f else 1f
}

val LocalTerm = staticCompositionLocalOf { TermTheme(UiStyle.Crt, Palettes.Neon, true) }

private fun typography(font: FontFamily): Typography {
    val b = Typography()
    // Line heights follow the font: the defaults assume a different font and get scaled up with it.
    fun TextStyle.f() = copy(fontFamily = font, lineHeight = TextUnit.Unspecified)
    return Typography(
        displayLarge = b.displayLarge.f(), displayMedium = b.displayMedium.f(), displaySmall = b.displaySmall.f(),
        headlineLarge = b.headlineLarge.f(), headlineMedium = b.headlineMedium.f(), headlineSmall = b.headlineSmall.f(),
        titleLarge = b.titleLarge.f(), titleMedium = b.titleMedium.f(), titleSmall = b.titleSmall.f(),
        bodyLarge = b.bodyLarge.f(), bodyMedium = b.bodyMedium.f(), bodySmall = b.bodySmall.f(),
        labelLarge = b.labelLarge.f(), labelMedium = b.labelMedium.f(), labelSmall = b.labelSmall.f(),
    )
}

private fun colorScheme(p: Palette) = darkColorScheme(
    primary = p.primary, onPrimary = p.bg,
    primaryContainer = p.surface, onPrimaryContainer = p.primary,
    secondary = p.action, onSecondary = p.bg,
    tertiary = p.soft, onTertiary = p.bg,
    background = p.bg, onBackground = p.text,
    surface = p.bg, onSurface = p.text,
    surfaceVariant = p.surface, onSurfaceVariant = p.dim,
    surfaceContainer = p.surface, surfaceContainerHigh = p.surface, surfaceContainerHighest = p.surface,
    outline = p.border, outlineVariant = p.border,
    error = p.warn, onError = p.bg,
)

private fun shapes(square: Boolean): Shapes = if (square) {
    val square = RoundedCornerShape(0.dp)
    Shapes(square, square, square, square, square)
} else {
    Shapes(
        extraSmall = RoundedCornerShape(8.dp), small = RoundedCornerShape(12.dp), medium = RoundedCornerShape(16.dp),
        large = RoundedCornerShape(20.dp), extraLarge = RoundedCornerShape(24.dp),
    )
}

@Composable
fun HomeHubTheme(look: Appearance, content: @Composable () -> Unit) {
    val palette = Palettes.byId(look.palette)
    val term = TermTheme(look.style, palette, look.scanlines, look.corners, look.backdrop, look.keySize.scale)
    val d = LocalDensity.current
    // Scaling the font scale makes every `sp` in the app follow the style's font and the user's text size.
    val scale = term.fontScale * look.textSize.scale
    val density = if (scale == 1f) d else Density(d.density, d.fontScale * scale)
    CompositionLocalProvider(LocalTerm provides term, LocalDensity provides density) {
        MaterialTheme(colorScheme = colorScheme(palette), typography = typography(term.font), shapes = shapes(term.square), content = content)
    }
}

// ------------------------------------------------------------------ drawing helpers

/** A glow around [shape]: a few wide, faint strokes of [color] drawn behind the element. */
fun Modifier.glow(color: Color, shape: Shape, width: Dp = 2.dp): Modifier = drawBehind {
    val outline = shape.createOutline(size, layoutDirection, this)
    val w = width.toPx()
    for ((mult, alpha) in listOf(9f to 0.05f, 6f to 0.08f, 3.5f to 0.16f)) {
        strokeOutline(outline, color.copy(alpha = alpha), w * mult)
    }
}

private fun DrawScope.strokeOutline(outline: Outline, color: Color, width: Float) {
    when (outline) {
        is Outline.Rectangle -> drawRect(color, outline.rect.topLeft, outline.rect.size, style = Stroke(width))
        is Outline.Rounded -> {
            val r = outline.roundRect
            drawRoundRect(
                color, Offset(r.left, r.top), Size(r.width, r.height),
                CornerRadius(r.topLeftCornerRadius.x, r.topLeftCornerRadius.y), style = Stroke(width),
            )
        }
        is Outline.Generic -> drawPath(outline.path, color, style = Stroke(width))
    }
}

/** A key height or size [d] with the current key size. */
@Composable
@ReadOnlyComposable
fun keyH(d: Dp): Dp = LocalTerm.current.key(d)

/** [round] with the current corners: a rectangle when they are square. For shapes that are only round in the glass layout. */
@Composable
@ReadOnlyComposable
fun cornered(round: Shape): Shape = LocalTerm.current.shape(round)

/** A pane in the current style: surface fill and border, glowing when [glowColor] is given. */
@Composable
fun Modifier.pane(shape: Shape = LocalTerm.current.controlShape, glowColor: Color? = null): Modifier {
    val t = LocalTerm.current
    val border = glowColor ?: if (t.crt) t.palette.border else t.palette.primary.copy(alpha = 0.30f)
    val glowing = if (glowColor != null) glow(glowColor, shape) else this
    return glowing.background(t.palette.surface, shape).border(if (t.crt) 2.dp else 1.dp, border, shape)
}

/** CRT scanlines and a darkened rim over everything below it. */
fun Modifier.crtOverlay(): Modifier = drawWithContent {
    drawContent()
    val line = Color.Black.copy(alpha = 0.22f)
    val step = 3.dp.toPx()
    val thickness = 1.dp.toPx()
    var y = 0f
    while (y < size.height) {
        drawRect(line, topLeft = Offset(0f, y), size = Size(size.width, thickness))
        y += step
    }
    drawRect(
        Brush.radialGradient(
            0f to Color.Transparent, 0.6f to Color.Transparent, 1f to Color.Black.copy(alpha = 0.5f),
            center = center, radius = hypot(size.width, size.height) / 2,
        ),
    )
}

/** The screen background: flat for the CRT style, soft colour glows in two corners for glass. */
@Composable
fun Modifier.termBackground(): Modifier {
    val t = LocalTerm.current
    val p = t.palette
    val stripes = p.stripes
    return if (t.backdrop == Backdrop.Black) {
        background(Color.Black)
    } else if (t.crt || t.backdrop == Backdrop.Plain) {
        background(p.bg)
    } else if (stripes != null) {
        // Home Hub addition (decided 2026-11-17): a palette with a flag glows in all its colours ("aurora").
        background(p.bg).drawBehind {
            listOf(
                Triple(0, Offset(size.width * 0.95f, 0f), 0.22f),
                Triple(2, Offset(size.width * 0.55f, -size.height * 0.03f), 0.14f),
                Triple(3, Offset(0f, size.height * 0.4f), 0.13f),
                Triple(4, Offset(size.width, size.height * 0.7f), 0.19f),
                Triple(5, Offset(size.width * 0.1f, size.height * 1.03f), 0.23f),
            ).forEach { (i, center, alpha) ->
                drawRect(
                    Brush.radialGradient(
                        listOf(stripes[i % stripes.size].copy(alpha = alpha), Color.Transparent),
                        center = center, radius = size.width * 0.95f,
                    ),
                )
            }
        }
    } else {
        background(p.bg).drawBehind {
            drawRect(
                Brush.radialGradient(
                    listOf(p.action.copy(alpha = 0.30f), Color.Transparent),
                    center = Offset(size.width * 0.92f, 0f), radius = size.width * 1.1f,
                ),
            )
            drawRect(
                Brush.radialGradient(
                    listOf(p.primary.copy(alpha = 0.16f), Color.Transparent),
                    center = Offset(0f, size.height), radius = size.width * 1.0f,
                ),
            )
        }
    }
}

/**
 * Home Hub addition: the [i]th decorative accent. A palette with a flag (Pride) goes through its colours; others use
 * [Palette.primary]. Only for decoration (icons, dots, the HDMI keys): "on" stays primary and OK stays action.
 */
fun Palette.accent(i: Int): Color = stripes?.let { it[((i % it.size) + it.size) % it.size] } ?: primary

/** Home Hub addition: a thin rainbow line in the flag's colours, for palettes that have one (under page headers). */
@Composable
fun FlagLine(modifier: Modifier = Modifier) {
    val stripes = LocalTerm.current.palette.stripes ?: return
    Box(modifier.fillMaxWidth().height(3.dp).background(Brush.horizontalGradient(stripes), RoundedCornerShape(2.dp)))
}

// ------------------------------------------------------------------ themed Material buttons

@Composable
fun TButton(onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, content: @Composable RowScope.() -> Unit) =
    Button(onClick, modifier, enabled, shape = LocalTerm.current.buttonShape, content = content)

@Composable
fun TOutlinedButton(onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, content: @Composable RowScope.() -> Unit) =
    OutlinedButton(onClick, modifier, enabled, shape = LocalTerm.current.buttonShape, content = content)

@Composable
fun TTextButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    contentPadding: androidx.compose.foundation.layout.PaddingValues = androidx.compose.material3.ButtonDefaults.TextButtonContentPadding,
    content: @Composable RowScope.() -> Unit,
) = TextButton(onClick, modifier, enabled, shape = LocalTerm.current.buttonShape, contentPadding = contentPadding, content = content)

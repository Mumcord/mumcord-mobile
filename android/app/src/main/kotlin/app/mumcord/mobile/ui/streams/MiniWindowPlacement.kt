// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.streams

import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.absoluteOffset
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import app.mumcord.mobile.R
import kotlin.math.roundToInt

/** How far the mini window stays below the status bar: clear of the screens' headers. */
val MINI_WINDOW_TOP = 92.dp

/**
 * Places the mini window in [corner] of the space it floats over (mobile issue #60). The user
 * drags it with one finger; let go, it snaps to the nearest corner, which [onMove] reports. A
 * drag is no tap, so it does not open the stream. TalkBack offers the other corners as actions.
 * [topInsets] (the status bar), [top] and [bottom] keep it clear of the headers, the voice bar
 * and the message field.
 */
@Composable
fun MiniWindowPlacement(
    corner: MiniCorner,
    onMove: (MiniCorner) -> Unit,
    topInsets: WindowInsets,
    bottom: Dp,
    modifier: Modifier = Modifier,
    top: Dp = MINI_WINDOW_TOP,
    window: @Composable (Modifier) -> Unit,
) {
    val ltr = LocalLayoutDirection.current == LayoutDirection.Ltr
    val actions = moveActions(corner, ltr, onMove)
    BoxWithConstraints(
        modifier
            .fillMaxSize()
            .windowInsetsPadding(topInsets)
            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal))
            .padding(start = MINI_WINDOW_MARGIN, end = MINI_WINDOW_MARGIN, top = top, bottom = bottom),
    ) {
        val width = constraints.maxWidth.toFloat()
        val height = constraints.maxHeight.toFloat()
        var drag by remember { mutableStateOf(Offset.Zero) }
        var size by remember { mutableStateOf(IntSize.Zero) }
        val alignment = when (corner) {
            MiniCorner.TopStart -> Alignment.TopStart
            MiniCorner.TopEnd -> Alignment.TopEnd
            MiniCorner.BottomStart -> Alignment.BottomStart
            MiniCorner.BottomEnd -> Alignment.BottomEnd
        }
        window(
            Modifier
                .align(alignment)
                .onSizeChanged { size = it }
                // The finger moves in screen pixels, whichever way the text runs.
                .absoluteOffset { IntOffset(drag.x.roundToInt(), drag.y.roundToInt()) }
                .pointerInput(corner, width, height, ltr) {
                    detectDragGestures(
                        onDragEnd = {
                            val left = if (corner.start == ltr) 0f else width - size.width
                            val top = if (corner.top) 0f else height - size.height
                            val middleX = left + drag.x + size.width / 2f
                            val middleY = top + drag.y + size.height / 2f
                            val fromStart = if (ltr) middleX else width - middleX
                            drag = Offset.Zero
                            onMove(nearestCorner(fromStart, middleY, width, height))
                        },
                        onDragCancel = { drag = Offset.Zero },
                    ) { change, amount ->
                        change.consume()
                        drag += amount
                    }
                }
                .semantics { customActions = actions },
        )
    }
}

/** "Move to top left" and so on, for the three corners the window is not in. */
@Composable
private fun moveActions(corner: MiniCorner, ltr: Boolean, onMove: (MiniCorner) -> Unit): List<CustomAccessibilityAction> {
    val labels = MiniCorner.entries.associateWith { target ->
        // The labels name the screen's left and right; start is the right in right-to-left text.
        val left = target.start == ltr
        stringResource(
            when {
                target.top && left -> R.string.stream_move_top_left
                target.top -> R.string.stream_move_top_right
                left -> R.string.stream_move_bottom_left
                else -> R.string.stream_move_bottom_right
            },
        )
    }
    return MiniCorner.entries.filter { it != corner }.map { target ->
        CustomAccessibilityAction(labels.getValue(target)) {
            onMove(target)
            true
        }
    }
}

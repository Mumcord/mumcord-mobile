// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile

import app.mumcord.mobile.session.IdleTimes
import app.mumcord.mobile.platform.camera.CameraFrames
import app.mumcord.mobile.platform.camera.CameraSource
import app.mumcord.mobile.platform.camera.CameraTrouble
import kotlinx.coroutines.flow.Flow

/**
 * What only the automated tests may change. This is the product's side of it: nothing can be
 * changed. The debug build has the same object with values a test sets.
 */
object TestSettings {
    /** See `endRequestMeans`: never in the product. */
    const val treatOutputAsHeadset: Boolean = false

    /** "Disconnect when alone" always takes its 30 minutes and its one minute of warning. */
    val idleTimes: IdleTimes = IdleTimes()

    /** The scanner always reads from the camera. */
    val qrTexts: Flow<String>? = null

    /** A ban always lasts the chosen length. */
    val banSeconds: UInt? = null

    /** An own message can always be edited for the engine's 24 hours. */
    val editWindowMs: Long? = null

    /** The shared camera is always the phone's camera. */
    val cameraSource: TestCameraSource? = null
}

/** Makes a camera from where its pictures go and what it calls when it cannot run. */
typealias TestCameraSource = (frames: CameraFrames, onTrouble: (CameraTrouble) -> Unit) -> CameraSource

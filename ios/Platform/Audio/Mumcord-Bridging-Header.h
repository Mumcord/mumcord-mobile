/* SPDX-License-Identifier: AGPL-3.0-only */

/* The C parts of the app that its Swift code calls. */

#include "AudioIO.h"
/* The pictures of watched streams (Platform/Video); by its path, because the bridging header does not see the header search paths. */
#include "../../../bridge/include/mumcord_video.h"
/* The pictures of the shared camera (Platform/Camera). */
#include "../../../bridge/include/mumcord_camera.h"
/* Swift runtime failures as crash reports (Platform/Crash). */
#include "../Crash/CrashTrap.h"

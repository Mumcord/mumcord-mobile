/* SPDX-License-Identifier: AGPL-3.0-only */

/*
 * Swift runtime failures as crash reports (FR-5.103). A failed `precondition`, a `fatalError`,
 * a force unwrap of nil, an index out of range or an arithmetic overflow stop the app with a
 * trap instruction, which ends it with SIGTRAP. The engine's own handler (installed by
 * `crash_install`) records SIGSEGV, SIGBUS, SIGILL, SIGFPE and SIGABRT, but not SIGTRAP.
 *
 * The handler is written in C on purpose: a signal handler may only make async-signal-safe
 * calls (no allocation, no locks), which Swift code cannot promise. It writes the record file
 * named at install with open, write and close only: a first line `SIGTRAP`, then one line
 * `frame <image> 0x<offset>` per stack frame, the innermost first, where `<offset>` counts from
 * the start of the image (the addresses of the crashed run mean nothing in the next one). A
 * frame outside every known image is `frame ? 0x<address>`. The next start turns the record
 * into a report through the engine (`CrashReporting.swift`).
 */

#ifndef MUMCORD_CRASH_TRAP_H
#define MUMCORD_CRASH_TRAP_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Notes the images loaded now (their names without folders, and where they lie) and installs
 * the SIGTRAP handler, which writes the record to `path`. Call once, at start. Returns 0, or -1
 * when the path is too long or the handler could not be installed.
 */
int mumcord_trap_install(const char *path);

/*
 * Writes the record of a trap into `fd`: `pc` first, then the return addresses found by
 * following the frame pointers from `fp`, as long as each frame lies inside `[stack_low,
 * stack_high)` and above the one before. Async-signal-safe; the handler's own work, open for
 * the tests.
 */
void mumcord_trap_write(int fd, uintptr_t pc, uintptr_t fp, uintptr_t stack_low, uintptr_t stack_high);

/*
 * Gives SIGABRT back to the system's default action. An uncaught Objective-C exception, once it
 * is saved as a report of its own, ends the app with `abort()`; without this the engine's handler
 * would save the same crash a second time, as a native crash.
 */
void mumcord_abort_default(void);

#ifdef __cplusplus
}
#endif

#endif

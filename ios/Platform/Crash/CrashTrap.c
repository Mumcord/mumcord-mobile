/* SPDX-License-Identifier: AGPL-3.0-only */

#include "CrashTrap.h"

#include <fcntl.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <pthread.h>
#include <signal.h>
#include <string.h>
#include <sys/ucontext.h>
#include <unistd.h>

/* Enough for every image an app has loaded at start (a few hundred, most of them the system's). */
#define MAX_IMAGES 2048
#define MAX_NAME 64
#define MAX_FRAMES 64
#define MAX_PATH 1024

#if defined(__arm64__)
/* Return addresses of the system's code may carry a pointer signature in their high bits. */
#define CODE_MASK ((uintptr_t)0x0000000fffffffffULL)
#else
#define CODE_MASK (~(uintptr_t)0)
#endif

typedef struct {
    uintptr_t start;
    uintptr_t end;
    char name[MAX_NAME];
} Image;

/* Filled once at install, before the handler exists; the handler only reads them. */
static Image images[MAX_IMAGES];
static uint32_t image_count;
static char record_path[MAX_PATH];

/* The size of the `__TEXT` segment, where the code of an image lies. */
static uintptr_t text_size(const struct mach_header_64 *header) {
    const uint8_t *command = (const uint8_t *)(header + 1);
    for (uint32_t i = 0; i < header->ncmds; i++) {
        const struct load_command *load = (const struct load_command *)command;
        if (load->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *segment = (const struct segment_command_64 *)command;
            if (strncmp(segment->segname, SEG_TEXT, sizeof(segment->segname)) == 0) {
                return (uintptr_t)segment->vmsize;
            }
        }
        command += load->cmdsize;
    }
    return 0;
}

/* The name of an image without its folders, which name the app's install and the user. */
static void note_image(Image *image, const struct mach_header_64 *header, const char *path) {
    const char *name = strrchr(path, '/');
    name = name ? name + 1 : path;
    strlcpy(image->name, name, sizeof(image->name));
    image->start = (uintptr_t)header;
    image->end = image->start + text_size(header);
}

static void put(int fd, const char *text, size_t length) {
    while (length > 0) {
        ssize_t written = write(fd, text, length);
        if (written <= 0) return;
        text += written;
        length -= (size_t)written;
    }
}

static void put_text(int fd, const char *text) {
    put(fd, text, strlen(text));
}

/* `0x<hex>` without allocating. */
static void put_hex(int fd, uintptr_t value) {
    char buffer[2 + sizeof(uintptr_t) * 2];
    size_t length = sizeof(buffer);
    do {
        buffer[--length] = "0123456789abcdef"[value & 0xf];
        value >>= 4;
    } while (value != 0);
    buffer[--length] = 'x';
    buffer[--length] = '0';
    put(fd, buffer + length, sizeof(buffer) - length);
}

static void put_frame(int fd, uintptr_t address) {
    address &= CODE_MASK;
    put_text(fd, "frame ");
    for (uint32_t i = 0; i < image_count; i++) {
        if (address >= images[i].start && address < images[i].end) {
            put_text(fd, images[i].name);
            put_text(fd, " ");
            put_hex(fd, address - images[i].start);
            put_text(fd, "\n");
            return;
        }
    }
    put_text(fd, "? ");
    put_hex(fd, address);
    put_text(fd, "\n");
}

void mumcord_trap_write(int fd, uintptr_t pc, uintptr_t fp, uintptr_t stack_low, uintptr_t stack_high) {
    put_text(fd, "SIGTRAP\n");
    put_frame(fd, pc);
    /* A frame record is two words: the caller's frame pointer, then the return address. Every
     * record is checked before it is read, so a broken stack ends the walk instead of faulting
     * inside the handler. */
    for (int frames = 1; frames < MAX_FRAMES; frames++) {
        if (fp == 0 || fp % sizeof(uintptr_t) != 0 || fp < stack_low || fp + 2 * sizeof(uintptr_t) > stack_high) {
            return;
        }
        const uintptr_t *record = (const uintptr_t *)fp;
        uintptr_t caller = record[0];
        uintptr_t return_address = record[1];
        if (return_address == 0) return;
        put_frame(fd, return_address);
        if (caller <= fp) return;
        fp = caller;
    }
}

static void on_trap(int signal, siginfo_t *info, void *context) {
    (void)info;
    /* The system ignores SA_RESETHAND for SIGTRAP (sigaction(2)): the default action is restored
     * here, or the trap instruction would run this handler again after it returns. */
    struct sigaction fallback;
    memset(&fallback, 0, sizeof(fallback));
    fallback.sa_handler = SIG_DFL;
    sigemptyset(&fallback.sa_mask);
    sigaction(signal, &fallback, NULL);
    int fd = open(record_path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd >= 0) {
        const ucontext_t *ucontext = (const ucontext_t *)context;
        uintptr_t pc = 0;
        uintptr_t fp = 0;
        if (ucontext != NULL && ucontext->uc_mcontext != NULL) {
#if defined(__arm64__)
            pc = (uintptr_t)arm_thread_state64_get_pc(ucontext->uc_mcontext->__ss);
            fp = (uintptr_t)arm_thread_state64_get_fp(ucontext->uc_mcontext->__ss);
#elif defined(__x86_64__)
            pc = (uintptr_t)ucontext->uc_mcontext->__ss.__rip;
            fp = (uintptr_t)ucontext->uc_mcontext->__ss.__rbp;
#endif
        }
        pthread_t self = pthread_self();
        uintptr_t high = (uintptr_t)pthread_get_stackaddr_np(self);
        uintptr_t low = high - pthread_get_stacksize_np(self);
        mumcord_trap_write(fd, pc, fp, low, high);
        close(fd);
    }
    /* With the default action back, raising again ends the app as before, so the system still
     * sees the crash. */
    raise(signal);
}

int mumcord_trap_install(const char *path) {
    if (strlcpy(record_path, path, sizeof(record_path)) >= sizeof(record_path)) {
        record_path[0] = '\0';
        return -1;
    }
    /* Images loaded later (rare after the start) are written as plain addresses. */
    uint32_t count = _dyld_image_count();
    image_count = 0;
    for (uint32_t i = 0; i < count && image_count < MAX_IMAGES; i++) {
        const struct mach_header *header = _dyld_get_image_header(i);
        const char *name = _dyld_get_image_name(i);
        if (header == NULL || name == NULL || header->magic != MH_MAGIC_64) continue;
        note_image(&images[image_count], (const struct mach_header_64 *)header, name);
        image_count++;
    }
    struct sigaction action;
    memset(&action, 0, sizeof(action));
    action.sa_sigaction = on_trap;
    action.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigemptyset(&action.sa_mask);
    return sigaction(SIGTRAP, &action, NULL) == 0 ? 0 : -1;
}

void mumcord_abort_default(void) {
    signal(SIGABRT, SIG_DFL);
}

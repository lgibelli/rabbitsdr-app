// The same as rtl_usb.c for Linux and Windows, on libusb-1.0.
//
// libusb calls back on whichever thread happens to be waiting for it, which may be one that is just tuning. So its callback
// only notes that a block is back, and the reader's own thread delivers the blocks, in the order in which it asked for them.
#ifdef RABBITSDR_LIBUSB
#include "libusb_common.h"
#include "rtl_usb.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

enum { BLOCKS = 12, SAMPLES = 0x81 };       // SAMPLES: where they come from

typedef struct {
    struct libusb_transfer *transfer;
    bool asked;                             // libusb has it, or its result hasn't been looked at yet
    atomic_int back;
} rtl_block;

struct rtl_usb {
    libusb_context *usb;
    libusb_device_handle *device;
    bool claimed;
    pthread_mutex_t gate;                   // one start or stop at a time
    pthread_t thread;
    bool running, lost;                     // lost: a block never came back
    atomic_bool stopping;
    int length;
    rtl_block blocks[BLOCKS];
    uint8_t *pieces; int kept;              // short transfers, until they make a whole block
    rtl_usb_block deliver;
    void *context;
};

/// In a reader's own thread, what it reads from.
static _Thread_local rtl_usb *reading;

rtl_usb *rtl_usb_open(int *busy) {
    *busy = 0;
    rtl_usb *u = calloc(1, sizeof *u);
    if (!u) return NULL;
    pthread_mutex_init(&u->gate, NULL);
    if (libusb_init(&u->usb) != 0) u->usb = NULL;
    libusb_device *d = u->usb ? first(u->usb, is_rtl) : NULL;
    int r = LIBUSB_ERROR_NO_DEVICE;
    if (d) {
        r = libusb_open(d, &u->device);
        if (r != 0) u->device = NULL;
        libusb_unref_device(d);
    }
    if (r == 0) {
        // Linux takes it for a television receiver and has a driver for that, which steps aside for as long as we have it.
        libusb_set_auto_detach_kernel_driver(u->device, 1);
        int now = 0;
        if (libusb_get_configuration(u->device, &now) != 0 || now != 1) libusb_set_configuration(u->device, 1);
        r = libusb_claim_interface(u->device, 0);       // it carries the samples. The second one is for a remote control
        u->claimed = r == 0;
    }
    if (r == 0) return u;
    if (r == LIBUSB_ERROR_BUSY || r == LIBUSB_ERROR_ACCESS) *busy = 1;
    if (is_refusal(r)) *busy = 2;
    rtl_usb_close(u);
    return NULL;
}

void rtl_usb_close(rtl_usb *u) {
    if (!u) return;
    rtl_usb_stop(u);
    if (u->claimed) libusb_release_interface(u->device, 0);         // this is where Linux's own driver gets it back
    if (u->device) libusb_close(u->device);
    if (u->lost) return;                                            // the blocks are part of it
    if (u->usb) libusb_exit(u->usb);
    pthread_mutex_destroy(&u->gate);
    free(u);
}

static int control(rtl_usb *u, uint8_t type, uint16_t value, uint16_t index, uint8_t *data, uint16_t length) {
    for (int attempt = 0;; attempt++) {
        int r = libusb_control_transfer(u->device, type, 0, value, index, data, length, 300);
        if (r >= 0) return r;
        if (r != LIBUSB_ERROR_PIPE || attempt == 5) return -1;
        rest(5 * (attempt + 1));            // it's still busy with the last one
    }
}
int rtl_usb_write(rtl_usb *u, uint16_t value, uint16_t index, const uint8_t *data, uint16_t length) { return control(u, 0x40, value, index, (uint8_t *)data, length); }
int rtl_usb_read(rtl_usb *u, uint16_t value, uint16_t index, uint8_t *data, uint16_t length) { return control(u, 0xC0, value, index, data, length); }

static void LIBUSB_CALL arrived(struct libusb_transfer *t) { atomic_store(&((rtl_block *)t->user_data)->back, 1); }

static bool ask(rtl_block *b) {
    atomic_store(&b->back, 0);
    b->asked = libusb_submit_transfer(b->transfer) == 0;
    return b->asked;
}
static bool ask_all(rtl_usb *u) {
    for (int k = 0; k < BLOCKS; k++) if (!ask(&u->blocks[k])) return false;
    return true;
}

/// Lets libusb work for a moment, or until `done`.
static void work(rtl_usb *u, atomic_int *done) {
    struct timeval limit = { 0, 100000 };
    if (libusb_handle_events_timeout_completed(u->usb, &limit, (int *)done) != 0) rest(10);
}

/// Calls all blocks back. Only when the last one is here may their memory go. False if one doesn't come for two seconds.
static bool collect(rtl_usb *u) {
    long long end = milliseconds() + 2000;
    for (int before = BLOCKS + 1;;) {
        int away = 0;
        for (rtl_block *b = u->blocks; b < u->blocks + BLOCKS; b++) {
            if (b->asked && atomic_load(&b->back)) b->asked = false;
            if (b->asked) { libusb_cancel_transfer(b->transfer); away++; }
        }
        if (away == 0) return true;
        if (away < before) { before = away; end = milliseconds() + 2000; }
        if (milliseconds() > end) { u->lost = true; return false; }
        work(u, NULL);
    }
}

/// Blocks are always whole. After a short transfer the rest comes with the next ones.
static void pass(rtl_usb *u, const uint8_t *bytes, int count) {
    if (u->kept == 0 && count == u->length) { u->deliver(bytes, count, u->context); return; }
    while (count > 0 && !atomic_load(&u->stopping)) {
        int n = count < u->length - u->kept ? count : u->length - u->kept;
        memcpy(u->pieces + u->kept, bytes, (size_t)n);
        u->kept += n; bytes += n; count -= n;
        if (u->kept == u->length) { u->kept = 0; u->deliver(u->pieces, u->length, u->context); }
    }
}

static void *run(void *context) {
    rtl_usb *u = context;
    reading = u;
#ifdef _WIN32
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST);
#endif
    bool goes_on = ask_all(u);
    int next = 0, failures = 0;
    while (goes_on && !atomic_load(&u->stopping)) {
        rtl_block *b = &u->blocks[next];
        if (!atomic_load(&b->back)) { work(u, &b->back); continue; }
        struct libusb_transfer *t = b->transfer;
        if (t->status == LIBUSB_TRANSFER_COMPLETED || t->status == LIBUSB_TRANSFER_TIMED_OUT) {
            if (t->actual_length > 0) failures = 0;
            pass(u, t->buffer, t->actual_length);
            b->asked = false;
            goes_on = !atomic_load(&u->stopping) && ask(b);
            next = (next + 1) % BLOCKS;
        } else {
            // Something went wrong on the way, so it starts afresh. If the receiver is gone, whoever waits for samples notices that none come.
            goes_on = t->status != LIBUSB_TRANSFER_NO_DEVICE && ++failures < 5 && collect(u) && libusb_clear_halt(u->device, SAMPLES) == 0 && ask_all(u);
            next = 0; u->kept = 0;
        }
    }
    collect(u);
    reading = NULL;
    return NULL;
}

/// With the gate closed, and not in the reader's thread.
static void finish(rtl_usb *u) {
    pthread_join(u->thread, NULL);
    u->running = false;
}
/// A block that never came back may still be written to, so its memory is given up rather than used again.
static void clear(rtl_usb *u) {
    if (u->lost) return;
    for (rtl_block *b = u->blocks; b < u->blocks + BLOCKS; b++) {
        if (b->transfer) { free(b->transfer->buffer); libusb_free_transfer(b->transfer); }
        b->transfer = NULL;
    }
    free(u->pieces);
    u->pieces = NULL;
}

int rtl_usb_start(rtl_usb *u, int length, rtl_usb_block block, void *context) {
    if (reading == u) return -1;
    pthread_mutex_lock(&u->gate);
    if (u->running && atomic_load(&u->stopping)) { finish(u); clear(u); }     // stopped from inside the callback
    bool good = !u->running && !u->lost;
    if (good) {
        u->length = length; u->deliver = block; u->context = context; u->kept = 0;
        atomic_store(&u->stopping, false);
        good = (u->pieces = malloc((size_t)length)) != NULL;
        for (rtl_block *b = u->blocks; b < u->blocks + BLOCKS; b++) {
            uint8_t *bytes = malloc((size_t)length);
            b->asked = false;
            b->transfer = bytes ? libusb_alloc_transfer(0) : NULL;
            if (!b->transfer) { free(bytes); good = false; continue; }
            libusb_fill_bulk_transfer(b->transfer, u->device, SAMPLES, bytes, length, arrived, b, 0);
        }
        libusb_clear_halt(u->device, SAMPLES);
        good = good && pthread_create(&u->thread, NULL, run, u) == 0;
        u->running = good;
        if (!good) clear(u);
    }
    pthread_mutex_unlock(&u->gate);
    return good ? 0 : -1;
}

void rtl_usb_stop(rtl_usb *u) {
    if (reading == u) { atomic_store(&u->stopping, true); return; }          // it can't wait for itself, so the next stop, start or close does
    pthread_mutex_lock(&u->gate);
    if (u->running) { atomic_store(&u->stopping, true); finish(u); clear(u); }
    pthread_mutex_unlock(&u->gate);
}
#endif

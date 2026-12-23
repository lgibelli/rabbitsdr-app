// See fake_libusb.h. It keeps to what real libusb promises and no more: callbacks run one at a time, on whichever thread
// handles events, also the one that waits for a control transfer. It never moves a transfer that wasn't asked for, and it
// notes what real libusb would punish with a crash or with memory that somebody else writes to.
#ifdef RABBITSDR_FAKE_USB
#include "../../../USB/libusb_common.h"
#include "fake_libusb.h"
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { KINDS = 2, TROUBLES = 256 };

/// The receivers themselves.
static struct receiver {
    bool here, taken, system, flowing, halted, swallows;
    int generation;                     // one more each time it's plugged in or out
    int refusal;
    libusb_device_handle *claimed;
    uint32_t word;                      // the samples count upwards, in numbers of 32 bits
    long long due;
    struct { fake_trouble kind; int bytes; } troubles[TROUBLES];
    int first, count;
    int failures, failure;
    // RTL-SDR
    uint8_t demodulator[16][256], tuner[32], pointer;
    uint16_t fill;
    // Airspy HF+
    bool on; int alternate; uint32_t khz;
} receivers[KINDS];

struct libusb_context { libusb_context *next; bool busy; libusb_hotplug_callback_fn plugged; int news; int events[KINDS]; };
struct libusb_device { libusb_context *usb; int refs, generation; fake_kind kind; };
struct libusb_device_handle { libusb_device *device; bool gives_back, detached; };

/// A transfer with what libusb keeps in front of it.
typedef struct transfer { struct transfer *next; bool flying, cancelled; struct libusb_transfer t; } transfer;
#define BEHIND(x) ((transfer *)(void *)((char *)(x) - offsetof(transfer, t)))

static pthread_mutex_t world = PTHREAD_MUTEX_INITIALIZER;       // for everything here, but open while a callback runs
static libusb_context *contexts;
static transfer *flying;                                        // in the order in which they were asked for
static int pace, alive, strangers;
static bool announces = true;
static const char *misuse;
static _Thread_local bool in_callback, in_control;

#define LOCK pthread_mutex_lock(&world)
#define UNLOCK pthread_mutex_unlock(&world)
static void nap(void) {
#ifdef _WIN32
    Sleep(1);
#else
    usleep(100);
#endif
}
static void wrong(const char *what) { if (!misuse) misuse = what; }

// MARK: For the tests

static void change(fake_kind k, bool here) {
    struct receiver *r = &receivers[k];
    if (r->here == here) return;
    r->here = here; r->generation++;
    r->claimed = NULL; r->flowing = r->halted = r->on = false;
    for (libusb_context *c = contexts; c; c = c->next) if (c->plugged) { c->news |= 1 << k; c->events[k] = here ? LIBUSB_HOTPLUG_EVENT_DEVICE_ARRIVED : LIBUSB_HOTPLUG_EVENT_DEVICE_LEFT; }
}
void fake_reset(void) {
    LOCK;
    for (int k = 0; k < KINDS; k++) { change(k, false); int g = receivers[k].generation; memset(&receivers[k], 0, sizeof receivers[k]); receivers[k].generation = g; }
    pace = strangers = 0; misuse = NULL;
    UNLOCK;
}
void fake_plug(fake_kind k) { LOCK; change(k, true); UNLOCK; }
void fake_unplug(fake_kind k) { LOCK; change(k, false); UNLOCK; }
void fake_announces(int yes) { LOCK; announces = yes; UNLOCK; }
void fake_take(fake_kind k, int taken) { LOCK; receivers[k].taken = taken; UNLOCK; }
void fake_refuse(fake_kind k, int error) { LOCK; receivers[k].refusal = error; UNLOCK; }
void fake_give_to_system(fake_kind k) { LOCK; receivers[k].system = true; UNLOCK; }
int fake_system_has(fake_kind k) { LOCK; int r = receivers[k].system; UNLOCK; return r; }
void fake_pace(int milliseconds) { LOCK; pace = milliseconds; UNLOCK; }
void fake_next(fake_kind k, fake_trouble kind, int bytes) {
    LOCK;
    struct receiver *r = &receivers[k];
    if (r->count < TROUBLES) { int n = (r->first + r->count++) % TROUBLES; r->troubles[n].kind = kind; r->troubles[n].bytes = bytes; }
    UNLOCK;
}
void fake_swallow(fake_kind k, int yes) { LOCK; receivers[k].swallows = yes; UNLOCK; }
void fake_control_fails(fake_kind k, int times, int error) { LOCK; receivers[k].failures = times; receivers[k].failure = error; UNLOCK; }
double fake_oscillator(void) {
    LOCK;
    const uint8_t *t = receivers[FAKE_RTL].tuner;
    double whole = 13 + (t[0x14] & 63) * 4 + (t[0x14] >> 6), part = (t[0x15] | t[0x16] << 8) / 65536.0;
    double hz = t[0x12] & 0x08 ? 0 : 2 * 28.8e6 * (whole + part) / (2 << (t[0x10] >> 5));
    UNLOCK;
    return hz;
}
double fake_rate(void) {
    LOCK;
    const uint8_t *d = &receivers[FAKE_RTL].demodulator[1][0x9f];
    double ratio = (double)((uint32_t)d[0] << 24 | d[1] << 16 | d[2] << 8 | d[3]);
    UNLOCK;
    return ratio > 0 ? 28.8e6 * (1 << 22) / ratio : 0;
}
uint32_t fake_airspy_khz(void) { LOCK; uint32_t r = receivers[FAKE_AIRSPY].khz; UNLOCK; return r; }
int fake_alive(void) { LOCK; int r = alive; UNLOCK; return r; }
const char *fake_misuse(void) { LOCK; const char *r = misuse; UNLOCK; return r; }
int fake_strangers(void) { LOCK; int r = strangers; UNLOCK; return r; }

// MARK: Contexts, devices, handles

int LIBUSB_CALL libusb_init(libusb_context **usb) {
    libusb_context *c = calloc(1, sizeof *c);
    LOCK; c->next = contexts; contexts = c; alive++; UNLOCK;
    *usb = c;
    return 0;
}
void LIBUSB_CALL libusb_exit(libusb_context *usb) {
    LOCK;
    for (transfer *x = flying; x; x = x->next) if (x->t.dev_handle && x->t.dev_handle->device->usb == usb) wrong("libusb_exit with a transfer on its way");
    for (libusb_context **c = &contexts; *c; c = &(*c)->next) if (*c == usb) { *c = usb->next; break; }
    alive--;
    UNLOCK;
    free(usb);
}
int LIBUSB_CALL libusb_has_capability(uint32_t what) { LOCK; int r = what == LIBUSB_CAP_HAS_HOTPLUG ? announces : what == LIBUSB_CAP_HAS_CAPABILITY; UNLOCK; return r; }

static bool gone(const libusb_device *d) { return receivers[d->kind].generation != d->generation; }

ssize_t LIBUSB_CALL libusb_get_device_list(libusb_context *usb, libusb_device ***list) {
    libusb_device **all = calloc(KINDS + 1, sizeof *all);
    ssize_t n = 0;
    LOCK;
    for (int k = 0; k < KINDS; k++) {
        if (!receivers[k].here) continue;
        libusb_device *d = calloc(1, sizeof *d);
        d->usb = usb; d->refs = 1; d->kind = k; d->generation = receivers[k].generation;
        alive++;
        all[n++] = d;
    }
    UNLOCK;
    *list = all;
    return n;
}
libusb_device *LIBUSB_CALL libusb_ref_device(libusb_device *d) { LOCK; d->refs++; UNLOCK; return d; }
void LIBUSB_CALL libusb_unref_device(libusb_device *d) {
    LOCK;
    bool last = --d->refs == 0;
    if (last) alive--;
    UNLOCK;
    if (last) free(d);
}
void LIBUSB_CALL libusb_free_device_list(libusb_device **list, int unref) {
    if (unref) for (libusb_device **d = list; *d; d++) libusb_unref_device(*d);
    free(list);
}
int LIBUSB_CALL libusb_get_device_descriptor(libusb_device *d, struct libusb_device_descriptor *out) {
    memset(out, 0, sizeof *out);
    out->bLength = 18; out->bDescriptorType = 1; out->iSerialNumber = 3; out->bNumConfigurations = 1;
    out->idVendor = d->kind == FAKE_RTL ? 0x0BDA : 0x03EB;
    out->idProduct = d->kind == FAKE_RTL ? 0x2838 : 0x800C;
    return 0;
}
int LIBUSB_CALL libusb_open(libusb_device *d, libusb_device_handle **out) {
    LOCK;
    int r = gone(d) ? LIBUSB_ERROR_NO_DEVICE : receivers[d->kind].refusal;
    if (r == 0) { *out = calloc(1, sizeof **out); (*out)->device = d; d->refs++; alive++; }
    UNLOCK;
    return r;
}
int LIBUSB_CALL libusb_release_interface(libusb_device_handle *h, int number) {
    LOCK;
    struct receiver *r = &receivers[h->device->kind];
    int result = gone(h->device) ? LIBUSB_ERROR_NO_DEVICE : r->claimed != h || number != 0 ? LIBUSB_ERROR_NOT_FOUND : 0;
    if (result == 0) { r->claimed = NULL; r->flowing = r->on = false; if (h->detached && h->gives_back) r->system = true; h->detached = false; }
    UNLOCK;
    return result;
}
void LIBUSB_CALL libusb_close(libusb_device_handle *h) {
    LOCK;
    struct receiver *r = &receivers[h->device->kind];
    if (r->claimed == h) r->claimed = NULL;
    for (transfer *x = flying; x; x = x->next) if (x->t.dev_handle == h) { if (!r->swallows) wrong("libusb_close with a transfer on its way"); x->t.dev_handle = NULL; }
    alive--;
    UNLOCK;
    libusb_unref_device(h->device);
    free(h);
}
int LIBUSB_CALL libusb_set_auto_detach_kernel_driver(libusb_device_handle *h, int yes) { LOCK; h->gives_back = yes; UNLOCK; return 0; }
int LIBUSB_CALL libusb_get_configuration(libusb_device_handle *h, int *now) { LOCK; int r = gone(h->device) ? LIBUSB_ERROR_NO_DEVICE : 0; UNLOCK; *now = 1; return r; }
int LIBUSB_CALL libusb_set_configuration(libusb_device_handle *h, int number) {
    LOCK;
    struct receiver *r = &receivers[h->device->kind];
    int result = gone(h->device) ? LIBUSB_ERROR_NO_DEVICE : number != 1 ? LIBUSB_ERROR_NOT_FOUND : r->taken || r->claimed ? LIBUSB_ERROR_BUSY : 0;
    UNLOCK;
    return result;
}
int LIBUSB_CALL libusb_claim_interface(libusb_device_handle *h, int number) {
    LOCK;
    struct receiver *r = &receivers[h->device->kind];
    int result = gone(h->device) ? LIBUSB_ERROR_NO_DEVICE : number != 0 ? LIBUSB_ERROR_NOT_FOUND
        : r->taken || (r->claimed && r->claimed != h) || (r->system && !h->gives_back) ? LIBUSB_ERROR_BUSY : 0;
    if (result == 0) { r->claimed = h; h->detached |= r->system; r->system = false; }
    UNLOCK;
    return result;
}
int LIBUSB_CALL libusb_set_interface_alt_setting(libusb_device_handle *h, int number, int alternate) {
    LOCK;
    struct receiver *r = &receivers[h->device->kind];
    int result = gone(h->device) ? LIBUSB_ERROR_NO_DEVICE : r->claimed != h || number != 0 ? LIBUSB_ERROR_NOT_FOUND : 0;
    if (result == 0) r->alternate = alternate;
    UNLOCK;
    return result;
}
int LIBUSB_CALL libusb_clear_halt(libusb_device_handle *h, unsigned char endpoint) {
    LOCK;
    struct receiver *r = &receivers[h->device->kind];
    for (transfer *x = flying; x; x = x->next) if (x->t.dev_handle == h) wrong("libusb_clear_halt with a transfer on its way");
    int result = gone(h->device) ? LIBUSB_ERROR_NO_DEVICE : r->claimed != h || endpoint != 0x81 ? LIBUSB_ERROR_NOT_FOUND : 0;
    if (result == 0) r->halted = false;
    UNLOCK;
    return result;
}

// MARK: Transfers with samples

struct libusb_transfer *LIBUSB_CALL libusb_alloc_transfer(int packets) {
    (void)packets;
    transfer *x = calloc(1, sizeof *x);
    LOCK; alive++; UNLOCK;
    return &x->t;
}
void LIBUSB_CALL libusb_free_transfer(struct libusb_transfer *t) {
    if (!t) return;
    LOCK;
    if (BEHIND(t)->flying) wrong("libusb_free_transfer on its way");
    alive--;
    UNLOCK;
    free(BEHIND(t));
}
int LIBUSB_CALL libusb_submit_transfer(struct libusb_transfer *t) {
    transfer *x = BEHIND(t);
    LOCK;
    struct receiver *r = &receivers[t->dev_handle->device->kind];
    int result = x->flying ? LIBUSB_ERROR_BUSY : gone(t->dev_handle->device) ? LIBUSB_ERROR_NO_DEVICE : r->claimed != t->dev_handle || t->endpoint != 0x81 ? LIBUSB_ERROR_NOT_FOUND : 0;
    if (x->flying) wrong("libusb_submit_transfer on its way");
    if (result == 0) {
        x->flying = true; x->cancelled = false; x->next = NULL;
        transfer **end = &flying;
        while (*end) end = &(*end)->next;
        *end = x;
    }
    UNLOCK;
    return result;
}
int LIBUSB_CALL libusb_cancel_transfer(struct libusb_transfer *t) {
    transfer *x = BEHIND(t);
    LOCK;
    int result = !x->flying || x->cancelled ? LIBUSB_ERROR_NOT_FOUND : 0;
    if (result == 0) x->cancelled = true;
    UNLOCK;
    return result;
}

static void fill(struct receiver *r, struct libusb_transfer *t, int bytes) {
    for (int k = 0; k + 3 < bytes; k += 4, r->word++) for (int i = 0; i < 4; i++) t->buffer[k + i] = (uint8_t)(r->word >> 8 * i);
    t->actual_length = bytes;
}

/// One transfer of this context that is over, taken off the list, or NULL.
static transfer *over(libusb_context *usb) {
    bool waiting[KINDS] = { false };
    for (transfer **p = &flying; *p; p = &(*p)->next) {
        transfer *x = *p;
        libusb_device_handle *h = x->t.dev_handle;
        if (!h || h->device->usb != usb) continue;
        fake_kind k = h->device->kind;
        struct receiver *r = &receivers[k];
        struct libusb_transfer *t = &x->t;
        t->actual_length = 0;
        if (r->swallows) continue;
        if (x->cancelled) t->status = LIBUSB_TRANSFER_CANCELLED;
        else if (gone(h->device)) t->status = LIBUSB_TRANSFER_NO_DEVICE;
        else if (r->halted) t->status = LIBUSB_TRANSFER_STALL;
        else {
            // Only the first one gets samples, when it's time.
            bool turn = !waiting[k];
            waiting[k] = true;
            if (!turn || !(k == FAKE_RTL ? r->flowing : r->on && r->alternate == 1) || milliseconds() < r->due) continue;
            r->due = milliseconds() + pace;
            t->status = LIBUSB_TRANSFER_COMPLETED;
            if (r->count == 0) fill(r, t, t->length);
            else {
                int bytes = r->troubles[r->first].bytes;
                fake_trouble trouble = r->troubles[r->first].kind;
                r->first = (r->first + 1) % TROUBLES; r->count--;
                switch (trouble) {
                case FAKE_SHORT: fill(r, t, bytes); break;
                case FAKE_TIMEOUT: fill(r, t, bytes); t->status = LIBUSB_TRANSFER_TIMED_OUT; break;
                case FAKE_STALL: r->halted = true; t->status = LIBUSB_TRANSFER_STALL; break;
                case FAKE_ERROR: r->word += (uint32_t)t->length / 4; t->status = LIBUSB_TRANSFER_ERROR; break;
                case FAKE_CANCELLED: r->word += (uint32_t)t->length / 4; t->status = LIBUSB_TRANSFER_CANCELLED; break;
                case FAKE_GONE: change(k, false); t->status = LIBUSB_TRANSFER_ERROR; break;       // the first one often fails for another reason
                }
            }
        }
        *p = x->next;
        x->flying = false;
        return x;
    }
    return NULL;
}

int LIBUSB_CALL libusb_handle_events_timeout_completed(libusb_context *usb, struct timeval *limit, int *done) {
    LOCK;
    if (in_callback) { wrong("events handled in a callback"); UNLOCK; return LIBUSB_ERROR_BUSY; }
    for (long long end = milliseconds() + limit->tv_sec * 1000LL + limit->tv_usec / 1000;;) {
        if (!usb->busy) {
            if (done && *done) break;
            transfer *x = NULL;
            int k = -1, event = 0;
            if (usb->news) { k = usb->news & 1 ? 0 : 1; usb->news &= ~(1 << k); event = usb->events[k]; } else x = over(usb);
            if (x || k >= 0) {
                usb->busy = in_callback = true;
                if (x && in_control) strangers++;
                UNLOCK;
                if (x) x->t.callback(&x->t);        // it may be gone after this
                else {
                    libusb_device d = { usb, 1, 0, (fake_kind)k };
                    usb->plugged(usb, &d, (libusb_hotplug_event)event, NULL);
                }
                LOCK;
                usb->busy = in_callback = false;
                break;
            }
        }
        if (milliseconds() >= end) break;
        UNLOCK; nap(); LOCK;
    }
    UNLOCK;
    return 0;
}
int LIBUSB_CALL libusb_hotplug_register_callback(libusb_context *usb, int events, int flags, int vendor, int product, int class, libusb_hotplug_callback_fn call, void *context,
                                                 libusb_hotplug_callback_handle *handle) {
    (void)events; (void)flags; (void)vendor; (void)product; (void)class; (void)context; (void)handle;
    LOCK; usb->plugged = call; UNLOCK;
    return 0;
}

// MARK: Control transfers

static uint8_t mirrored(uint8_t b) { uint8_t r = 0; for (int i = 0; i < 8; i++) r |= (uint8_t)((b >> i & 1) << (7 - i)); return r; }

/// The two chips of an RTL-SDR, as far as Core/RTLSDR.swift talks to them.
static int rtl(struct receiver *r, bool reads, uint16_t value, uint16_t index, uint8_t *data, int length) {
    int block = index & 0xFF0F;
    if (!reads != ((index & 0x10) != 0)) return LIBUSB_ERROR_PIPE;
    if (reads) memset(data, 0, (size_t)length);
    if (block == 0x600) {
        // The tuner, which can only be reached while the demodulator lets the bus through.
        if (value != 0x34 || (r->demodulator[1][1] & 8) == 0) return LIBUSB_ERROR_PIPE;
        if (!reads) {
            r->pointer = data[0];
            for (int k = 1; k < length; k++) r->tuner[(data[0] + k - 1) % 32] = data[k];
            return length;
        }
        uint8_t says[5] = { 0x96, 0, 0, 0, 0 };
        bool oscillates = r->tuner[0x14] != 0 || r->tuner[0x15] != 0 || r->tuner[0x16] != 0;
        if (oscillates) says[2] = 0x40;                 // locked
        says[4] = 2 << 4 | 7;                           // the divider fits, and what the filter measured
        for (int k = 0; k < length && r->pointer + k < 5; k++) data[k] = mirrored(says[r->pointer + k]);
        return length;
    }
    if (block < 0x10) {                                 // a page of the demodulator
        if (!reads) for (int k = 0; k < length; k++) r->demodulator[block][((value >> 8) + k) % 256] = data[k];
        return length;
    }
    if (block == 0x100 && value == 0x2148 && !reads && length == 2) { r->flowing = data[0] == 0 && data[1] == 0; }
    return block == 0x100 || block == 0x200 ? length : LIBUSB_ERROR_PIPE;
}

static int airspy(struct receiver *r, bool reads, uint8_t request, uint16_t value, uint16_t index, uint8_t *data, int length) {
    static const uint32_t rates[] = { 912000, 768000, 456000, 384000 };
    (void)reads;
    switch (request) {
    case 1: r->on = value; return 0;
    case 2: r->khz = (uint32_t)data[0] << 24 | (uint32_t)data[1] << 16 | (uint32_t)data[2] << 8 | data[3]; return length;
    case 3: { uint32_t n = 4; memcpy(data, index == 0 ? &n : rates, (size_t)length); return length; }
    case 5: memset(data, 0xFF, (size_t)length); return length;
    case 14: memset(data, 0, (size_t)length); return length;
    case 15: data[0] = 0; return 1;
    default: return length;
    }
}

int LIBUSB_CALL libusb_control_transfer(libusb_device_handle *h, uint8_t type, uint8_t request, uint16_t value, uint16_t index, unsigned char *data, uint16_t length, unsigned int timeout) {
    (void)timeout;
    LOCK;
    if (in_callback) { wrong("control transfer in a callback"); UNLOCK; return LIBUSB_ERROR_BUSY; }
    UNLOCK;
    // It waits by handling events, so other transfers may report back on this thread.
    in_control = true;
    struct timeval none = { 0, 0 };
    for (int k = 0; k < 2; k++) libusb_handle_events_timeout_completed(h->device->usb, &none, NULL);
    in_control = false;
    LOCK;
    struct receiver *r = &receivers[h->device->kind];
    bool reads = (type & 0x80) != 0;
    int result;
    if (gone(h->device)) result = LIBUSB_ERROR_NO_DEVICE;
    else if (r->failures > 0) { r->failures--; result = r->failure; }
    else result = h->device->kind == FAKE_RTL ? rtl(r, reads, value, index, data, length) : airspy(r, reads, request, value, index, data, length);
    UNLOCK;
    return result;
}
int LIBUSB_CALL libusb_get_string_descriptor_ascii(libusb_device_handle *h, uint8_t index, unsigned char *out, int length) {
    (void)index;
    LOCK; int r = gone(h->device) ? LIBUSB_ERROR_NO_DEVICE : 0; UNLOCK;
    return r ? r : snprintf((char *)out, (size_t)length, "AIRSPYHF SN:0123456789ABCDEF");
}
#endif

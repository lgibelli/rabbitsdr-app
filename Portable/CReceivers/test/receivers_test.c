// Tries the receivers' code for Linux and Windows on a libusb without hardware. scripts/test-receivers.sh runs it.
#include "../../../USB/libusb_common.h"
#include "../../../USB/receivers.h"
#include "../../../USB/rtl_usb.h"
#include "../../../Vendor/airspyhf/include/airspyhf.h"
#include "fake_libusb.h"
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int airspy_is_plugged_in(void);

static atomic_int wrong;
static const char *test = "";
#define CHECK(x, ...) do { if (!(x)) { atomic_fetch_add(&wrong, 1); printf("  %s:%d in %s: %s", __FILE__, __LINE__, test, #x); printf(" " __VA_ARGS__); printf("\n"); } } while (0)

enum { LENGTH = 46080 };                    // 10 ms of the RTL-SDR, as the app asks for them

// MARK: Somebody who counts the samples

typedef struct {
    atomic_int blocks, gaps, sizes, strangers;
    atomic_int stop_after, slow;            // stops from inside the callback; takes so many ms for each block
    atomic_bool over;                       // nothing may come any more
    atomic_int late;
    _Atomic uint32_t next;
    pthread_t thread; bool known, restarts;
    rtl_usb *u;
} counter;

static void count(const uint8_t *bytes, int n, counter *c) {
    if (atomic_load(&c->over)) atomic_fetch_add(&c->late, 1);
    uint32_t expected = atomic_load(&c->next);
    for (int k = 0; k < n; k += 4) {
        uint32_t w = (uint32_t)bytes[k] | (uint32_t)bytes[k + 1] << 8 | (uint32_t)bytes[k + 2] << 16 | (uint32_t)bytes[k + 3] << 24;
        if (w != expected) atomic_fetch_add(&c->gaps, 1);
        expected = w + 1;
    }
    atomic_store(&c->next, expected);
    atomic_fetch_add(&c->blocks, 1);
}
static void heard(const uint8_t *bytes, int n, void *context) {
    counter *c = context;
    if (n != LENGTH) atomic_fetch_add(&c->sizes, 1);
    if (!c->known || c->restarts) { c->thread = pthread_self(); c->known = true; }
    if (!pthread_equal(c->thread, pthread_self())) atomic_fetch_add(&c->strangers, 1);
    count(bytes, n, c);
    if (atomic_load(&c->slow)) rest(atomic_load(&c->slow));
    if (atomic_load(&c->blocks) == atomic_load(&c->stop_after)) rtl_usb_stop(c->u);
}
static bool reaches(atomic_int *n, int wanted, int ms) {
    for (long long end = milliseconds() + ms; milliseconds() < end; rest(1)) if (atomic_load(n) >= wanted) return true;
    return atomic_load(n) >= wanted;
}
static void sends(rtl_usb *u) { uint8_t none[2] = { 0, 0 }; CHECK(rtl_usb_write(u, 0x2148, 0x110, none, 2) == 2); }
static rtl_usb *opened(void) {
    int busy = -1;
    rtl_usb *u = rtl_usb_open(&busy);
    CHECK(u && busy == 0, "busy %d", busy);
    if (u) sends(u);
    return u;
}
static int before;
static void loses(int (*plugged)(void)) { for (int k = 0; k < 5000 && plugged(); k++) rest(1); CHECK(!plugged()); }
static void begin(const char *name) { test = name; fake_reset(); before = fake_alive(); }
static void end(void) {
    CHECK(!fake_misuse(), "%s", fake_misuse());
    CHECK(fake_alive() == before, "%d left", fake_alive() - before);
}

// MARK: RTL-SDR

static void test_order(void) {
    begin("order");
    fake_plug(FAKE_RTL);
    counter c = { 0 };
    rtl_usb *u = c.u = opened();
    CHECK(rtl_usb_start(u, LENGTH, heard, &c) == 0);
    CHECK(rtl_usb_start(u, LENGTH, heard, &c) == -1, "it already runs");
    // Somebody tunes meanwhile, and libusb reports back on that thread.
    uint8_t x[8];
    for (long long end = milliseconds() + 20000; milliseconds() < end && (atomic_load(&c.blocks) < 500 || fake_strangers() < 50);) CHECK(rtl_usb_read(u, 0x0120, 0x0a, x, 8) == 8);
    CHECK(atomic_load(&c.blocks) >= 500);
    rtl_usb_stop(u);
    atomic_store(&c.over, true);
    rest(20);
    CHECK(c.gaps == 0 && c.sizes == 0 && c.late == 0, "%d gaps, %d sizes, %d late", c.gaps, c.sizes, c.late);
    CHECK(c.strangers == 0, "%d blocks on another thread", c.strangers);
    CHECK(fake_strangers() > 0, "libusb never reported back on the thread that tunes, so this proves nothing");
    // And once more, with the same receiver.
    counter again = { .u = u };
    atomic_store(&again.next, atomic_load(&c.next));
    sends(u);
    CHECK(rtl_usb_start(u, LENGTH, heard, &again) == 0);
    CHECK(reaches(&again.blocks, 50, 5000));
    rtl_usb_close(u);
    CHECK(again.gaps <= 1, "%d", again.gaps);           // what was on its way when it stopped is gone
    end();
}

static void test_pieces(void) {
    begin("short and late transfers");
    fake_plug(FAKE_RTL);
    counter c = { 0 };
    rtl_usb *u = c.u = opened();
    int sizes[] = { 512, 0, 16384, 45568, 512, 1024, 0, 0, 30720 };
    for (int k = 0; k < 90; k++) fake_next(FAKE_RTL, k % 3 ? FAKE_SHORT : FAKE_TIMEOUT, sizes[k % 9]);
    CHECK(rtl_usb_start(u, LENGTH, heard, &c) == 0);
    CHECK(reaches(&c.blocks, 200, 10000));
    rtl_usb_close(u);
    CHECK(c.gaps == 0 && c.sizes == 0, "%d gaps, %d sizes", c.gaps, c.sizes);
    end();
}

static void test_trouble(void) {
    begin("stalls and errors");
    fake_plug(FAKE_RTL);
    counter c = { 0 };
    rtl_usb *u = c.u = opened();
    fake_trouble all[] = { FAKE_STALL, FAKE_ERROR, FAKE_CANCELLED };
    for (int k = 0; k < 12; k++) { for (int i = 0; i < 5; i++) fake_next(FAKE_RTL, FAKE_SHORT, 512); fake_next(FAKE_RTL, all[k % 3], 0); }
    CHECK(rtl_usb_start(u, LENGTH, heard, &c) == 0);
    CHECK(reaches(&c.blocks, 200, 10000), "%d blocks", c.blocks);
    CHECK(c.gaps <= 12 && c.sizes == 0, "%d gaps, %d sizes", c.gaps, c.sizes);
    rtl_usb_stop(u);
    // It gives up when nothing helps, and can be stopped and started then as well.
    for (int k = 0; k < 40; k++) fake_next(FAKE_RTL, FAKE_STALL, 0);
    CHECK(rtl_usb_start(u, LENGTH, heard, &c) == 0);
    rest(200);
    int then = atomic_load(&c.blocks);
    rest(100);
    CHECK(atomic_load(&c.blocks) == then);
    rtl_usb_close(u);
    end();
}

static void test_unplugged(void) {
    begin("unplugged");
    for (int k = 0; k < 40; k++) {
        fake_plug(FAKE_RTL);
        counter c = { 0 };
        rtl_usb *u = c.u = opened();
        CHECK(rtl_usb_start(u, LENGTH, heard, &c) == 0);
        CHECK(reaches(&c.blocks, k % 20, 5000));
        if (k % 2) fake_unplug(FAKE_RTL); else { fake_next(FAKE_RTL, FAKE_GONE, 0); loses(rtl_usb_is_plugged_in); }
        rest(k % 7);
        uint8_t x[8];
        if (k % 2) CHECK(rtl_usb_read(u, 0x0120, 0x0a, x, 8) == -1);
        long long since = milliseconds();
        rtl_usb_stop(u);
        CHECK(milliseconds() - since < 1000, "stopping took %lld ms", milliseconds() - since);
        CHECK(rtl_usb_is_plugged_in() == 0);
        int busy = -1;
        CHECK(rtl_usb_open(&busy) == NULL && busy == 0);
        // It's back before the old one is closed.
        fake_plug(FAKE_RTL);
        CHECK(rtl_usb_is_plugged_in() == 1);
        counter d = { 0 };
        rtl_usb *v = d.u = opened();
        CHECK(rtl_usb_start(v, LENGTH, heard, &d) == 0);
        rtl_usb_close(u);
        CHECK(reaches(&d.blocks, 5, 5000));
        rtl_usb_close(v);
        CHECK(d.gaps <= 1);
        fake_unplug(FAKE_RTL);
    }
    end();
}

static void test_stop_inside(void) {
    begin("stopped from inside");
    fake_plug(FAKE_RTL);
    rtl_usb *u = opened();
    for (int k = 1; k < 30; k++) {
        counter c = { .u = u };
        atomic_store(&c.stop_after, k);
        sends(u);
        CHECK(rtl_usb_start(u, LENGTH, heard, &c) == 0);
        CHECK(reaches(&c.blocks, k, 5000));
        if (k % 3 == 0) rtl_usb_stop(u);            // else the next start clears up
        if (k % 3 == 1) rest(5);
        if (k % 3) { counter d = { .u = u }; CHECK(rtl_usb_start(u, LENGTH, heard, &d) == 0); rtl_usb_stop(u); }
        CHECK(c.blocks == k, "%d instead of %d", c.blocks, k);
    }
    counter c = { .u = u };
    atomic_store(&c.stop_after, 3);
    CHECK(rtl_usb_start(u, LENGTH, heard, &c) == 0);
    CHECK(reaches(&c.blocks, 3, 5000));
    rtl_usb_close(u);
    end();
}

static atomic_bool storm;               // while others are at work
static void *stopper(void *u) { rtl_usb_stop(u); return NULL; }
static void test_stop_twice(void) {
    begin("stopped by several at once");
    fake_plug(FAKE_RTL);
    rtl_usb *u = opened();
    for (int k = 0; k < 100; k++) {
        counter c = { .u = u };
        atomic_store(&c.stop_after, 1 + k % 5);
        CHECK(rtl_usb_start(u, LENGTH, heard, &c) == 0);
        rest(k % 3);
        pthread_t t[3];
        for (int i = 0; i < 3; i++) pthread_create(&t[i], NULL, stopper, u);
        for (int i = 0; i < 3; i++) pthread_join(t[i], NULL);
        int then = atomic_load(&c.blocks);
        rest(1);
        CHECK(atomic_load(&c.blocks) == then);
    }
    rtl_usb_close(u);
    end();
}

static void *starter(void *context) {
    counter *c = context;
    for (int k = 0; k < 300; k++) rtl_usb_start(c->u, LENGTH, heard, c);
    atomic_store(&storm, false);
    return NULL;
}
static void test_start_and_stop(void) {
    begin("started and stopped by two at once");
    fake_plug(FAKE_RTL);
    counter c = { .restarts = true };
    rtl_usb *u = c.u = opened();
    atomic_store(&storm, true);
    pthread_t t;
    pthread_create(&t, NULL, starter, &c);
    while (atomic_load(&storm)) rtl_usb_stop(u);
    pthread_join(t, NULL);
    rtl_usb_close(u);
    end();
}

static void test_busy(void) {
    begin("busy, refused, and the system's own driver");
    int busy = -1;
    CHECK(rtl_usb_is_plugged_in() == 0 && rtl_usb_open(&busy) == NULL && busy == 0);
    fake_plug(FAKE_RTL);
    fake_take(FAKE_RTL, 1);
    CHECK(rtl_usb_is_plugged_in() == 1 && rtl_usb_open(&busy) == NULL && busy == 1);
    fake_take(FAKE_RTL, 0);
    fake_refuse(FAKE_RTL, LIBUSB_ERROR_NOT_SUPPORTED);
    CHECK(rtl_usb_is_plugged_in() == 1 && rtl_usb_open(&busy) == NULL && busy == 2);
    fake_refuse(FAKE_RTL, LIBUSB_ERROR_ACCESS);
#ifdef __linux__
    CHECK(rtl_usb_open(&busy) == NULL && busy == 2);
#else
    CHECK(rtl_usb_open(&busy) == NULL && busy == 1);
#endif
    fake_refuse(FAKE_RTL, 0);
    rtl_usb *u = opened();
    CHECK(rtl_usb_open(&busy) == NULL && busy == 1, "we have it ourselves");
    rtl_usb_close(u);
    fake_give_to_system(FAKE_RTL);
    u = opened();
    CHECK(!fake_system_has(FAKE_RTL));
    rtl_usb_close(u);
    CHECK(fake_system_has(FAKE_RTL), "it wasn't given back");
    end();
}

static void test_control(void) {
    begin("control transfers");
    fake_plug(FAKE_RTL);
    rtl_usb *u = opened();
    uint8_t x[8];
    fake_control_fails(FAKE_RTL, 4, LIBUSB_ERROR_PIPE);
    CHECK(rtl_usb_read(u, 0x0120, 0x0a, x, 8) == 8, "it should have tried again");
    fake_control_fails(FAKE_RTL, 6, LIBUSB_ERROR_PIPE);
    CHECK(rtl_usb_read(u, 0x0120, 0x0a, x, 8) == -1);
    fake_control_fails(FAKE_RTL, 1, LIBUSB_ERROR_TIMEOUT);
    CHECK(rtl_usb_read(u, 0x0120, 0x0a, x, 8) == -1);
    CHECK(rtl_usb_read(u, 0x0120, 0x0a, x, 8) == 8);
    rtl_usb_close(u);
    end();
}

static void test_swallowed(void) {
    begin("a transfer that never comes back");
    fake_plug(FAKE_RTL);
    counter c = { 0 };
    rtl_usb *u = c.u = opened();
    CHECK(rtl_usb_start(u, LENGTH, heard, &c) == 0);
    CHECK(reaches(&c.blocks, 3, 5000));
    fake_swallow(FAKE_RTL, 1);
    long long since = milliseconds();
    rtl_usb_stop(u);
    CHECK(milliseconds() - since < 4000);
    CHECK(rtl_usb_start(u, LENGTH, heard, &c) == -1, "its memory may still be written to");
    rtl_usb_close(u);
    fake_swallow(FAKE_RTL, 0);
    rtl_usb *v = opened();                          // another try gets it
    rtl_usb_close(v);
    CHECK(!fake_misuse(), "%s", fake_misuse());
    before = fake_alive();                          // given up on purpose
}

/// Everything at once, by chance.
static void *tuner(void *u) {
    uint8_t x[8];
    while (atomic_load(&storm)) rtl_usb_read(u, 0x0120, 0x0a, x, 8);
    return NULL;
}
static void *hand(void *seed) {
    unsigned s = *(unsigned *)seed;
    while (atomic_load(&storm)) {
        s = s * 1103515245 + 12345;
        rest((int)(s >> 16) % 6);
        if (s >> 20 & 1) fake_unplug(FAKE_RTL); else fake_plug(FAKE_RTL);
        if ((s >> 21 & 3) == 0) fake_next(FAKE_RTL, (fake_trouble)(s >> 24 & 3), 512 * (int)(s >> 26 & 7));
    }
    return NULL;
}
static void test_storm(int rounds) {
    begin("everything at once");
    unsigned seed = 7;
    atomic_store(&storm, true);
    pthread_t h;
    pthread_create(&h, NULL, hand, &seed);
    int worked = 0;
    for (int k = 0; k < rounds; k++) {
        int busy;
        rtl_usb *u = rtl_usb_open(&busy);
        if (!u) { rest(1); continue; }
        uint8_t none[2] = { 0, 0 };
        rtl_usb_write(u, 0x2148, 0x110, none, 2);
        counter c = { .u = u };
        atomic_store(&c.stop_after, k % 4 == 0 ? 5 : 0);
        pthread_t s;
        CHECK(rtl_usb_start(u, LENGTH, heard, &c) == 0);
        if (k % 3 == 0) pthread_create(&s, NULL, stopper, u);
        reaches(&c.blocks, k % 10, 5);
        if (k % 3 == 0) pthread_join(s, NULL);
        if (k % 2) { uint8_t x[8]; for (int i = 0; i < 5; i++) rtl_usb_read(u, 0x0120, 0x0a, x, 8); }
        rtl_usb_close(u);
        atomic_store(&c.over, true);
        worked += c.blocks > 0;
        CHECK(c.late == 0 && c.sizes == 0 && c.strangers == 0);
    }
    atomic_store(&storm, false);
    pthread_join(h, NULL);
    CHECK(worked > rounds / 20, "only %d of %d rounds delivered anything", worked, rounds);
    end();
}
/// Tuning goes on in one thread while the receiver is stopped and started in another.
static void test_tuning(void) {
    begin("tuning while it stops and starts");
    fake_plug(FAKE_RTL);
    rtl_usb *u = opened();
    atomic_store(&storm, true);
    pthread_t t;
    pthread_create(&t, NULL, tuner, u);
    for (int k = 0; k < 100; k++) {
        counter c = { .u = u };
        CHECK(rtl_usb_start(u, LENGTH, heard, &c) == 0);
        CHECK(reaches(&c.blocks, k % 5, 5000));
        rtl_usb_stop(u);
        CHECK(c.strangers == 0 && c.gaps <= 1);
    }
    atomic_store(&storm, false);
    pthread_join(t, NULL);
    rtl_usb_close(u);
    end();
}

// MARK: Airspy HF+

typedef struct { atomic_int blocks, gaps, dropped, late; atomic_bool over; _Atomic uint32_t next; } listener;
static int listens(airspyhf_transfer_t *t) {
    listener *l = t->ctx;
    if (atomic_load(&l->over)) atomic_fetch_add(&l->late, 1);
    if (t->dropped_samples) atomic_fetch_add(&l->dropped, 1);
    uint32_t expected = atomic_load(&l->next);
    for (int k = 0; k < t->sample_count; k++) {
        // The library turned two whole numbers into fractions, the imaginary part first.
        uint32_t w = (uint32_t)(uint16_t)(int16_t)(t->samples[k].im * 32768) | (uint32_t)(uint16_t)(int16_t)(t->samples[k].re * 32768) << 16;
        if (w != expected) atomic_fetch_add(&l->gaps, 1);
        expected = w + 1;
    }
    atomic_store(&l->next, expected);
    atomic_fetch_add(&l->blocks, 1);
    return 0;
}
static airspyhf_device_t *airspy(listener *l) {
    airspyhf_device_t *d = NULL;
    CHECK(airspyhf_open(&d) == 0 && d);
    if (!d) return NULL;
    CHECK(airspyhf_set_samplerate(d, 768000) == 0);
    CHECK(airspyhf_set_hf_agc(d, 1) == 0);
    CHECK(airspyhf_set_lib_dsp(d, 0) == 0);         // so that the numbers stay as they were
    CHECK(airspyhf_start(d, listens, l) == 0);
    return d;
}

static void test_airspy(void) {
    begin("Airspy: order and tuning");
    CHECK(airspy_is_plugged_in() == 0 && airspy_is_refused() == 0);
    fake_plug(FAKE_AIRSPY);
    fake_pace(1);
    CHECK(airspy_is_plugged_in() == 1 && rtl_usb_is_plugged_in() == 0 && airspy_is_refused() == 0);
    CHECK(airspyhf_list_devices(NULL, 0) == 1);
    listener l = { 0 };
    airspyhf_device_t *d = airspy(&l);
    for (uint32_t k = 0; k < 200; k++) { CHECK(airspyhf_set_freq(d, 7000000 + k * 1000) == 0); CHECK(fake_airspy_khz() == 7000 + k); }
    CHECK(reaches(&l.blocks, 200, 20000));
    CHECK(l.gaps <= l.dropped, "%d gaps, %d times too slow", l.gaps, l.dropped);
    CHECK(airspyhf_stop(d) == 0);
    atomic_store(&l.over, true);
    rest(20);
    CHECK(l.late == 0);
    // It can start again without being opened again.
    listener m = { 0 };
    CHECK(airspyhf_start(d, listens, &m) == 0);
    CHECK(reaches(&m.blocks, 20, 5000));
    CHECK(airspyhf_close(d) == 0);
    end();
}

static void test_airspy_failed_tuning(void) {
    begin("Airspy: tuning that fails");
    fake_plug(FAKE_AIRSPY);
    listener l = { 0 };
    fake_pace(1);
    airspyhf_device_t *d = airspy(&l);
    CHECK(airspyhf_set_freq(d, 7000000) == 0);
    fake_control_fails(FAKE_AIRSPY, 1, LIBUSB_ERROR_PIPE);
    CHECK(airspyhf_set_freq(d, 8000000) != 0, "it must not say that it tuned");
    CHECK(airspyhf_set_freq(d, 8000000) == 0 && fake_airspy_khz() == 8000);
    CHECK(airspyhf_stop(d) == 0 && airspyhf_close(d) == 0);
    end();
}

static void test_airspy_trouble(void) {
    begin("Airspy: short, late and failed transfers");
    fake_plug(FAKE_AIRSPY);
    fake_pace(1);
    fake_trouble all[] = { FAKE_SHORT, FAKE_TIMEOUT, FAKE_ERROR };
    for (int k = 0; k < 30; k++) fake_next(FAKE_AIRSPY, k < 24 ? all[k % 2] : FAKE_SHORT, 512 * (k % 5));
    for (int k = 0; k < 6; k++) fake_next(FAKE_AIRSPY, FAKE_ERROR, 0);
    listener l = { 0 };
    airspyhf_device_t *d = airspy(&l);
    CHECK(reaches(&l.blocks, 100, 10000), "%d", l.blocks);      // 10 of its 16 transfers are left
    // Then the rest fails too. It has to stop all the same.
    fake_next(FAKE_AIRSPY, FAKE_STALL, 0);
    rest(100);
    CHECK(airspyhf_is_streaming(d), "it must not take itself for stopped");
    long long since = milliseconds();
    airspyhf_stop(d); airspyhf_close(d);
    CHECK(milliseconds() - since < 2000);
    end();
}

static void test_airspy_unplugged(void) {
    begin("Airspy: unplugged");
    for (int k = 0; k < 25; k++) {
        fake_plug(FAKE_AIRSPY);
        listener l = { 0 };
        airspyhf_device_t *d = airspy(&l);
        CHECK(reaches(&l.blocks, k % 10, 5000));
        if (k % 2) fake_unplug(FAKE_AIRSPY); else { fake_next(FAKE_AIRSPY, FAKE_GONE, 0); loses(airspy_is_plugged_in); }
        rest(k % 5);
        if (k % 2) CHECK(airspyhf_set_freq(d, 9000000) != 0);
        if (k % 3) airspyhf_stop(d);
        if (k % 5 == 0) fake_plug(FAKE_AIRSPY);
        airspyhf_close(d);
        atomic_store(&l.over, true);
        CHECK(l.late == 0);
        fake_unplug(FAKE_AIRSPY);
    }
    // Already gone when it should start.
    fake_plug(FAKE_AIRSPY);
    airspyhf_device_t *d = NULL;
    CHECK(airspyhf_open(&d) == 0);
    fake_unplug(FAKE_AIRSPY);
    listener l = { 0 };
    CHECK(airspyhf_start(d, listens, &l) != 0);
    airspyhf_close(d);
    end();
}

static void test_airspy_busy(void) {
    begin("Airspy: busy and refused");
    fake_plug(FAKE_AIRSPY);
    airspyhf_device_t *d = NULL;
    fake_take(FAKE_AIRSPY, 1);
    CHECK(airspyhf_open(&d) != 0 && airspy_is_plugged_in() == 1 && airspy_is_refused() == 0);
    fake_take(FAKE_AIRSPY, 0);
    fake_refuse(FAKE_AIRSPY, LIBUSB_ERROR_NOT_SUPPORTED);
    CHECK(airspyhf_open(&d) != 0 && airspy_is_plugged_in() == 1 && airspy_is_refused() == 1);
    end();
}

static void test_airspy_swallowed(void) {
    begin("Airspy: a transfer that never comes back");
    fake_plug(FAKE_AIRSPY);
    listener l = { 0 };
    airspyhf_device_t *d = airspy(&l);
    CHECK(reaches(&l.blocks, 3, 5000));
    fake_swallow(FAKE_AIRSPY, 1);
    airspyhf_stop(d);
    CHECK(airspyhf_close(d) != 0);
    CHECK(!fake_misuse(), "%s", fake_misuse());
    before = fake_alive();
}

// MARK: Plugging in and out

static void *plugs(void *context) { (void)context; rest(100); fake_plug(FAKE_RTL); return NULL; }
static void *looks(void *context) { (void)context; while (atomic_load(&storm)) { rtl_usb_is_plugged_in(); airspy_is_plugged_in(); } return NULL; }
static void test_waiting(bool announced) {
    begin("waiting for a receiver");
    while (receivers_wait(0)) {}
    long long since = milliseconds();
    CHECK(receivers_wait(200) == 0);
    CHECK(milliseconds() - since >= 195, "%lld ms", milliseconds() - since);
    // Somebody asks all the time what is plugged in, and it still waits.
    atomic_store(&storm, true);
    pthread_t t, w;
    pthread_create(&w, NULL, looks, NULL);
    since = milliseconds();
    CHECK(receivers_wait(200) == 0);
    CHECK(milliseconds() - since >= 195, "%lld ms", milliseconds() - since);
    atomic_store(&storm, false);
    pthread_join(w, NULL);
    pthread_create(&t, NULL, plugs, NULL);
    since = milliseconds();
    CHECK(receivers_wait(1000) == announced);
    long long took = milliseconds() - since;
    CHECK(announced ? took < 800 : took >= 995, "%lld ms", took);
    pthread_join(t, NULL);
    CHECK(rtl_usb_is_plugged_in() == 1);
    fake_unplug(FAKE_RTL);
    CHECK(receivers_wait(50) == announced);
    CHECK(rtl_usb_is_plugged_in() == 0);
    end();
}

int main(int count, char **words) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    bool announced = !(count > 1 && !strcmp(words[1], "silent"));
    fake_announces(announced);
    rtl_usb_is_plugged_in();                        // from here on one context stays open
    test_waiting(announced);
    if (announced) {
        test_order(); test_pieces(); test_trouble(); test_unplugged(); test_stop_inside(); test_stop_twice(); test_start_and_stop();
        test_busy(); test_control(); test_tuning(); test_storm(600); test_swallowed();
        test_airspy(); test_airspy_failed_tuning(); test_airspy_trouble(); test_airspy_unplugged(); test_airspy_busy(); test_airspy_swallowed();
    }
    if (wrong) printf("%d checks failed\n", wrong); else printf("All receiver tests passed\n");
    return wrong != 0;
}

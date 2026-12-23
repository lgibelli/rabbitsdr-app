// libairspyhf for Linux and Windows. Its source is included below, unchanged, and gets a few functions of ours in between.
//
// libairspyhf takes itself for stopped as soon as one transfer fails, which happens whenever the receiver is unplugged.
// Then airspyhf_stop no longer ends its threads, and one of them goes on waiting in memory that airspyhf_close gives back.
// So it never hears of a failure. The samples just stop coming, which the app notices, and stopping works as usual. On a Mac
// usb_iokit.c does the same.
//
// It also compares the bytes that a transfer moved as unsigned numbers. An error is less than nothing, so it passes for very
// many, and the library believes that it tuned. And for the kinds of its sample rates, one byte each, it asks for four times as
// much as it has room for.
#ifdef RABBITSDR_LIBUSB
#include "libusb_common.h"

static int submit(struct libusb_transfer *t);
static int work(libusb_context *usb, struct timeval *limit, int *done);
static int control(libusb_device_handle *h, uint8_t type, uint8_t request, uint16_t value, uint16_t index, unsigned char *data, uint16_t length, unsigned int timeout);

#define libusb_control_transfer control
#define libusb_submit_transfer submit
#define libusb_handle_events_timeout_completed work
#define airspyhf_stop airspyhf_stop_threads
#define airspyhf_close airspyhf_free
#include "../Vendor/airspyhf/src/airspyhf.c"
#undef libusb_control_transfer
#undef libusb_submit_transfer
#undef libusb_handle_events_timeout_completed
#undef airspyhf_stop
#undef airspyhf_close

static int control(libusb_device_handle *h, uint8_t type, uint8_t request, uint16_t value, uint16_t index, unsigned char *data, uint16_t length, unsigned int timeout) {
    if (request == AIRSPYHF_GET_SAMPLERATE_ARCHITECTURES && length > index) length = index;
    // The library waits for ever, and a receiver that no longer answers would then keep the program from starting.
    int r = libusb_control_transfer(h, type, request, value, index, data, length, timeout ? timeout : 2000);
    bool sends = (type & LIBUSB_ENDPOINT_IN) == 0;
    return r < 0 && sends && length > 0 ? 0 : r;        // nothing moved
}

/// Called by libusb for every transfer that is over. As long as this is a transfer's callback, libusb has it.
static void LIBUSB_CALL arrived(struct libusb_transfer *t) {
    airspyhf_device_t *device = t->user_data;
    bool whole = t->status == LIBUSB_TRANSFER_COMPLETED && t->actual_length == t->length;
    bool part = !whole && (t->status == LIBUSB_TRANSFER_COMPLETED || t->status == LIBUSB_TRANSFER_TIMED_OUT);
    t->callback = airspyhf_libusb_transfer_callback;
    if (whole) t->callback(t);
    else if (part && !device->stop_requested) submit(t);        // it's no use to the library, but the next one may be
}

static int submit(struct libusb_transfer *t) {
    t->callback = arrived;
    if (libusb_submit_transfer(t) != 0) t->callback = airspyhf_libusb_transfer_callback;
    return 0;
}

static int work(libusb_context *usb, struct timeval *limit, int *done) {
    if (libusb_handle_events_timeout_completed(usb, limit, done) != 0) rest(10);
    return 0;
}

/// Its thread leaves after the first transfer that was called back. This gets the others. False if one doesn't come for two seconds.
static bool collect(airspyhf_device_t *device) {
    long long end = milliseconds() + 2000;
    for (uint32_t before = device->transfer_count + 1;;) {
        uint32_t away = 0;
        for (uint32_t k = 0; device->transfers && k < device->transfer_count; k++) {
            if (device->transfers[k]->callback == arrived) { libusb_cancel_transfer(device->transfers[k]); away++; }
        }
        if (away == 0) return true;
        if (away < before) { before = away; end = milliseconds() + 2000; }
        if (milliseconds() > end) return false;
        struct timeval limit = { 0, 100000 };
        work(device->usb_context, &limit, NULL);
    }
}

int ADDCALL airspyhf_stop(airspyhf_device_t *device) {
    int result = airspyhf_stop_threads(device);
    collect(device);
    return result;
}

int ADDCALL airspyhf_close(airspyhf_device_t *device) {
    if (!device) return AIRSPYHF_SUCCESS;
    airspyhf_stop_threads(device);
    if (collect(device)) return airspyhf_free(device);
    // What never came back may still be written to, so its memory is given up.
    libusb_release_interface(device->usb_device, 0);
    libusb_close(device->usb_device);
    return AIRSPYHF_ERROR;
}
#endif

// Which receivers are plugged in, on Linux and Windows.
#ifdef RABBITSDR_LIBUSB
#include "libusb_common.h"
#include "receivers.h"
#include "rtl_usb.h"
#include <stdatomic.h>

int airspy_is_plugged_in(void);

static pthread_mutex_t gate = PTHREAD_MUTEX_INITIALIZER;
static libusb_context *lookout;             // opened once, and used for looking as long as the program runs
static atomic_int moved;

static int LIBUSB_CALL noticed(libusb_context *usb, libusb_device *d, libusb_hotplug_event event, void *context) {
    (void)usb; (void)event; (void)context;
    if (is_airspy(d) || is_rtl(d)) atomic_store(&moved, 1);
    return 0;
}

/// NULL if this system has no USB, as in many containers.
static libusb_context *look(void) {
    pthread_mutex_lock(&gate);
    if (!lookout) {
        if (libusb_init(&lookout) != 0) lookout = NULL;
        else if (libusb_has_capability(LIBUSB_CAP_HAS_HOTPLUG))
            libusb_hotplug_register_callback(lookout, LIBUSB_HOTPLUG_EVENT_DEVICE_ARRIVED | LIBUSB_HOTPLUG_EVENT_DEVICE_LEFT, 0, LIBUSB_HOTPLUG_MATCH_ANY,
                                             LIBUSB_HOTPLUG_MATCH_ANY, LIBUSB_HOTPLUG_MATCH_ANY, noticed, NULL, NULL);
    }
    libusb_context *usb = lookout;
    pthread_mutex_unlock(&gate);
    return usb;
}

static int is_there(bool (*kind)(libusb_device *)) {
    libusb_context *usb = look();
    if (!usb) return 0;
    // If nobody waits in `receivers_wait`, what libusb has to say about other devices would pile up.
    struct timeval now = { 0, 0 };
    libusb_handle_events_timeout_completed(usb, &now, NULL);
    libusb_device *d = first(usb, kind);
    if (d) libusb_unref_device(d);
    return d != NULL;
}
int airspy_is_plugged_in(void) { return is_there(is_airspy); }
int rtl_usb_is_plugged_in(void) { return is_there(is_rtl); }

int receivers_wait(int time) {
    libusb_context *usb = look();
    // It may come back early because another thread just looked at the list.
    for (long long end = milliseconds() + time, left = time; left > 0 && !atomic_load(&moved); left = end - milliseconds()) {
        struct timeval limit = { left / 1000, left % 1000 * 1000 };
        if (!usb || libusb_handle_events_timeout_completed(usb, &limit, (int *)&moved) != 0) rest(left < 100 ? (int)left : 100);
    }
    return atomic_exchange(&moved, 0);
}

int airspy_is_refused(void) {
    libusb_context *usb = look();
    libusb_device *d = usb ? first(usb, is_airspy) : NULL;
    if (!d) return 0;
    libusb_device_handle *h = NULL;
    int r = libusb_open(d, &h);
    if (r == 0) libusb_close(h);
    libusb_unref_device(d);
    return is_refusal(r);
}
#endif

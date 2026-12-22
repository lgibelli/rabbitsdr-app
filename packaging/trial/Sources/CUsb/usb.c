#include <libusb.h>
#include <stdio.h>
#include "CUsb.h"
int usb_devices(void) {
    libusb_context *c = 0; libusb_device **list = 0;
    if (libusb_init(&c) != 0) return -1;
    int n = (int)libusb_get_device_list(c, &list);
    if (n >= 0) libusb_free_device_list(list, 1);
    libusb_exit(c); return n;
}
const char *usb_version(void) { static char s[32]; const struct libusb_version *v = libusb_get_version(); snprintf(s, sizeof s, "%d.%d.%d", v->major, v->minor, v->micro); return s; }

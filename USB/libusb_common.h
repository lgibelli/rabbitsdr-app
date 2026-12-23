// What the files for Linux and Windows share. On a Mac nobody includes this: there the receivers are reached over IOKit.
#pragma once
#include <libusb.h>             // first, because on Windows it brings windows.h
#include <pthread.h>            // on Windows the one in Portable/CReceivers/windows
#include <stdbool.h>
#ifndef _WIN32
#include <time.h>
#include <unistd.h>
#endif

static inline void rest(int milliseconds) {
#ifdef _WIN32
    Sleep((DWORD)milliseconds);
#else
    usleep((useconds_t)milliseconds * 1000);
#endif
}

/// A clock that nobody sets.
static inline long long milliseconds(void) {
#ifdef _WIN32
    return (long long)GetTickCount64();
#else
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000LL + t.tv_nsec / 1000000;
#endif
}

static inline bool is_airspy(libusb_device *d) {
    struct libusb_device_descriptor about;
    return libusb_get_device_descriptor(d, &about) == 0 && about.idVendor == 0x03EB && about.idProduct == 0x800C;
}
static inline bool is_rtl(libusb_device *d) {
    struct libusb_device_descriptor about;
    return libusb_get_device_descriptor(d, &about) == 0 && about.idVendor == 0x0BDA && (about.idProduct == 0x2838 || about.idProduct == 0x2832);
}

/// The first receiver of a kind, or NULL. The caller unreferences it.
static inline libusb_device *first(libusb_context *usb, bool (*kind)(libusb_device *)) {
    libusb_device **all = NULL, *found = NULL;
    if (libusb_get_device_list(usb, &all) < 0) return NULL;
    for (libusb_device **d = all; *d && !found; d++) if (kind(*d)) found = libusb_ref_device(*d);
    libusb_free_device_list(all, 1);
    return found;
}

/// Whether an error says that the system doesn't let this program have the receiver, rather than that another program has it.
static inline bool is_refusal(int error) {
#ifdef __linux__
    if (error == LIBUSB_ERROR_ACCESS) return true;                                     // no udev rule. On Windows this means another program
#endif
    return error == LIBUSB_ERROR_NOT_SUPPORTED || error == LIBUSB_ERROR_NOT_FOUND;     // Windows has another driver for it, or none
}

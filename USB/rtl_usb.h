// Talks to a USB receiver with a Realtek RTL2832U chip, directly on Apple's IOKit.
#pragma once
#include <stdint.h>

typedef struct rtl_usb rtl_usb;
/// Called on the reader's own thread for every block of samples.
typedef void (*rtl_usb_block)(const uint8_t *bytes, int count, void *context);

/// Whether one is plugged in, even when another program is using it.
int rtl_usb_is_plugged_in(void);
/// NULL if there is none, or if another program has it; then `*busy` is 1.
rtl_usb *rtl_usb_open(int *busy);
void rtl_usb_close(rtl_usb *u);
/// One control transfer. Returns the number of bytes moved, or a negative number.
int rtl_usb_write(rtl_usb *u, uint16_t value, uint16_t index, const uint8_t *data, uint16_t length);
int rtl_usb_read(rtl_usb *u, uint16_t value, uint16_t index, uint8_t *data, uint16_t length);
/// Delivers samples in blocks of `length` bytes, a multiple of 512, until it is stopped or the receiver goes away.
int rtl_usb_start(rtl_usb *u, int length, rtl_usb_block block, void *context);
void rtl_usb_stop(rtl_usb *u);

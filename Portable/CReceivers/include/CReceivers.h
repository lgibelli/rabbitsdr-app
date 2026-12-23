// What the bridging header gives the Mac app, as a module for the Swift package.
#pragma once
#ifndef STATIC_AIRSPYHFPLUS
#define STATIC_AIRSPYHFPLUS             // on Windows: libairspyhf is part of the program, not a DLL
#endif
#include "../../../Vendor/airspyhf/include/airspyhf.h"
#include "../../../Vendor/ft8_lib/ft8/decode.h"
#include "../../../Vendor/ft8_lib/ft8/encode.h"
#include "../../../Vendor/ft8_lib/ft8/message.h"
#include "../../../USB/receivers.h"
#include "../../../USB/rtl_usb.h"
#ifdef RABBITSDR_FAKE_USB
#include "../test/fake_libusb.h"        // for the tests
#endif

/// Whether the receiver is plugged in, even when another program is using it.
int airspy_is_plugged_in(void);

/// Of usb_iokit.c, for its test: what libairspyhf is told about a request that ended with this IOReturn.
int airspy_request_result(uint8_t type, uint16_t length, int32_t result, uint32_t moved);

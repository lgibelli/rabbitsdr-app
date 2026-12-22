// What the bridging header gives the Mac app, as a module for the Swift package.
#pragma once
#include "../../../Vendor/airspyhf/include/airspyhf.h"
#include "../../../Vendor/ft8_lib/ft8/decode.h"
#include "../../../Vendor/ft8_lib/ft8/encode.h"
#include "../../../Vendor/ft8_lib/ft8/message.h"
#include "../../../USB/rtl_usb.h"

/// Whether the receiver is plugged in, even when another program is using it.
int airspy_is_plugged_in(void);

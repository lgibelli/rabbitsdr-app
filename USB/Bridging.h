#include "airspyhf.h"
#include "ft8/decode.h"
#include "ft8/encode.h"
#include "ft8/message.h"
#include "rtl_usb.h"

/// Whether the receiver is plugged in, even when another program is using it.
int airspy_is_plugged_in(void);

/// Of usb_iokit.c, for its test: what libairspyhf is told about a request that ended with this IOReturn.
int airspy_request_result(uint8_t type, uint16_t length, int32_t result, uint32_t moved);

#include "airspyhf.h"
#include "ft8/decode.h"
#include "ft8/encode.h"
#include "ft8/message.h"
#include "rtl_usb.h"

/// Whether the receiver is plugged in, even when another program is using it.
int airspy_is_plugged_in(void);

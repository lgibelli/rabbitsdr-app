// A libusb without hardware, for tests: it plays an RTL-SDR and an Airspy HF+, and everything that can go wrong with them.
#pragma once
#include <stdint.h>

typedef enum { FAKE_RTL, FAKE_AIRSPY } fake_kind;

/// Everything as at the beginning: nothing plugged in. Nothing may be open.
void fake_reset(void);
void fake_plug(fake_kind);
void fake_unplug(fake_kind);
/// Whether libusb says by itself when something is plugged in or out. Decided once, before the first look.
void fake_announces(int yes);

/// Another program has it.
void fake_take(fake_kind, int taken);
/// Why it can't be opened, as libusb's error. 0: it can.
void fake_refuse(fake_kind, int error);
/// The system's own driver has it, as on Linux, and whether it does now.
void fake_give_to_system(fake_kind);
int fake_system_has(fake_kind);

/// How long a transfer takes, in milliseconds.
void fake_pace(int milliseconds);
/// What becomes of the next transfers with samples, one after the other.
typedef enum { FAKE_SHORT, FAKE_TIMEOUT, FAKE_STALL, FAKE_ERROR, FAKE_CANCELLED, FAKE_GONE } fake_trouble;
void fake_next(fake_kind, fake_trouble, int bytes);
/// Transfers that are called back never come back.
void fake_swallow(fake_kind, int yes);
/// The next control transfers fail with this error.
void fake_control_fails(fake_kind, int times, int error);

/// The RTL-SDR's tuner is tuned to this, in Hz, by the numbers in its registers. 0 if its oscillator is off.
double fake_oscillator(void);
/// How many samples a second the RTL-SDR sends, by its registers.
double fake_rate(void);
/// In kHz, what the Airspy was told last.
uint32_t fake_airspy_khz(void);

/// What isn't given back yet: contexts, devices, handles and transfers.
int fake_alive(void);
/// What was done that real libusb would punish, or NULL.
const char *fake_misuse(void);
/// How often a callback ran on the thread of a control transfer.
int fake_strangers(void);

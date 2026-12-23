// More about the receivers on Linux and Windows. On a Mac there is no need for it.
#pragma once

/// Waits until a receiver is plugged in or out, but not longer than this. 1 if the system said that one was. Where libusb
/// can't tell, it's 0 every time, so look again after each wait.
int receivers_wait(int milliseconds);
/// Whether the system keeps an Airspy HF+ that is plugged in from this program: on Linux a permission is missing, on Windows
/// a driver.
int airspy_is_refused(void);

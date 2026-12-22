#pragma once
#include <stdint.h>

/// Shows the icon beside the clock and runs its window on a thread of its own. A click opens `address` in the browser. When
/// somebody chooses Quit, or Windows shuts down, `quit` is called once, on that thread; Windows then waits for `tray_stop`,
/// though not for long. `name` is shown when the pointer rests on the icon. Both are UTF-8. Returns 0 if it worked.
int tray_start(const char *name, const char *address, void (*quit)(void));
/// What the icon says from now on, for example "Scanning for voices at 145.5 MHz". Any thread may call it.
void tray_says(const char *text);
/// Takes the icon away. Call it when everything is saved.
void tray_stop(void);
/// If RabbitSDR runs already, opens its page and returns 1. Otherwise remembers that it runs now and returns 0.
int tray_is_second(void);
/// Opens an address in the browser.
void tray_open(const char *address);
/// Something the person has to know before the page can be shown.
void tray_warn(const char *text);

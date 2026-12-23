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
/// Whether a device that Windows remembers is plugged in now. `id` is as in the registry, such as `USB\VID_303A&PID_1001\1234`.
int tray_has_device(const char *id);
/// Finds somewhere to write for a program without a window: what it was started with, or else the console it was started from,
/// or else the file `log`, if one is given. What Swift says when it stops by mistake goes there too. The file of the time
/// before stays beside it, with "-before" in its name. Returns 0 if there is nowhere to write, 1 if somebody sees it, 2 for the file.
int tray_voice(const char *log);
/// Something the person has to know before the page can be shown.
void tray_warn(const char *text);

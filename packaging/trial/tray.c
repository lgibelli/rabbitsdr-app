// Only a trial: does the icon beside the clock come and go, and does Quit arrive?
#include "CTray.h"
#include <windows.h>
#include <stdio.h>
static volatile LONG quits;
static void quit(void) { InterlockedIncrement(&quits); }
int main(void) {
    printf("second %d\n", tray_is_second());
    printf("start %d\n", tray_start("RabbitSDR", "http://127.0.0.1:8073/", quit));
    tray_says("Scanning for voices at 145.5 MHz, 21,6 \xC2\xB0""C");
    Sleep(300);
    HWND w = FindWindowW(L"RabbitSDR.Tray", NULL);
    printf("window %d\n", w != NULL);
    // As when Windows shuts down. The answer may come only once tray_stop was called.
    printf("may end %d\n", (int)SendMessageW(w, WM_QUERYENDSESSION, 0, 0));
    PostMessageW(w, WM_ENDSESSION, TRUE, 0); PostMessageW(w, WM_ENDSESSION, TRUE, 0);
    Sleep(500); printf("quits %ld\n", quits);
    DWORD begin = GetTickCount(); tray_stop(); printf("stopped in time %d\n", GetTickCount() - begin < 2500);
    printf("window gone %d, quits %ld\n", FindWindowW(L"RabbitSDR.Tray", NULL) == NULL, quits);
    return quits == 1 ? 0 : 1;
}

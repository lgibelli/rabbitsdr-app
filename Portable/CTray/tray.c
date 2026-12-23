// The icon beside the clock on Windows. Elsewhere this file is empty.
#ifdef _WIN32
#define UNICODE
#define _UNICODE
#define WIN32_LEAN_AND_MEAN
#include "CTray.h"
#include <windows.h>
#include <shellapi.h>
#include <cfgmgr32.h>
#include <fcntl.h>
#include <io.h>
#include <share.h>
#include <sys/stat.h>
#include <stdlib.h>
#include <wchar.h>

enum { FROM_ICON = WM_APP + 1, NEW_TEXT, STOP, SECOND_START, OPEN = 1, QUIT = 2 };
static const wchar_t CLASS_NAME[] = L"RabbitSDR.Tray";

static HWND window;
static HANDLE ready, thread, done, only_one;
static wchar_t page[512];
static NOTIFYICONDATAW icon;
static void (*on_quit)(void);
static LONG has_quit;
static UINT taskbar_is_new;

static void wide(const char *from, wchar_t *to, int count) {
    if (!MultiByteToWideChar(CP_UTF8, 0, from, -1, to, count)) to[0] = 0;
    to[count - 1] = 0;
}
static void open_page(void) { if (page[0]) ShellExecuteW(NULL, L"open", page, NULL, NULL, SW_SHOWNORMAL); }
static void quit_once(void) { if (InterlockedExchange(&has_quit, 1) == 0 && on_quit) on_quit(); }

static void menu(HWND w) {
    POINT at; GetCursorPos(&at);
    HMENU m = CreatePopupMenu();
    if (!m) return;
    AppendMenuW(m, MF_STRING, OPEN, L"Open RabbitSDR");
    AppendMenuW(m, MF_SEPARATOR, 0, NULL);
    AppendMenuW(m, MF_STRING, QUIT, L"Quit");
    SetMenuDefaultItem(m, OPEN, FALSE);
    SetForegroundWindow(w);     // without this the menu stays when somebody clicks elsewhere
    UINT chosen = TrackPopupMenu(m, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, at.x, at.y, 0, w, NULL);
    DestroyMenu(m);
    if (chosen == OPEN) open_page();
    if (chosen == QUIT) quit_once();
}

static LRESULT CALLBACK on_message(HWND w, UINT message, WPARAM a, LPARAM b) {
    if (message == taskbar_is_new && taskbar_is_new) { Shell_NotifyIconW(NIM_ADD, &icon); return 0; }   // the taskbar was started again
    switch (message) {
    case FROM_ICON:
        if (LOWORD(b) == WM_LBUTTONUP) open_page();
        if (LOWORD(b) == WM_RBUTTONUP) menu(w);
        return 0;
    case NEW_TEXT: {
        wchar_t *text = (wchar_t *)b;
        wcsncpy_s(icon.szTip, ARRAYSIZE(icon.szTip), text, _TRUNCATE);
        free(text);
        Shell_NotifyIconW(NIM_MODIFY, &icon);
        return 0;
    }
    case SECOND_START: open_page(); return 0;
    case WM_QUERYENDSESSION:
        ShutdownBlockReasonCreate(w, L"Saving what is being recorded");
        return TRUE;
    case WM_ENDSESSION:
        // Once this returns, Windows may end the program at any moment.
        if (a) { quit_once(); WaitForSingleObject(done, 15000); }
        return 0;
    case STOP: DestroyWindow(w); return 0;
    case WM_DESTROY: Shell_NotifyIconW(NIM_DELETE, &icon); PostQuitMessage(0); return 0;
    }
    return DefWindowProcW(w, message, a, b);
}

static DWORD WINAPI run(void *unused) {
    (void)unused;
    HINSTANCE self = GetModuleHandleW(NULL);
    WNDCLASSW c = { .lpfnWndProc = on_message, .hInstance = self, .lpszClassName = CLASS_NAME };
    RegisterClassW(&c);
    taskbar_is_new = RegisterWindowMessageW(L"TaskbarCreated");
    // An ordinary window that is never shown: one only for messages wouldn't hear that Windows shuts down.
    HWND w = CreateWindowExW(0, CLASS_NAME, L"RabbitSDR", WS_OVERLAPPED, 0, 0, 0, 0, NULL, NULL, self, NULL);
    if (w) {
        icon.cbSize = sizeof icon; icon.hWnd = w; icon.uID = 1;
        icon.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP; icon.uCallbackMessage = FROM_ICON;
        icon.hIcon = LoadIconW(self, MAKEINTRESOURCEW(1));
        if (!icon.hIcon) icon.hIcon = LoadIconW(NULL, IDI_APPLICATION);
        Shell_NotifyIconW(NIM_ADD, &icon);
    }
    window = w;
    SetEvent(ready);
    if (!w) return 1;
    MSG m;
    while (GetMessageW(&m, NULL, 0, 0) > 0) { TranslateMessage(&m); DispatchMessageW(&m); }
    return 0;
}

int tray_start(const char *name, const char *address, void (*quit)(void)) {
    if (thread) return -1;
    wide(name, icon.szTip, ARRAYSIZE(icon.szTip));
    wide(address, page, ARRAYSIZE(page));
    on_quit = quit;
    ready = CreateEventW(NULL, TRUE, FALSE, NULL);
    done = CreateEventW(NULL, TRUE, FALSE, NULL);
    if (!ready || !done) return -1;
    thread = CreateThread(NULL, 0, run, NULL, 0, NULL);
    if (!thread) return -1;
    WaitForSingleObject(ready, INFINITE);
    return window ? 0 : -1;
}

void tray_says(const char *text) {
    if (!window) return;
    wchar_t *copy = calloc(256, sizeof *copy);
    if (!copy) return;
    wide(text, copy, 256);
    if (!PostMessageW(window, NEW_TEXT, 0, (LPARAM)copy)) free(copy);
}

void tray_stop(void) {
    if (!thread) return;
    SetEvent(done);
    if (window) PostMessageW(window, STOP, 0, 0);
    WaitForSingleObject(thread, 3000);
}

int tray_is_second(void) {
    only_one = CreateMutexW(NULL, FALSE, L"Local\\RabbitSDR.OnlyOne");
    if (!only_one || GetLastError() != ERROR_ALREADY_EXISTS) return 0;
    HWND other = FindWindowW(CLASS_NAME, NULL);
    if (other) {
        DWORD process = 0;
        GetWindowThreadProcessId(other, &process);
        AllowSetForegroundWindow(process);      // so that the browser may come to the front
        PostMessageW(other, SECOND_START, 0, 0);
    }
    return 1;
}

int tray_has_device(const char *id) {
    wchar_t w[MAX_DEVICE_ID_LEN + 1];
    DEVINST device;
    wide(id, w, ARRAYSIZE(w));
    return w[0] && CM_Locate_DevNodeW(&device, w, CM_LOCATE_DEVNODE_NORMAL) == CR_SUCCESS;
}

int tray_voice(const char *log) {
    static int found;
    if (found) return found;
    int to = -1;
    if (GetFileType(GetStdHandle(STD_OUTPUT_HANDLE)) != FILE_TYPE_UNKNOWN) return found = 1;
    if (AttachConsole(ATTACH_PARENT_PROCESS)) {
        if (_wsopen_s(&to, L"CONOUT$", _O_WRONLY | _O_BINARY, _SH_DENYNO, 0) == 0) found = 1;
    } else if (log) {
        wchar_t path[1024], before[1024];
        wide(log, path, ARRAYSIZE(path));
        wide(log, before, ARRAYSIZE(before));
        wchar_t *end = wcsrchr(before, L'.');
        if (end && wcscpy_s(end, ARRAYSIZE(before) - (size_t)(end - before), L"-before.log") == 0) MoveFileExW(path, before, MOVEFILE_REPLACE_EXISTING);
        if (_wsopen_s(&to, path, _O_WRONLY | _O_CREAT | _O_TRUNC | _O_BINARY, _SH_DENYWR, _S_IREAD | _S_IWRITE) == 0) found = 2;
    }
    if (to < 0) return found = 0;
    _dup2(to, 1); _dup2(to, 2);
    if (to > 2) _close(to);
    SetStdHandle(STD_OUTPUT_HANDLE, (HANDLE)_get_osfhandle(1));
    SetStdHandle(STD_ERROR_HANDLE, (HANDLE)_get_osfhandle(2));
    return found;
}

void tray_warn(const char *text) {
    wchar_t t[1024];
    wide(text, t, ARRAYSIZE(t));
    MessageBoxW(NULL, t, L"RabbitSDR", MB_OK | MB_ICONWARNING | MB_SETFOREGROUND);
}
#else
typedef int nothing_here;
#endif

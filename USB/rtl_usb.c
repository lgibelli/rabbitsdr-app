#include "rtl_usb.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/usb/IOUSBLib.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdlib.h>
#include <unistd.h>

enum { REALTEK = 0x0BDA, BLOCKS = 12 };
static const int products[] = { 0x2838, 0x2832 };

typedef struct { struct rtl_usb *owner; uint8_t *bytes; } rtl_block;

struct rtl_usb {
    IOUSBDeviceInterface500 **device;
    IOUSBInterfaceInterface500 **interface;
    UInt8 pipe;
    pthread_t thread;
    bool running, lost;           // lost: a block never reported back
    atomic_bool stopping;
    int length, waiting;          // only the reader's thread uses `waiting` while it runs
    rtl_block blocks[BLOCKS];
    rtl_usb_block deliver;
    void *context;
};

/// The first receiver found, or 0. The caller releases it.
static io_service_t find(void) {
    for (size_t k = 0; k < sizeof products / sizeof *products; k++) {
        CFMutableDictionaryRef match = IOServiceMatching("IOUSBHostDevice");
        if (!match) return 0;
        int vendor = REALTEK, product = products[k];
        CFNumberRef v = CFNumberCreate(NULL, kCFNumberIntType, &vendor), p = CFNumberCreate(NULL, kCFNumberIntType, &product);
        CFDictionarySetValue(match, CFSTR("idVendor"), v);
        CFDictionarySetValue(match, CFSTR("idProduct"), p);
        CFRelease(v); CFRelease(p);
        io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, match);
        if (s) return s;
    }
    return 0;
}

int rtl_usb_is_plugged_in(void) {
    io_service_t s = find();
    if (s) IOObjectRelease(s);
    return s != 0;
}

static void *query(io_service_t service, CFUUIDRef client, CFUUIDRef type) {
    IOCFPlugInInterface **plugin = NULL;
    SInt32 score = 0;
    void *result = NULL;
    for (int attempt = 0; attempt < 5; attempt++) {   // the system may still be probing a fresh device
        if (IOCreatePlugInInterfaceForService(service, client, kIOCFPlugInInterfaceID, &plugin, &score) == kIOReturnSuccess && plugin) break;
        usleep(20000);
    }
    if (!plugin) return NULL;
    (*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(type), &result);
    (*plugin)->Release(plugin);
    return result;
}

/// Interface 0 carries the samples. The second one, for a remote control, isn't needed.
static bool claim(rtl_usb *u) {
    IOUSBFindInterfaceRequest any = { kIOUSBFindInterfaceDontCare, kIOUSBFindInterfaceDontCare, kIOUSBFindInterfaceDontCare, kIOUSBFindInterfaceDontCare };
    io_iterator_t it = 0;
    if ((*u->device)->CreateInterfaceIterator(u->device, &any, &it) != kIOReturnSuccess) return false;
    for (io_service_t s; !u->interface && (s = IOIteratorNext(it)); IOObjectRelease(s)) {
        IOUSBInterfaceInterface500 **i = query(s, kIOUSBInterfaceUserClientTypeID, kIOUSBInterfaceInterfaceID500);
        UInt8 number = 0xFF;
        if (i) (*i)->GetInterfaceNumber(i, &number);
        if (!i || number != 0 || (*i)->USBInterfaceOpen(i) != kIOReturnSuccess) { if (i) (*i)->Release(i); continue; }
        u->interface = i;
    }
    IOObjectRelease(it);
    if (!u->interface) return false;
    UInt8 count = 0;
    (*u->interface)->GetNumEndpoints(u->interface, &count);
    for (UInt8 p = 1; p <= count && !u->pipe; p++) {
        UInt8 direction, number, kind, interval; UInt16 size;
        if ((*u->interface)->GetPipeProperties(u->interface, p, &direction, &number, &kind, &size, &interval) == kIOReturnSuccess
            && direction == kUSBIn && kind == kUSBBulk && number == 1) u->pipe = p;
    }
    return u->pipe != 0;
}

rtl_usb *rtl_usb_open(int *busy) {
    *busy = 0;
    io_service_t s = find();
    if (!s) return NULL;
    rtl_usb *u = calloc(1, sizeof *u);
    if (u) u->device = query(s, kIOUSBDeviceUserClientTypeID, kIOUSBDeviceInterfaceID500);
    IOObjectRelease(s);
    if (!u || !u->device) { free(u); return NULL; }
    IOReturn r = (*u->device)->USBDeviceOpen(u->device);
    if (r != kIOReturnSuccess) {
        *busy = r == kIOReturnExclusiveAccess;
        (*u->device)->Release(u->device); free(u);
        return NULL;
    }
    UInt8 now = 0;
    if ((*u->device)->GetConfiguration(u->device, &now) != kIOReturnSuccess || now != 1) (*u->device)->SetConfiguration(u->device, 1);
    if (!claim(u)) { *busy = 1; rtl_usb_close(u); return NULL; }
    return u;
}

void rtl_usb_close(rtl_usb *u) {
    if (!u) return;
    rtl_usb_stop(u);
    if (u->interface) { (*u->interface)->USBInterfaceClose(u->interface); (*u->interface)->Release(u->interface); }
    (*u->device)->USBDeviceClose(u->device);
    (*u->device)->Release(u->device);
    if (!u->lost) free(u);                  // the blocks are part of it
}

static int control(rtl_usb *u, uint8_t type, uint16_t value, uint16_t index, void *data, uint16_t length) {
    for (int attempt = 0;; attempt++) {
        IOUSBDevRequestTO r = { .bmRequestType = type, .bRequest = 0, .wValue = value, .wIndex = index, .wLength = length, .pData = data,
                                .noDataTimeout = 300, .completionTimeout = 300 };
        IOReturn k = (*u->device)->DeviceRequestTO(u->device, &r);
        if (k == kIOReturnSuccess || k == kIOReturnUnderrun) return (int)r.wLenDone;
        if (k != kIOUSBPipeStalled || attempt == 5) return -1;
        usleep(5000 * (attempt + 1));       // it's still busy with the last one
    }
}
int rtl_usb_write(rtl_usb *u, uint16_t value, uint16_t index, const uint8_t *data, uint16_t length) { return control(u, 0x40, value, index, (void *)data, length); }
int rtl_usb_read(rtl_usb *u, uint16_t value, uint16_t index, uint8_t *data, uint16_t length) { return control(u, 0xC0, value, index, data, length); }

static void ask(rtl_block *b);
static void arrived(void *context, IOReturn result, void *count) {
    rtl_block *b = context;
    rtl_usb *u = b->owner;
    u->waiting--;
    if (result != kIOReturnSuccess || atomic_load(&u->stopping)) return;      // whoever waits for samples notices that none come
    u->deliver(b->bytes, (int)(uintptr_t)count, u->context);
    ask(b);
}
static void ask(rtl_block *b) {
    rtl_usb *u = b->owner;
    if ((*u->interface)->ReadPipeAsync(u->interface, u->pipe, b->bytes, (UInt32)u->length, arrived, b) == kIOReturnSuccess) u->waiting++;
}

static void *run(void *context) {
    rtl_usb *u = context;
    pthread_setname_np("RTL-SDR");
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    CFRunLoopSourceRef source = NULL;
    if ((*u->interface)->CreateInterfaceAsyncEventSource(u->interface, &source) != kIOReturnSuccess) return NULL;
    CFRunLoopAddSource(CFRunLoopGetCurrent(), source, kCFRunLoopDefaultMode);
    for (int k = 0; k < BLOCKS; k++) ask(&u->blocks[k]);
    while (!atomic_load(&u->stopping) && u->waiting > 0) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.1, true);
    // Every block still on its way reports back once, and only then may its memory go.
    (*u->interface)->AbortPipe(u->interface, u->pipe);
    for (int k = 0; k < 20 && u->waiting > 0; k++) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, true);
    CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, kCFRunLoopDefaultMode);
    CFRelease(source);
    return NULL;
}

int rtl_usb_start(rtl_usb *u, int length, rtl_usb_block block, void *context) {
    if (u->running || u->lost) return -1;
    u->length = length; u->deliver = block; u->context = context; u->waiting = 0;
    atomic_store(&u->stopping, false);
    (*u->interface)->ClearPipeStallBothEnds(u->interface, u->pipe);
    for (int k = 0; k < BLOCKS; k++) { u->blocks[k].owner = u; u->blocks[k].bytes = malloc((size_t)length); if (!u->blocks[k].bytes) return -1; }
    u->running = pthread_create(&u->thread, NULL, run, u) == 0;
    return u->running ? 0 : -1;
}

void rtl_usb_stop(rtl_usb *u) {
    if (!u->running) return;
    atomic_store(&u->stopping, true);
    pthread_join(u->thread, NULL);
    u->running = false;
    // A block that never reported back may still be written to, so its memory is given up rather than used again.
    if (u->waiting > 0) u->lost = true;
    for (int k = 0; k < BLOCKS; k++) { if (!u->lost) free(u->blocks[k].bytes); u->blocks[k].bytes = NULL; }
}

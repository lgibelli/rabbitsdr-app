// The part of the libusb-1.0 programming interface that libairspyhf calls, written directly on
// Apple's IOKit. It exists so the app does not have to ship libusb (LGPL) and works inside the
// App Sandbox with only the com.apple.security.device.usb entitlement.
//
// Only what libairspyhf needs: one device type, control transfers and bulk IN streaming.

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/usb/IOUSBLib.h>
#include <mach/mach.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>

enum { AIRSPY_VID = 0x03EB, AIRSPY_PID = 0x800C };
enum { OK = 0, ERR_IO = -1, ERR_PARAM = -2, ERR_ACCESS = -3, ERR_NO_DEVICE = -4, ERR_NOT_FOUND = -5,
       ERR_BUSY = -6, ERR_TIMEOUT = -7, ERR_PIPE = -9, ERR_NO_MEM = -11 };
enum { XFER_COMPLETED, XFER_ERROR, XFER_TIMED_OUT, XFER_CANCELLED, XFER_STALL, XFER_NO_DEVICE, XFER_OVERFLOW };

typedef struct libusb_context { int unused; } libusb_context;

typedef struct libusb_device {
    io_service_t service;
    atomic_int refs;
    uint16_t vid, pid, release;
    uint8_t class_, subclass, protocol, manufacturer, product, serial, configs, speed;
} libusb_device;

typedef struct libusb_device_handle {
    libusb_device *dev;
    IOUSBDeviceInterface500 **device;
    IOUSBInterfaceInterface500 **interface;
    mach_port_t port;
    int device_open;
} libusb_device_handle;

// Layouts below are fixed by the libusb-1.0 ABI that libairspyhf was compiled against.
struct libusb_device_descriptor {
    uint8_t bLength, bDescriptorType; uint16_t bcdUSB;
    uint8_t bDeviceClass, bDeviceSubClass, bDeviceProtocol, bMaxPacketSize0;
    uint16_t idVendor, idProduct, bcdDevice;
    uint8_t iManufacturer, iProduct, iSerialNumber, bNumConfigurations;
};
struct libusb_transfer;
typedef void (*libusb_transfer_cb_fn)(struct libusb_transfer *);
struct libusb_transfer {
    libusb_device_handle *dev_handle; uint8_t flags; unsigned char endpoint, type; unsigned int timeout;
    int status; int length, actual_length; libusb_transfer_cb_fn callback; void *user_data;
    unsigned char *buffer; int num_iso_packets;
};

static libusb_context shared_context;

// Handles with a claimed interface, so the event loop knows which port to wait on.
static _Atomic(libusb_device_handle *) streaming;

// After an abort every queued transfer still reports back once. libairspyhf's event thread leaves
// after the first of those, so the rest must be collected before the next start, or they are
// mistaken for failures of the new stream.
static atomic_int outstanding;
static atomic_bool aborting, discarding;

static int map_error(IOReturn r) {
    switch (r) {
        case kIOReturnSuccess: case kIOReturnUnderrun: return OK;
        case kIOReturnNotOpen: case kIOReturnNoDevice: case kIOReturnNotResponding: return ERR_NO_DEVICE;
        case kIOReturnExclusiveAccess: return ERR_BUSY;
        case kIOReturnNotPermitted: case kIOReturnNotPrivileged: return ERR_ACCESS;
        case kIOUSBPipeStalled: return ERR_PIPE;
        case kIOUSBTransactionTimeout: case kIOReturnTimeout: return ERR_TIMEOUT;
        case kIOReturnBadArgument: return ERR_PARAM;
        default: return ERR_IO;
    }
}

int libusb_init(libusb_context **ctx) { if (ctx) *ctx = &shared_context; return OK; }
void libusb_exit(libusb_context *ctx) { (void)ctx; }

static long registry_number(io_service_t s, CFStringRef key) {
    long v = 0;
    CFTypeRef n = IORegistryEntryCreateCFProperty(s, key, kCFAllocatorDefault, 0);
    if (n && CFGetTypeID(n) == CFNumberGetTypeID()) CFNumberGetValue(n, kCFNumberLongType, &v);
    if (n) CFRelease(n);
    return v;
}

ssize_t libusb_get_device_list(libusb_context *ctx, libusb_device ***list) {
    (void)ctx;
    *list = NULL;
    CFMutableDictionaryRef match = IOServiceMatching("IOUSBHostDevice");
    if (!match) return ERR_NO_MEM;
    int vid = AIRSPY_VID, pid = AIRSPY_PID;
    CFNumberRef v = CFNumberCreate(NULL, kCFNumberIntType, &vid), p = CFNumberCreate(NULL, kCFNumberIntType, &pid);
    CFDictionarySetValue(match, CFSTR("idVendor"), v);
    CFDictionarySetValue(match, CFSTR("idProduct"), p);
    CFRelease(v); CFRelease(p);
    io_iterator_t it = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, match, &it) != kIOReturnSuccess) return ERR_IO;
    size_t n = 0;
    libusb_device **out = calloc(1, sizeof *out);
    for (io_service_t s; (s = IOIteratorNext(it));) {
        libusb_device *d = calloc(1, sizeof *d);
        libusb_device **grown = realloc(out, (n + 2) * sizeof *out);
        if (!d || !grown) { free(d); if (grown) out = grown; IOObjectRelease(s); break; }
        out = grown;
        d->service = s;
        atomic_init(&d->refs, 1);
        d->vid = (uint16_t)registry_number(s, CFSTR("idVendor"));
        d->pid = (uint16_t)registry_number(s, CFSTR("idProduct"));
        d->release = (uint16_t)registry_number(s, CFSTR("bcdDevice"));
        d->class_ = (uint8_t)registry_number(s, CFSTR("bDeviceClass"));
        d->subclass = (uint8_t)registry_number(s, CFSTR("bDeviceSubClass"));
        d->protocol = (uint8_t)registry_number(s, CFSTR("bDeviceProtocol"));
        d->manufacturer = (uint8_t)registry_number(s, CFSTR("iManufacturer"));
        d->product = (uint8_t)registry_number(s, CFSTR("iProduct"));
        d->serial = (uint8_t)registry_number(s, CFSTR("iSerialNumber"));
        d->configs = (uint8_t)registry_number(s, CFSTR("bNumConfigurations"));
        out[n++] = d;
        out[n] = NULL;
    }
    IOObjectRelease(it);
    *list = out;
    return (ssize_t)n;
}

static void unref(libusb_device *d) {
    if (d && atomic_fetch_sub(&d->refs, 1) == 1) { IOObjectRelease(d->service); free(d); }
}

void libusb_free_device_list(libusb_device **list, int unref_devices) {
    if (!list) return;
    if (unref_devices) for (size_t i = 0; list[i]; i++) unref(list[i]);
    free(list);
}

int libusb_get_device_descriptor(libusb_device *d, struct libusb_device_descriptor *out) {
    *out = (struct libusb_device_descriptor){
        .bLength = 18, .bDescriptorType = 1, .bcdUSB = 0x0200, .bDeviceClass = d->class_,
        .bDeviceSubClass = d->subclass, .bDeviceProtocol = d->protocol, .bMaxPacketSize0 = 64,
        .idVendor = d->vid, .idProduct = d->pid, .bcdDevice = d->release, .iManufacturer = d->manufacturer,
        .iProduct = d->product, .iSerialNumber = d->serial, .bNumConfigurations = d->configs };
    return OK;
}

// Opens the IOKit plug-in for a service and asks it for a typed interface.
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

int libusb_open(libusb_device *d, libusb_device_handle **out) {
    libusb_device_handle *h = calloc(1, sizeof *h);
    if (!h) return ERR_NO_MEM;
    h->device = query(d->service, kIOUSBDeviceUserClientTypeID, kIOUSBDeviceInterfaceID500);
    if (!h->device) { free(h); return ERR_ACCESS; }
    IOReturn r = (*h->device)->USBDeviceOpen(h->device);
    if (r != kIOReturnSuccess) { (*h->device)->Release(h->device); free(h); return map_error(r); }
    h->device_open = 1;
    h->dev = d;
    atomic_fetch_add(&d->refs, 1);
    *out = h;
    return OK;
}

int libusb_release_interface(libusb_device_handle *h, int number) {
    (void)number;
    if (!h->interface) return ERR_NOT_FOUND;
    libusb_device_handle *expected = h;
    atomic_compare_exchange_strong(&streaming, &expected, NULL);
    (*h->interface)->USBInterfaceClose(h->interface);
    (*h->interface)->Release(h->interface);
    h->interface = NULL;
    h->port = MACH_PORT_NULL;
    atomic_store(&outstanding, 0);   // closing the interface destroyed its port and its messages
    atomic_store(&aborting, false);
    return OK;
}

void libusb_close(libusb_device_handle *h) {
    if (!h) return;
    if (h->interface) libusb_release_interface(h, 0);
    if (h->device_open) (*h->device)->USBDeviceClose(h->device);
    (*h->device)->Release(h->device);
    unref(h->dev);
    free(h);
}

int libusb_set_configuration(libusb_device_handle *h, int configuration) {
    UInt8 current = 0;
    if ((*h->device)->GetConfiguration(h->device, &current) == kIOReturnSuccess && current == configuration) return OK;
    return map_error((*h->device)->SetConfiguration(h->device, (UInt8)configuration));
}

int libusb_claim_interface(libusb_device_handle *h, int number) {
    IOUSBFindInterfaceRequest any = { kIOUSBFindInterfaceDontCare, kIOUSBFindInterfaceDontCare,
                                      kIOUSBFindInterfaceDontCare, kIOUSBFindInterfaceDontCare };
    io_iterator_t it = 0;
    if ((*h->device)->CreateInterfaceIterator(h->device, &any, &it) != kIOReturnSuccess) return ERR_IO;
    int result = ERR_NOT_FOUND;
    for (io_service_t s; result == ERR_NOT_FOUND && (s = IOIteratorNext(it)); IOObjectRelease(s)) {
        IOUSBInterfaceInterface500 **i = query(s, kIOUSBInterfaceUserClientTypeID, kIOUSBInterfaceInterfaceID500);
        if (!i) continue;
        UInt8 n = 0xFF;
        (*i)->GetInterfaceNumber(i, &n);
        if (n != number) { (*i)->Release(i); continue; }
        IOReturn r = (*i)->USBInterfaceOpen(i);
        if (r == kIOReturnSuccess) r = (*i)->CreateInterfaceAsyncPort(i, &h->port);
        if (r != kIOReturnSuccess) { (*i)->USBInterfaceClose(i); (*i)->Release(i); result = map_error(r); continue; }
        h->interface = i;
        atomic_store(&streaming, h);
        result = OK;
    }
    IOObjectRelease(it);
    return result;
}

int libusb_set_interface_alt_setting(libusb_device_handle *h, int number, int alt) {
    (void)number;
    return h->interface ? map_error((*h->interface)->SetAlternateInterface(h->interface, (UInt8)alt)) : ERR_NOT_FOUND;
}

// What libairspyhf is told about a request. It compares the bytes that were moved as unsigned numbers. An error is less than
// nothing, so it would pass for very many, and the library would believe that it tuned. So where bytes were to be sent and
// weren't, nothing was moved. On Linux and Windows airspy_libusb.c does the same.
int airspy_request_result(uint8_t type, uint16_t length, int32_t result, uint32_t moved) {
    if (result == kIOReturnSuccess || result == kIOReturnUnderrun) return (int)moved;
    bool sends = (type & 0x80) == 0;
    return sends && length > 0 ? 0 : map_error(result);
}

int libusb_control_transfer(libusb_device_handle *h, uint8_t type, uint8_t request, uint16_t value, uint16_t index,
                            unsigned char *data, uint16_t length, unsigned int timeout) {
    IOUSBDevRequestTO r = { .bmRequestType = type, .bRequest = request, .wValue = value, .wIndex = index,
                            .wLength = length, .pData = data, .noDataTimeout = timeout, .completionTimeout = timeout };
    IOReturn k = (*h->device)->DeviceRequestTO(h->device, &r);
    return airspy_request_result(type, length, k, r.wLenDone);
}

int libusb_get_string_descriptor_ascii(libusb_device_handle *h, uint8_t index, unsigned char *out, int length) {
    unsigned char raw[255];
    if (!index || length < 1) return ERR_PARAM;
    int n = libusb_control_transfer(h, 0x80, 6, (uint16_t)(0x0300 | index), 0x0409, raw, sizeof raw, 1000);
    if (n < 2) return n < 0 ? n : ERR_IO;
    if (raw[0] < n) n = raw[0];
    int k = 0;
    for (int i = 2; i + 1 < n && k < length - 1; i += 2) out[k++] = raw[i + 1] ? '?' : raw[i];
    out[k] = 0;
    return k;
}

// IOKit names endpoints by pipe number; find the one with this address.
static UInt8 pipe_for(libusb_device_handle *h, unsigned char endpoint) {
    UInt8 count = 0;
    (*h->interface)->GetNumEndpoints(h->interface, &count);
    for (UInt8 p = 1; p <= count; p++) {
        UInt8 dir, num, kind, interval; UInt16 size;
        if ((*h->interface)->GetPipeProperties(h->interface, p, &dir, &num, &kind, &size, &interval) == kIOReturnSuccess
            && num == (endpoint & 0x0F) && (dir == kUSBIn) == ((endpoint & 0x80) != 0)) return p;
    }
    return 0;
}

int libusb_clear_halt(libusb_device_handle *h, unsigned char endpoint) {
    UInt8 p = h->interface ? pipe_for(h, endpoint) : 0;
    return p ? map_error((*h->interface)->ClearPipeStallBothEnds(h->interface, p)) : ERR_NOT_FOUND;
}

int libusb_submit_transfer(struct libusb_transfer *t);
struct libusb_transfer *libusb_alloc_transfer(int iso) { (void)iso; return calloc(1, sizeof(struct libusb_transfer)); }
void libusb_free_transfer(struct libusb_transfer *t) { free(t); }

// libairspyhf never hears of a transfer that failed. It would take itself for stopped, so airspyhf_stop would no longer
// end its threads, and one of them would still be waiting in memory that airspyhf_close gives back. When the next
// device gets the same memory, two threads take turns with the same samples and repeat old ones for ever. This way the
// samples just stop coming, which the app notices, and stopping works as usual.
static void completed(void *context, IOReturn result, void *bytes) {
    struct libusb_transfer *t = context;
    atomic_fetch_sub(&outstanding, 1);
    if (atomic_load(&discarding) || atomic_load(&aborting)) return;
    if (result != kIOReturnSuccess) return;
    t->actual_length = (int)(uintptr_t)bytes;
    if (t->actual_length != t->length) { libusb_submit_transfer(t); return; }   // a short one is no use to the library
    t->status = XFER_COMPLETED;
    t->callback(t);
}

// Waits up to `ms` for one completion and dispatches it. Returns a mach_msg result.
static kern_return_t receive(mach_port_t port, mach_msg_timeout_t ms) {
    union { mach_msg_header_t header; uint8_t bytes[1024]; } msg;
    msg.header.msgh_size = sizeof msg;
    msg.header.msgh_local_port = port;
    kern_return_t r = mach_msg(&msg.header, MACH_RCV_MSG | MACH_RCV_TIMEOUT, 0, sizeof msg, port, ms, MACH_PORT_NULL);
    if (r == MACH_MSG_SUCCESS) IODispatchCalloutFromMessage(NULL, &msg.header, NULL);
    return r;
}

int libusb_submit_transfer(struct libusb_transfer *t) {
    libusb_device_handle *h = t->dev_handle;
    if (!(t->endpoint & 0x80)) return ERR_PARAM;
    UInt8 p = h->interface ? pipe_for(h, t->endpoint) : 0;
    if (!p) return OK;   // the device has just gone; see `completed`
    if (atomic_load(&aborting)) {   // first submit after a stop
        atomic_store(&discarding, true);
        while (atomic_load(&outstanding) > 0 && receive(h->port, 200) == MACH_MSG_SUCCESS) {}
        atomic_store(&outstanding, 0);
        atomic_store(&discarding, false);
        atomic_store(&aborting, false);
    }
    atomic_fetch_add(&outstanding, 1);
    IOReturn r = (*h->interface)->ReadPipeAsync(h->interface, p, t->buffer, (UInt32)t->length, completed, t);
    if (r != kIOReturnSuccess) atomic_fetch_sub(&outstanding, 1);
    return OK;   // see `completed`
}

// Aborting a pipe cancels everything queued on it. libairspyhf only ever cancels all of them.
int libusb_cancel_transfer(struct libusb_transfer *t) {
    libusb_device_handle *h = t->dev_handle;
    UInt8 p = h && h->interface ? pipe_for(h, t->endpoint) : 0;
    if (!p) return ERR_NOT_FOUND;
    atomic_store(&aborting, true);
    return map_error((*h->interface)->AbortPipe(h->interface, p));
}

int libusb_handle_events_timeout_completed(libusb_context *ctx, struct timeval *tv, int *done) {
    (void)ctx;
    if (done && *done) return OK;
    libusb_device_handle *h = atomic_load(&streaming);
    mach_msg_timeout_t ms = tv ? (mach_msg_timeout_t)(tv->tv_sec * 1000 + tv->tv_usec / 1000) : 1000;
    if (!h || h->port == MACH_PORT_NULL) { usleep(1000 * (ms < 10 ? ms : 10)); return OK; }
    kern_return_t r = receive(h->port, ms);
    if (r != MACH_MSG_SUCCESS && r != MACH_RCV_TIMED_OUT) usleep(10000);
    return OK;   // see `completed`
}

int airspy_is_plugged_in(void) {
    libusb_device **list = NULL;
    ssize_t n = libusb_get_device_list(NULL, &list);
    if (n >= 0 && list) libusb_free_device_list(list, 1);
    return n > 0;
}

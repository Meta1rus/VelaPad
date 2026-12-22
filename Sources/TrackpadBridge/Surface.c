#include "TrackpadBridge.h"
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <math.h>
#include <os/lock.h>
#include <string.h>
#include <time.h>

// MultitouchSupport is a private macOS interface. Keep its ABI isolated here.
// We need only the contact phase and normalized location from a device report.
typedef struct {
    uint8_t prefix[20];
    int32_t phase;
    uint8_t reserved[8];
    float x, y;
    uint8_t tail[56];
} Contact;
_Static_assert(sizeof(Contact) == 96 && offsetof(Contact, x) == 32, "Unexpected contact layout");

typedef int (*Report)(CFTypeRef, const Contact *, int, double, int);
typedef struct {
    CFArrayRef (*list)(void);
    void (*observe)(CFTypeRef, Report);
    void (*forget)(CFTypeRef, Report);
    int (*start)(CFTypeRef, int);
    void (*stop)(CFTypeRef);
    Boolean (*running)(CFTypeRef);
} Driver;

static Driver driver;
static CFArrayRef devices;
enum { capacity = 16 };
static struct {
    CFTypeRef ref;
    bool started;
    int previous;
} surfaces[capacity];
static os_unfair_lock gate = OS_UNFAIR_LOCK_INIT;
static VPFrameHandler sink;
static uint64_t current;

static bool loadDriver(void) {
    // Stay loaded until process exit. Device callbacks may still be unwinding on stop.
    static void *image;
    if (!image) {
        image = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport",
                       RTLD_NOW | RTLD_LOCAL);
    }
    if (!image) return false;
    driver.list = dlsym(image, "MTDeviceCreateList");
    driver.observe = dlsym(image, "MTRegisterContactFrameCallback");
    driver.forget = dlsym(image, "MTUnregisterContactFrameCallback");
    driver.start = dlsym(image, "MTDeviceStart");
    driver.stop = dlsym(image, "MTDeviceStop");
    driver.running = dlsym(image, "MTDeviceIsRunning");
    return driver.list && driver.observe && driver.forget && driver.start && driver.stop && driver.running;
}

static int receive(unsigned slot, const Contact *reports, int size) {
    if (size < 0 || size > 16 || (!reports && size)) return 0;
    float xy[8] = {0};
    int count = size;
    if (size >= 4) {
        count = 0;
        for (int i = 0; i < size; i++) {
            // Phases 3 and 4 are landing and touching. Exclude hover and lift frames.
            const Contact *c = &reports[i];
            if (c->phase != 3 && c->phase != 4) continue;
            if (count < 4) {
                if (!isfinite(c->x) || !isfinite(c->y) || c->x < -0.05f || c->x > 1.05f ||
                    c->y < -0.05f || c->y > 1.05f) return 0;
                xy[2 * count] = c->x;
                xy[2 * count + 1] = c->y;
            }
            count++;
        }
    }

    // Ordinary typing, pointing and two-finger scrolling never wake the app's main thread.
    VPFrameHandler handler = NULL;
    os_unfair_lock_lock(&gate);
    uint64_t generation = current;
    if (surfaces[slot].ref) {
        if (count >= 4 || surfaces[slot].previous >= 4 ||
            (surfaces[slot].previous == 3 && count < 3)) {
            handler = sink;
        }
        surfaces[slot].previous = count;
    }
    os_unfair_lock_unlock(&gate);
    if (handler) {
        const double now = (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
        handler(generation, slot, now, count, count == 4 ? xy : NULL);
    }
    return 0;
}

// Bind each registration to a slot. The driver's opaque first argument doesn't
// have to be a pointer identical to the one returned by MTDeviceCreateList.
#define SURFACE(n) \
    static int surface##n(CFTypeRef device, const Contact *reports, int size, double time, int frame) { \
        return receive(n, reports, size); \
    }
SURFACE(0) SURFACE(1) SURFACE(2) SURFACE(3)
SURFACE(4) SURFACE(5) SURFACE(6) SURFACE(7)
SURFACE(8) SURFACE(9) SURFACE(10) SURFACE(11)
SURFACE(12) SURFACE(13) SURFACE(14) SURFACE(15)
#undef SURFACE
static const Report receivers[] = {
    surface0, surface1, surface2, surface3, surface4, surface5, surface6, surface7,
    surface8, surface9, surface10, surface11, surface12, surface13, surface14, surface15
};
_Static_assert(sizeof(receivers) / sizeof(*receivers) == capacity, "Missing trackpad callback");

void VPStopTrackpads(void) {
    os_unfair_lock_lock(&gate);
    sink = NULL;
    os_unfair_lock_unlock(&gate);
    if (!devices) return;
    for (unsigned i = 0; i < capacity; i++) {
        CFTypeRef device = surfaces[i].ref;
        if (!device) continue;
        driver.forget(device, receivers[i]);
        if (surfaces[i].started) driver.stop(device);
    }
    os_unfair_lock_lock(&gate);
    memset(surfaces, 0, sizeof(surfaces));
    os_unfair_lock_unlock(&gate);
    CFRelease(devices);
    devices = NULL;
}

int VPStartTrackpads(uint64_t generation, VPFrameHandler handler) {
    VPStopTrackpads();
    if (!handler || !loadDriver()) return -1;
    devices = driver.list();
    if (!devices) return 0;
    int attached = 0;
    CFIndex total = CFArrayGetCount(devices);
    for (CFIndex i = 0; i < total && attached < (int)capacity; i++) {
        CFTypeRef device = CFArrayGetValueAtIndex(devices, i);
        if (!device) continue;
        const bool shared = driver.running(device);
        driver.observe(device, receivers[attached]);
        const int status = shared ? 0 : driver.start(device, 0);
        if (status != 0 || !driver.running(device)) {
            driver.forget(device, receivers[attached]);
            if (!shared && status == 0) driver.stop(device);
            continue;
        }
        os_unfair_lock_lock(&gate);
        surfaces[attached].ref = device;
        surfaces[attached].started = !shared;
        os_unfair_lock_unlock(&gate);
        attached++;
    }
    os_unfair_lock_lock(&gate);
    current = generation;
    sink = handler;
    os_unfair_lock_unlock(&gate);
    if (attached == 0) VPStopTrackpads();
    return attached;
}

bool VPTrackpadsRunning(void) {
    if (!devices || !surfaces[0].ref) return false;
    for (unsigned i = 0; i < capacity && surfaces[i].ref; i++) {
        if (!driver.running(surfaces[i].ref)) return false;
    }
    return true;
}

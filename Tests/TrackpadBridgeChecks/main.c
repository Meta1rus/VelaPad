// Exercise the report parser without connecting to a physical device.
#include "../../Sources/TrackpadBridge/Surface.c"
#include <assert.h>

static int seen, calls;

static void accept(uint64_t version, uint32_t slot, double time, int count, const float *points) {
    assert(version == 42 && slot == 1 && time > 0);
    assert((points != NULL) == (count == 4));
    if (points) assert(points[0] == 0.1f && points[7] == 0.45f);
    seen = count;
    calls++;
}

int main(void) {
    CFTypeRef sensor = CFSTR("fixture");
    current = 42;
    surfaces[1].ref = sensor;
    sink = accept;
    Contact data[5] = {
        {.phase=3, .x=0.1f, .y=0.6f}, {.phase=4, .x=0.4f, .y=0.5f},
        {.phase=4, .x=0.5f, .y=0.4f}, {.phase=4, .x=0.6f, .y=0.45f},
        {.phase=5, .x=0.6f, .y=0.2f}
    };
    receivers[0](sensor, data, 4, 0, 0);
    receivers[1](sensor, data, 2, 0, 0);
    assert(!calls);
    receivers[1](NULL, data, 5, 0, 0);
    assert(seen == 4 && calls == 1);
    data[4].phase = 4;
    receivers[1](sensor, data, 5, 0, 0);
    assert(seen == 5 && calls == 2);
    receivers[1](sensor, NULL, 0, 0, 0);
    assert(seen == 0 && calls == 3);
    data[1].x = NAN;
    receivers[1](sensor, data, 4, 0, 0);
    receivers[1](sensor, NULL, 4, 0, 0);
    receivers[1](sensor, data, 30, 0, 0);
    assert(calls == 3);
    puts("PASS · trackpad report parsing and filtering");
}

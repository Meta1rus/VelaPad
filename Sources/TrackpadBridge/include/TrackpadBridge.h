#ifndef VELA_TRACKPAD_H
#define VELA_TRACKPAD_H

#include <stdint.h>
#include <stdbool.h>

// Coordinates are only supplied for four active contacts. Pointers are valid during
// the call only. Start and stop are serialized by the main thread.
typedef void (*VPFrameHandler)(uint64_t generation, uint32_t slot, double uptime,
                               int count, const float *xy);
int VPStartTrackpads(uint64_t generation, VPFrameHandler handler);
void VPStopTrackpads(void);
bool VPTrackpadsRunning(void);

#endif

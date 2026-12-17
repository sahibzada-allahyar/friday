#include <CoreGraphics/CoreGraphics.h>
static inline double idleSeconds(void) {
    return CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateHIDSystemState, kCGAnyInputEventType);
}

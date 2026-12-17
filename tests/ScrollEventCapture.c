#include "ScrollEventCapture.h"
#include <stdlib.h>

// Linked into the verification executable in place of the system posting symbol.
// Never forward to CGEventPost: tests must not inject desktop input.
static CGEventRef events[8192];
static int count;
void CGEventPost(CGEventTapLocation tap, CGEventRef event) {
    (void)tap;
    if (count == 8192) abort();
    events[count++] = CGEventCreateCopy(event);
}
void ScrollCaptureReset(void) {
    for (int i = 0; i < count; i++) CFRelease(events[i]);
    count = 0;
}
int ScrollCaptureCount(void) { return count; }
CGEventRef ScrollCaptureEvent(int index) {
    if (index < 0 || index >= count) abort();
    return events[index];
}

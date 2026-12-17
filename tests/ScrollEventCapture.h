#include <CoreGraphics/CoreGraphics.h>
void ScrollCaptureReset(void);
int ScrollCaptureCount(void);
CGEventRef ScrollCaptureEvent(int index) CF_RETURNS_NOT_RETAINED;

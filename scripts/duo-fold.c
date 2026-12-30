// Folds and turns an iPhone Duo simulator from inside it, as Device Hub's own controls do: simctl can't, and
// Xcode has an API for it only from 27.3 (XCUIHinge). The event is private and undocumented, described at
// https://foldhunt.com/guides/everything-your-agent-needs-for-iphone-duo/
// duo-fold hinge <degrees, 0 closed to 180 flat> | duo-fold orient <portrait, landscape-left...>
// then, to find the form that works: <double or integer> <client type, or -1 for the default> <sender, 0 for none> <provider>
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef CFTypeRef (*CreateEvent)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, const uint8_t *, CFIndex, uint32_t);
typedef CFTypeRef (*CreateClient)(CFAllocatorRef);
typedef CFTypeRef (*CreateTyped)(CFAllocatorRef, uint32_t, CFDictionaryRef);
typedef void (*Dispatch)(CFTypeRef, CFTypeRef);
typedef void (*SetSender)(CFTypeRef, uint64_t);

int main(int count, char **arguments) {
  if (count != 7) return 2;
  void *kit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW);
  CreateEvent createEvent = (CreateEvent)dlsym(kit, "IOHIDEventCreateVendorDefinedEvent");
  CreateClient createClient = (CreateClient)dlsym(kit, "IOHIDEventSystemClientCreate");
  CreateTyped createTyped = (CreateTyped)dlsym(kit, "IOHIDEventSystemClientCreateWithType");
  SetSender setSender = (SetSender)dlsym(kit, "IOHIDEventSetSenderID");
  Dispatch dispatch = (Dispatch)dlsym(kit, "IOHIDEventSystemClientDispatchEvent");
  if (!createEvent || !createClient || !createTyped || !setSender || !dispatch) { fprintf(stderr, "no IOHID functions\n"); return 1; }

  int isHinge = strcmp(arguments[1], "hinge") == 0;
  double degrees = atof(arguments[2]);
  int64_t whole = (int64_t)degrees;
  int isDouble = strcmp(arguments[3], "double") == 0, kind = atoi(arguments[4]);
  uint64_t sender = strtoull(arguments[5], NULL, 0);
  CFTypeRef value = isHinge ? (CFTypeRef)(isDouble ? CFNumberCreate(NULL, kCFNumberDoubleType, &degrees)
                                                   : CFNumberCreate(NULL, kCFNumberSInt64Type, &whole))
                            : (CFTypeRef)CFStringCreateWithCString(NULL, arguments[2], kCFStringEncodingUTF8);
  const void *keys[] = {CFSTR("provider"), CFSTR("source"), CFSTR("type"), CFSTR("value")};
  const void *values[] = {CFStringCreateWithCString(NULL, arguments[6], kCFStringEncodingUTF8),
                          isHinge ? CFSTR("hinge-slider-control") : CFSTR("orientation-picker-control"),
                          isHinge ? CFSTR("range") : CFSTR("enum"), value};
  CFDictionaryRef payload = CFDictionaryCreate(NULL, keys, values, 4, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
  CFDataRef data = CFPropertyListCreateData(NULL, payload, kCFPropertyListBinaryFormat_v1_0, 0, NULL);
  CFTypeRef client = kind < 0 ? createClient(NULL) : createTyped(NULL, (uint32_t)kind, NULL);
  CFTypeRef event = createEvent(NULL, mach_absolute_time(), 0xFF61, 0x5B, 0, CFDataGetBytePtr(data), CFDataGetLength(data), 0);
  if (!client || !event) { fprintf(stderr, "no client or event\n"); return 1; }
  if (sender) setSender(event, sender);
  dispatch(client, event);
  // It's sent in the background.
  CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1, false);
  printf("sent %s %s\n", arguments[1], arguments[2]);
}

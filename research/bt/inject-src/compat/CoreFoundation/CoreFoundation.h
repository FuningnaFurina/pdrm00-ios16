#ifndef SWEET_COMPAT_COREFOUNDATION_H
#define SWEET_COMPAT_COREFOUNDATION_H
#include <stdint.h>
#include <stddef.h>
/*
 * Opaque CoreFoundation types as used by libsweet-bt.dylib.  All calls are
 * bound at load time to the CoreFoundation.framework already loaded by
 * bluetoothd / BlueTool.
 */
typedef const void *CFTypeRef;
typedef CFTypeRef CFStringRef;
typedef CFTypeRef CFAllocatorRef;
typedef CFTypeRef CFBooleanRef;
typedef const void *CFDictionaryRef;
typedef void *CFMutableDictionaryRef;
extern const CFAllocatorRef kCFAllocatorDefault;
extern const CFBooleanRef kCFBooleanTrue;
extern CFStringRef __CFStringMakeConstantString(const char *cStr);
#define CFSTR(s) __CFStringMakeConstantString("" s "")
extern void CFRelease(CFTypeRef cf);
#endif

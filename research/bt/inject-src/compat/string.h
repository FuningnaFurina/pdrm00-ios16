#ifndef SWEET_COMPAT_STRING_H
#define SWEET_COMPAT_STRING_H
#include <stddef.h>
extern void *memcpy(void *dst, const void *src, size_t n);
extern void *memset(void *dst, int c, size_t n);
extern int strcmp(const char *a, const char *b);
extern int strncmp(const char *a, const char *b, size_t n);
extern size_t strlen(const char *s);
extern char *strstr(const char *haystack, const char *needle);
extern size_t strcspn(const char *s, const char *reject);
extern size_t strlcpy(char *dst, const char *src, size_t size);
#endif

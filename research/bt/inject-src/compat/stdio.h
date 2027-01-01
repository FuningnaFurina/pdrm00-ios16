#ifndef SWEET_COMPAT_STDIO_H
#define SWEET_COMPAT_STDIO_H
#include <stddef.h>
#include <stdarg.h>
extern int snprintf(char *str, size_t size, const char *format, ...);
extern int vsnprintf(char *str, size_t size, const char *format, va_list ap);
#endif

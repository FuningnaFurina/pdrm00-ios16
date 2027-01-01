#ifndef SWEET_COMPAT_STDLIB_H
#define SWEET_COMPAT_STDLIB_H
#include <stddef.h>
extern char *getenv(const char *name);
extern int setenv(const char *name, const char *value, int overwrite);
extern void exit(int status) __attribute__((noreturn));
#endif

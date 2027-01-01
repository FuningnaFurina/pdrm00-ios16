#ifndef SWEET_COMPAT_SYS_SYSCTL_H
#define SWEET_COMPAT_SYS_SYSCTL_H
#include <stddef.h>
extern int sysctlbyname(const char *name, void *oldp, size_t *oldlenp,
    void *newp, size_t newlen);
#endif

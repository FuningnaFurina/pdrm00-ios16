#ifndef SWEET_COMPAT_UNISTD_H
#define SWEET_COMPAT_UNISTD_H
#include <stddef.h>
typedef unsigned int uid_t;
typedef long ssize_t;
extern ssize_t write(int fd, const void *buf, size_t count);
extern int close(int fd);
extern int getpagesize(void);
extern const char *getprogname(void);
#endif

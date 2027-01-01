#ifndef SWEET_COMPAT_ERRNO_H
#define SWEET_COMPAT_ERRNO_H
/*
 * Darwin errno values (only the ones the injection code refers to).  The host
 * libc headers must not be used for an arm64-apple-ios target: they disagree
 * about errno numbers and struct layouts, so build-wsl.sh compiles with
 * -nostdinc and this directory first (plus clang's own freestanding headers).
 */
extern int *__error(void);
#define errno (*__error())

#define EPERM    1
#define ENOENT   2
#define EIO      5
#define E2BIG    7
#define ENOMEM  12
#define EBUSY   16
#define ENODEV  19
#define EINVAL  22
#define ENOTSUP 45
#define EOPNOTSUPP ENOTSUP
#endif

#ifndef SWEET_COMPAT_SYS_IOCTL_H
#define SWEET_COMPAT_SYS_IOCTL_H
/*
 * Darwin <sys/ioccom.h>: _IOWR('N', 3, struct ctl_info) is 0xc0644e03
 * (IOC_INOUT | sizeof(struct ctl_info) << 16 | 'N' << 8 | 3).  The SweetOS
 * kernel control ABI (0195) compares this request against CTLIOCGINFO.
 */
#define SWEET_IOC_IN        0x80000000UL
#define SWEET_IOC_OUT       0x40000000UL
#define SWEET_IOC_INOUT     (SWEET_IOC_IN | SWEET_IOC_OUT)
#define SWEET_IOCPARM_MASK  0x1fffUL
#define SWEET__IOC(inout, group, num, len) \
	((unsigned long)(inout) | (((unsigned long)(len) & SWEET_IOCPARM_MASK) << 16) | \
	    ((unsigned long)(group) << 8) | (unsigned long)(num))
#define _IOWR(g, n, t) SWEET__IOC(SWEET_IOC_INOUT, (g), (n), sizeof(t))
extern int ioctl(int fd, unsigned long request, ...);
#endif

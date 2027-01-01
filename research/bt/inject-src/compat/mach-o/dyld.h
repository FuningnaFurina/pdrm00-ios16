#ifndef SWEET_COMPAT_MACH_O_DYLD_H
#define SWEET_COMPAT_MACH_O_DYLD_H
#include <stdint.h>
#include <mach-o/loader.h>
extern uint32_t _dyld_image_count(void);
extern const struct mach_header *_dyld_get_image_header(uint32_t image_index);
#endif

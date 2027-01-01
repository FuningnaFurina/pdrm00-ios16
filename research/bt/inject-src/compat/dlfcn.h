#ifndef SWEET_COMPAT_DLFCN_H
#define SWEET_COMPAT_DLFCN_H
#define RTLD_DEFAULT ((void *)-2)
extern void *dlsym(void *handle, const char *symbol);
#endif

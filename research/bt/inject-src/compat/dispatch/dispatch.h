#ifndef SWEET_COMPAT_DISPATCH_H
#define SWEET_COMPAT_DISPATCH_H
typedef void *dispatch_queue_t;
extern char _dispatch_main_q;
static inline dispatch_queue_t dispatch_get_main_queue(void) { return (dispatch_queue_t)&_dispatch_main_q; }
extern void dispatch_main(void) __attribute__((noreturn));
#endif

#ifndef SWEET_COMPAT_MACH_MACH_H
#define SWEET_COMPAT_MACH_MACH_H
#include <stdint.h>
#include <stddef.h>
typedef unsigned int mach_port_t;
typedef int kern_return_t;
typedef uintptr_t vm_address_t;
typedef uintptr_t vm_size_t;
typedef int vm_prot_t;
typedef int boolean_t;
extern mach_port_t mach_task_self_;
#define mach_task_self() mach_task_self_
#define KERN_SUCCESS 0
#define TRUE 1
#define FALSE 0
#define VM_PROT_READ    1
#define VM_PROT_WRITE   2
#define VM_PROT_EXECUTE 4
#define VM_PROT_COPY    0x10
extern kern_return_t vm_protect(mach_port_t target_task, vm_address_t address,
    vm_size_t size, boolean_t set_maximum, vm_prot_t new_protection);
#endif

//
//  ax_physrw_mach.c
//  Platform adapter for ax_physrw_bootstrap.c — macOS / iOS only.
//
//  Each function here is the literal syscall the original issues at the VA
//  named in the comment. Nothing is emulated, nothing is faked: on a device
//  these are the same libsystem / Mach / IOSurface entry points Tips calls.
//
//  Key-name evidence:
//    "IOSurfaceAllocSize"     0x100eae190  decoded, verified with emu_decode.py
//    "IOSurfaceAddress"       0x100eae1d0  decoded, verified with emu_decode.py
//    "IOSurfaceMemoryRegion"  0x100eae0e0  22-byte decoder block at 0x100510d04
//    "PurpleGfxMem"           0x100eae103  13-byte decoder block at 0x100510bc0
//  The 0x100eae110/0x130/0x150 and 0x100eae1f0/0x210 copies the CF calls
//  actually reference are produced by the global string initialiser
//  (0x10053e7cc) and are the same three names; the mapping is INFERRED from
//  the two decoded local copies plus the CFNumber each one is paired with.
//
#include "ax_physrw_bootstrap.h"
#include "ax_krw.h"

#if defined(__APPLE__)

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/file.h>
#include <sys/syscall.h>
#include <sys/uio.h>
#include <unistd.h>

#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <mach/vm_statistics.h>

#include <CoreFoundation/CoreFoundation.h>
#include <IOSurface/IOSurface.h>

/* Private IOSurface SPI used by the original at 0x10051135c; it is exported by
 * IOSurface.framework but absent from the public SDK headers. */
extern kern_return_t IOSurfacePrefetchPages(IOSurfaceRef surface);

#if defined(__has_include)
#  if __has_include(<sys/fileport.h>)
#    include <sys/fileport.h>
#    define AX_HAS_FILEPORT_HEADER 1
#  endif
#endif
#if !defined(AX_HAS_FILEPORT_HEADER)
/* bsd/sys/fileport.h; exported by libsystem_kernel but not in the public SDK. */
extern int fileport_makeport(int fd, mach_port_t *portname);
extern int fileport_makefd(mach_port_name_t portname);
#endif

/* ------------------------------------------------------------------ */
/* BSD / libsystem                                                     */
/* ------------------------------------------------------------------ */

static int ax_mach_socket(int domain, int type, int protocol)
{
    return socket(domain, type, protocol);
}

static int ax_mach_fileport_makeport(int fd, uint32_t *port_out)
{
    mach_port_t port = MACH_PORT_NULL;
    int rc = fileport_makeport(fd, &port);
    if (rc == 0 && port_out) {
        *port_out = (uint32_t)port;
    }
    return rc;
}

static int ax_mach_close(int fd)
{
    return close(fd);
}

/* 0x100512750 / 0x1005127c8 — port name back to a usable fd. */
static int ax_mach_fileport_makefd(uint32_t port)
{
    return fileport_makefd((mach_port_name_t)port);
}

static int64_t ax_mach_syscall6(int64_t number, int64_t a1, int64_t a2, int64_t a3,
                                int64_t a4, int64_t a5, int64_t a6)
{
    return (int64_t)syscall((int)number, (long)a1, (long)a2, (long)a3, (long)a4,
                            (long)a5, (long)a6);
}

static int ax_mach_confstr(int name, char *buf, size_t len)
{
    size_t rc = confstr(name, buf, len);
    if (rc == 0 || rc > len) {
        return 0;
    }
    return (int)rc;
}

static uint32_t ax_mach_arc4random(void)
{
    return arc4random();
}

/* 0x10051070c: fopen(path, "w") + setvbuf(fp, NULL, _IONBF, 0).
 * The original leaves the FILE* in its frame; we close it right away because
 * the path is unlinked a few instructions later and the stream is never used
 * again (deviation D3, no effect on file existence). */
static int ax_mach_create_file(const char *path)
{
    FILE *fp = fopen(path, "w");
    if (!fp) {
        return -1;
    }
    setvbuf(fp, NULL, _IONBF, 0);
    fclose(fp);
    return 0;
}

static int ax_mach_open_rdwr(const char *path, int flags)
{
    return open(path, flags);
}

static int ax_mach_remove(const char *path)
{
    return remove(path);
}

static int ax_mach_fcntl_set(int fd, int cmd, int64_t arg)
{
    return fcntl(fd, cmd, (int)arg);
}

static int ax_mach_getpid(void)
{
    return getpid();
}

/* pwritev(fd, {src, len}, 1, offset) — the original builds a one-element iovec
 * at 0x101072670 and passes iovcnt = 1. */
static int64_t ax_mach_pwritev_one(int fd, const void *src, uint64_t len, uint64_t offset)
{
    struct iovec iov;
    iov.iov_base = (void *)(uintptr_t)src;
    iov.iov_len = (size_t)len;
    return (int64_t)pwritev(fd, &iov, 1, (off_t)offset);
}

static int64_t ax_mach_pread(int fd, void *dst, uint64_t len, uint64_t offset)
{
    return (int64_t)pread(fd, dst, (size_t)len, (off_t)offset);
}

static int ax_mach_usleep(uint32_t usec)
{
    return usleep(usec);
}

/* 0x100512774 — getsockopt(fd, 0x3a, 0x12, buf, &len). The kernel side of
 * this option is the darksword channel handshake; optlen is in/out. */
static int ax_mach_getsockopt_int(int fd, int level, int optname, void *optval,
                                  uint32_t *optlen)
{
    socklen_t len = optlen ? (socklen_t)*optlen : 0;
    int rc = getsockopt(fd, level, optname, optval, &len);
    if (optlen) {
        *optlen = (uint32_t)len;
    }
    return rc;
}

/* 0x1005129ec — setsockopt(fd, 0x3a, 0x12, &sa, 0x20), the read request. */
static int ax_mach_setsockopt_int(int fd, int level, int optname,
                                  const void *optval, uint32_t optlen)
{
    return setsockopt(fd, level, optname, optval, (socklen_t)optlen);
}

/* 0x1005124d8 — pwrite(fd, scratch, 0xf00, 0x4000). */
static int64_t ax_mach_pwrite(int fd, const void *src, uint64_t len,
                              uint64_t offset)
{
    return (int64_t)pwrite(fd, src, (size_t)len, (off_t)offset);
}

/* 0x1005124fc — preadv(fd, {map_base + 0x3f00, 0x1000}, 1, 0x3f00). */
static int64_t ax_mach_preadv_one(int fd, void *dst, uint64_t len,
                                  uint64_t offset)
{
    struct iovec iov;
    iov.iov_base = dst;
    iov.iov_len = (size_t)len;
    return (int64_t)preadv(fd, &iov, 1, (off_t)offset);
}

/* 0x1010622d8 is NULL unless the UI installs a progress hook; the original
 * calls it through blraaz only after a NULL check. */
static void ax_mach_progress(double fraction)
{
    (void)fraction;
}

/* ------------------------------------------------------------------ */
/* Mach                                                                */
/* ------------------------------------------------------------------ */

static int ax_mach_make_memory_entry_64(uint64_t *size_inout, uint64_t offset,
                                        uint32_t prot, uint32_t *object_out)
{
    memory_object_size_t size = (memory_object_size_t)*size_inout;
    mach_port_t object = MACH_PORT_NULL;
    kern_return_t kr = mach_make_memory_entry_64(mach_task_self(), &size,
                                                 (memory_object_offset_t)offset,
                                                 (vm_prot_t)prot, &object,
                                                 MACH_PORT_NULL);
    if (kr == KERN_SUCCESS && object_out) {
        *object_out = (uint32_t)object;
    }
    *size_inout = (uint64_t)size;
    return (int)kr;
}

static int ax_mach_vm_map(uint64_t *addr_inout, uint64_t size, uint64_t mask,
                          uint32_t flags, uint32_t object, uint64_t offset,
                          bool copy, uint32_t cur_prot, uint32_t max_prot,
                          uint32_t inheritance)
{
    mach_vm_address_t addr = (mach_vm_address_t)*addr_inout;
    kern_return_t kr = mach_vm_map(mach_task_self(), &addr, (mach_vm_size_t)size,
                                   (mach_vm_offset_t)mask, (int)flags,
                                   (mem_entry_name_port_t)object,
                                   (memory_object_offset_t)offset,
                                   (boolean_t)(copy ? 1 : 0),
                                   (vm_prot_t)cur_prot, (vm_prot_t)max_prot,
                                   (vm_inherit_t)inheritance);
    *addr_inout = (uint64_t)addr;
    return (int)kr;
}

static int ax_mach_port_deallocate(uint32_t port)
{
    return (int)mach_port_deallocate(mach_task_self(), (mach_port_t)port);
}

/* ------------------------------------------------------------------ */
/* IOSurface                                                           */
/* ------------------------------------------------------------------ */

static void *ax_mach_surface_create(uint64_t size, uint64_t address,
                                    const char *region)
{
    CFMutableDictionaryRef dict = CFDictionaryCreateMutable(
        kCFAllocatorDefault, 0, &kCFTypeDictionaryKeyCallBacks,
        &kCFTypeDictionaryValueCallBacks);
    if (!dict) {
        return NULL;
    }

    /* The original uses kCFNumberSInt32Type (4); SInt64 is used here so a
     * 64-bit IOSurfaceAddress cannot be truncated (deviation D2). */
    CFNumberRef size_num = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type,
                                          &size);
    if (size_num) {
        CFDictionarySetValue(dict, CFSTR("IOSurfaceAllocSize"), size_num);
        CFRelease(size_num);
    }

    if (address != 0) {
        CFNumberRef addr_num = CFNumberCreate(kCFAllocatorDefault,
                                              kCFNumberSInt64Type, &address);
        if (addr_num) {
            CFDictionarySetValue(dict, CFSTR("IOSurfaceAddress"), addr_num);
            CFRelease(addr_num);
        }
    }

    if (region) {
        CFStringRef region_str = CFStringCreateWithCString(
            kCFAllocatorDefault, region, kCFStringEncodingUTF8);
        if (region_str) {
            CFDictionarySetValue(dict, CFSTR("IOSurfaceMemoryRegion"), region_str);
            CFRelease(region_str);
        }
    }

    IOSurfaceRef surface = IOSurfaceCreate(dict);
    CFRelease(dict);
    return (void *)surface;
}

static void ax_mach_surface_prefetch(void *surface)
{
    if (surface) {
        IOSurfacePrefetchPages((IOSurfaceRef)surface);
    }
}

static void ax_mach_surface_release(void *surface)
{
    if (surface) {
        CFRelease((CFTypeRef)surface);
    }
}

static uint64_t ax_mach_surface_base_address(void *surface)
{
    if (!surface) {
        return 0;
    }
    return (uint64_t)(uintptr_t)IOSurfaceGetBaseAddress((IOSurfaceRef)surface);
}

/* ------------------------------------------------------------------ */
/* Table                                                               */
/* ------------------------------------------------------------------ */

static const ax_physrw_host_ops_t g_ax_physrw_platform_ops = {
    .socket = ax_mach_socket,
    .fileport_makeport = ax_mach_fileport_makeport,
    .close_fd = ax_mach_close,
    .syscall6 = ax_mach_syscall6,
    .confstr = ax_mach_confstr,
    .arc4random = ax_mach_arc4random,
    .create_file = ax_mach_create_file,
    .open_rdwr = ax_mach_open_rdwr,
    .remove_file = ax_mach_remove,
    .fcntl_set = ax_mach_fcntl_set,
    .getpid = ax_mach_getpid,
    .pwritev_one = ax_mach_pwritev_one,
    .pread = ax_mach_pread,
    .usleep = ax_mach_usleep,
    .mach_make_memory_entry_64 = ax_mach_make_memory_entry_64,
    .mach_vm_map = ax_mach_vm_map,
    .mach_port_deallocate = ax_mach_port_deallocate,
    .surface_create = ax_mach_surface_create,
    .surface_prefetch = ax_mach_surface_prefetch,
    .surface_release = ax_mach_surface_release,
    .surface_base_address = ax_mach_surface_base_address,
    .fileport_makefd = ax_mach_fileport_makefd,
    .getsockopt_int = ax_mach_getsockopt_int,
    .setsockopt_int = ax_mach_setsockopt_int,
    .pwrite = ax_mach_pwrite,
    .preadv_one = ax_mach_preadv_one,
    .progress = ax_mach_progress,
};

const ax_physrw_host_ops_t *ax_physrw_platform_ops(void)
{
    return &g_ax_physrw_platform_ops;
}

/* ------------------------------------------------------------------ */
/* KRW lock adapter — 0x100eadf10 / 0x100eadf50                        */
/* ------------------------------------------------------------------ */

static void ax_krw_platform_lock_cb(void *ctx)
{
    ax_krw_platform_lock_t *lock = (ax_krw_platform_lock_t *)ctx;
    if (lock) {
        pthread_mutex_lock(&lock->mutex);
    }
}

static void ax_krw_platform_unlock_cb(void *ctx)
{
    ax_krw_platform_lock_t *lock = (ax_krw_platform_lock_t *)ctx;
    if (lock) {
        pthread_mutex_unlock(&lock->mutex);
    }
}

static int ax_krw_platform_lock_fd_cb(void *ctx)
{
    ax_krw_platform_lock_t *lock = (ax_krw_platform_lock_t *)ctx;
    return lock ? lock->lock_fd : 0;
}

static int ax_krw_platform_flock_cb(int fd, int operation)
{
    return flock(fd, operation);
}

void ax_krw_platform_lock_init(ax_krw_platform_lock_t *lock, int lock_fd)
{
    if (!lock) {
        return;
    }
    pthread_mutex_init(&lock->mutex, NULL);
    lock->lock_fd = lock_fd;
}

void ax_krw_platform_lock_destroy(ax_krw_platform_lock_t *lock)
{
    if (!lock) {
        return;
    }
    pthread_mutex_destroy(&lock->mutex);
    lock->lock_fd = 0;
}

ax_krw_host_ops_t ax_krw_platform_ops(void)
{
    ax_krw_host_ops_t ops;
    memset(&ops, 0, sizeof(ops));
    ops.getsockopt_opt = ax_mach_getsockopt_int;
    ops.setsockopt_opt = ax_mach_setsockopt_int;
    ops.lock = ax_krw_platform_lock_cb;
    ops.unlock = ax_krw_platform_unlock_cb;
    ops.lock_fd = ax_krw_platform_lock_fd_cb;
    ops.flock_fn = ax_krw_platform_flock_cb;
    return ops;
}

#else /* !__APPLE__ */

/* Non-Apple builds link only ax_physrw_bootstrap.c; this translation unit
 * stays empty on purpose so the host tests never pull in Mach headers. */
typedef int ax_physrw_mach_translation_unit_t;

#endif /* __APPLE__ */

//
//  ax_papt.h
//  M017 — PAPT (physical address pointer table) translation.
//
//  Evidence chain (all from the target, none from third-party code):
//    * prefs  darksword.physical_read.layout.v11
//        paptCountSymbol   = 11214968 = 0xAB2078
//        paptRangesSymbol  = 11214976 = 0xAB2080
//        t1sz_boot         = 17
//        kernelPointerMask = 0xFFFFFFFF00000000
//        imageRanges       = 4 used slots (kernel image physical ranges)
//    * struct layout read out of the 22B83 kernelcache consumers:
//        VA->PA  0x86e4774
//        PA->VA  0x86e4918
//      entry = { u64 pa; u64 va; u32 pages; u32 pad; }  (24 bytes)
//      coverage = [va, va + pages * 0x4000)
//
//  This module is deliberately independent of any exploit: it only needs a
//  kernel-read callback, so it can be unit-tested on the host with a fake map.
//
#ifndef AX_PAPT_H
#define AX_PAPT_H

#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/* 22B83 offsets, relative to the kernel __TEXT base. */
#define AX_PAPT_OFF_COUNT   0xAB2078ull
#define AX_PAPT_OFF_RANGES  0xAB2080ull

#define AX_PAPT_ENTRY_SIZE  24u
#define AX_PAPT_PAGE_SHIFT  14u
#define AX_PAPT_PAGE_SIZE   (1ull << AX_PAPT_PAGE_SHIFT)
#define AX_PAPT_MAX_ENTRIES 0x10000u
#define AX_PAPT_CACHE_SLOTS 64u

/* Reads len bytes of kernel VA into buf. Returns false on failure. */
typedef bool (*ax_kread_fn)(void *ctx, uint64_t kva, void *buf, uint32_t len);

typedef struct {
    uint64_t pa;
    uint64_t va;
    uint32_t pages;
    uint32_t pad;
} ax_papt_entry_t;

typedef struct {
    uint64_t kernel_base;                 /* runtime KASLR base (__TEXT) */
    uint64_t count_ptr;                   /* *(base + 0xAB2078) */
    uint64_t ranges_ptr;                  /* *(base + 0xAB2080) */
    uint32_t count;                       /* u32 at count_ptr */
    uint32_t cached;                      /* entries resident in `entry` */
    ax_papt_entry_t entry[AX_PAPT_CACHE_SLOTS];
    ax_kread_fn kread;
    void *kread_ctx;
} ax_papt_t;

/* True when p looks like a kernel pointer (top 16 bits set). */
bool ax_papt_kva_ok(uint64_t p);

/* Resolve both pointers, read the count, cache the leading entries.
 * Returns false and leaves the struct zeroed on any validation failure
 * (bad base, non-kernel pointer, count out of range, unreadable header).
 * A well-formed header whose entry array cannot be read still returns true
 * with cached == 0; callers that need translation must treat that as "no
 * translation available", because every lookup will fail. */
bool ax_papt_load(ax_papt_t *p, uint64_t kernel_base,
                  ax_kread_fn kread, void *kread_ctx);

/* VA -> PA. Returns false when the VA is not covered. */
bool ax_papt_vtophys(const ax_papt_t *p, uint64_t va, uint64_t *pa);

/* PA -> VA. Returns false when the PA is not covered. */
bool ax_papt_phys_to_kva(const ax_papt_t *p, uint64_t pa, uint64_t *va);

/* Read one entry by index, using the cache when possible. */
bool ax_papt_entry_at(const ax_papt_t *p, uint32_t idx, ax_papt_entry_t *out);

#ifdef __cplusplus
}
#endif

#endif /* AX_PAPT_H */

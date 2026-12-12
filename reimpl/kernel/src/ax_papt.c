//
//  ax_papt.c
//  M017 — PAPT translation, reconstructed from the target.
//
//  The original caches this structure in
//  darksword.physical_read.layout.v11 (sptm=True) after the first successful
//  bring-up, so every later launch translates VA<->PA without touching the
//  race-based bootstrap again. That is the property this module reproduces.
//
#include "ax_papt.h"

#include <string.h>

bool ax_papt_kva_ok(uint64_t p)
{
    /* The target's kernelPointerMask is 0xFFFFFFFF00000000: every kernel
     * pointer has the top 16 bits set. Anything else is a user address or a
     * corrupt read, and must never be dereferenced. */
    return (p & 0xFFFF000000000000ull) == 0xFFFF000000000000ull;
}

bool ax_papt_entry_at(const ax_papt_t *p, uint32_t idx, ax_papt_entry_t *out)
{
    if (!p || !out || !p->kread || idx >= p->count) {
        return false;
    }
    if (idx < p->cached) {
        *out = p->entry[idx];
        return true;
    }
    uint8_t raw[AX_PAPT_ENTRY_SIZE];
    uint64_t where = p->ranges_ptr + (uint64_t)idx * AX_PAPT_ENTRY_SIZE;
    if (!p->kread(p->kread_ctx, where, raw, sizeof(raw))) {
        return false;
    }
    memcpy(&out->pa, raw + 0, sizeof(uint64_t));
    memcpy(&out->va, raw + 8, sizeof(uint64_t));
    memcpy(&out->pages, raw + 16, sizeof(uint32_t));
    memcpy(&out->pad, raw + 20, sizeof(uint32_t));
    return true;
}

bool ax_papt_load(ax_papt_t *p, uint64_t kernel_base,
                  ax_kread_fn kread, void *kread_ctx)
{
    if (!p) {
        return false;
    }
    memset(p, 0, sizeof(*p));
    if (!kread || !ax_papt_kva_ok(kernel_base)) {
        return false;
    }
    p->kernel_base = kernel_base;
    p->kread = kread;
    p->kread_ctx = kread_ctx;

    if (!kread(kread_ctx, kernel_base + AX_PAPT_OFF_COUNT,
               &p->count_ptr, sizeof(uint64_t)) ||
        !kread(kread_ctx, kernel_base + AX_PAPT_OFF_RANGES,
               &p->ranges_ptr, sizeof(uint64_t))) {
        memset(p, 0, sizeof(*p));
        return false;
    }
    if (!ax_papt_kva_ok(p->count_ptr) || !ax_papt_kva_ok(p->ranges_ptr)) {
        memset(p, 0, sizeof(*p));
        return false;
    }

    uint32_t n = 0;
    if (!kread(kread_ctx, p->count_ptr, &n, sizeof(n))) {
        memset(p, 0, sizeof(*p));
        return false;
    }
    if (n == 0 || n > AX_PAPT_MAX_ENTRIES) {
        memset(p, 0, sizeof(*p));
        return false;
    }
    p->count = n;

    /* Cache a *prefix* only. The cache is indexed by table index, so skipping
     * a malformed entry in the middle would silently shift every entry after
     * it; stopping at the first bad one keeps idx == table index for the whole
     * cached window. Anything past `cached` is re-read on demand. */
    uint32_t want = n < AX_PAPT_CACHE_SLOTS ? n : AX_PAPT_CACHE_SLOTS;
    for (uint32_t i = 0; i < want; i++) {
        ax_papt_entry_t e;
        if (!ax_papt_entry_at(p, i, &e)) {
            break;
        }
        if (!ax_papt_kva_ok(e.va) || e.pages == 0) {
            break;
        }
        if ((e.va & (AX_PAPT_PAGE_SIZE - 1)) != 0) {
            break;
        }
        p->entry[i] = e;
        p->cached = i + 1;
    }
    return true;
}

static bool ax_papt_entry_covers_va(const ax_papt_entry_t *e, uint64_t va,
                                    uint64_t *pa)
{
    if (!ax_papt_kva_ok(e->va) || e->pages == 0) {
        return false;
    }
    /* A kernel VA that is not page aligned cannot be the base of a run of
     * pages; treat such an entry as corrupt instead of translating off it. */
    if ((e->va & (AX_PAPT_PAGE_SIZE - 1)) != 0) {
        return false;
    }
    uint64_t span = (uint64_t)e->pages << AX_PAPT_PAGE_SHIFT;
    if (span == 0) {
        return false;
    }
    if (va < e->va || va - e->va >= span) {
        return false;
    }
    *pa = e->pa + (va - e->va);
    return true;
}

bool ax_papt_vtophys(const ax_papt_t *p, uint64_t va, uint64_t *pa)
{
    if (!p || !pa || p->count == 0) {
        return false;
    }
    for (uint32_t i = 0; i < p->count; i++) {
        ax_papt_entry_t e;
        if (!ax_papt_entry_at(p, i, &e)) {
            return false;
        }
        if (ax_papt_entry_covers_va(&e, va, pa)) {
            return true;
        }
    }
    return false;
}

bool ax_papt_phys_to_kva(const ax_papt_t *p, uint64_t pa, uint64_t *va)
{
    if (!p || !va || p->count == 0) {
        return false;
    }
    for (uint32_t i = 0; i < p->count; i++) {
        ax_papt_entry_t e;
        if (!ax_papt_entry_at(p, i, &e)) {
            return false;
        }
        if (!ax_papt_kva_ok(e.va) || e.pages == 0) {
            continue;
        }
        if ((e.va & (AX_PAPT_PAGE_SIZE - 1)) != 0) {
            continue;
        }
        uint64_t span = (uint64_t)e.pages << AX_PAPT_PAGE_SHIFT;
        if (span == 0) {
            continue;
        }
        if (pa >= e.pa && pa - e.pa < span) {
            *va = e.va + (pa - e.pa);
            return true;
        }
    }
    return false;
}

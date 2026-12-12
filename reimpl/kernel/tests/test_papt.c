//
//  test_papt.c
//  Host test for the PAPT translation model (M017).
//
//      clang -O1 -Wall -Wextra -Werror -I reimpl/kernel/include \
//          -o build/test_papt \
//          reimpl/kernel/src/ax_papt.c reimpl/kernel/tests/test_papt.c
//      ./build/test_papt
//
//  No kernel, no exploit: a fake VA space backs a fake kread callback, and the
//  table is laid out exactly the way the 22B83 kernelcache stores it.
//
#include <stdio.h>
#include <string.h>

#include "ax_papt.h"

/* A kernel base that passes ax_papt_kva_ok() and has room for the two header
 * pointers at +0xAB2078 / +0xAB2080. */
#define FAKE_BASE   0xFFFFFFF007004000ull
#define FAKE_SIZE   0x00C00000ull

/* Where the header pointers themselves live (inside the fake image). */
#define HDR_COUNT_OFF   0xAB2078ull
#define HDR_RANGES_OFF  0xAB2080ull

/* Where the header pointers point to. */
#define TAB_COUNT_OFF   0x00B00000ull
#define TAB_RANGES_OFF  0x00B00100ull

static uint8_t gFake[FAKE_SIZE];
static int gChecks;

#define CHECK(cond) do { \
    gChecks++; \
    if (!(cond)) { \
        fprintf(stderr, "FAIL %s:%d  %s\n", __FILE__, __LINE__, #cond); \
        return 1; \
    } \
} while (0)

typedef struct {
    uint64_t base;
    uint64_t size;
    uint8_t *mem;
} fake_va_t;

static bool fake_kread(void *ctx, uint64_t kva, void *buf, uint32_t len)
{
    fake_va_t *f = (fake_va_t *)ctx;
    if (!f || !buf) {
        return false;
    }
    if (kva < f->base) {
        return false;
    }
    uint64_t off = kva - f->base;
    if (off > f->size || (uint64_t)len > f->size - off) {
        return false;
    }
    memcpy(buf, f->mem + off, len);
    return true;
}

static void put64(uint64_t off, uint64_t v)
{
    memcpy(gFake + off, &v, sizeof(v));
}

static void put32(uint64_t off, uint32_t v)
{
    memcpy(gFake + off, &v, sizeof(v));
}

static void put_entry(uint32_t idx, uint64_t pa, uint64_t va, uint32_t pages)
{
    uint64_t at = TAB_RANGES_OFF + (uint64_t)idx * AX_PAPT_ENTRY_SIZE;
    put64(at + 0, pa);
    put64(at + 8, va);
    put32(at + 16, pages);
    put32(at + 20, 0);
}

/* Four entries with deliberate holes between the runs:
 *   [0x100000, 0x200000)  -> pa 0x80000000, 0x40 pages
 *   [0x300000, 0x380000)  -> pa 0x81000000, 0x08 pages
 *   [0x400000, 0x440000)  -> pa 0x82000000, 0x04 pages
 *   [0x500000, 0x540000)  -> pa 0x83000000, 0x02 pages
 */
static void fake_reset(fake_va_t *f)
{
    memset(gFake, 0, sizeof(gFake));
    f->base = FAKE_BASE;
    f->size = FAKE_SIZE;
    f->mem = gFake;

    put64(HDR_COUNT_OFF, FAKE_BASE + TAB_COUNT_OFF);
    put64(HDR_RANGES_OFF, FAKE_BASE + TAB_RANGES_OFF);
    put32(TAB_COUNT_OFF, 4);

    put_entry(0, 0x80000000ull, FAKE_BASE + 0x100000ull, 0x40);
    put_entry(1, 0x81000000ull, FAKE_BASE + 0x300000ull, 0x08);
    put_entry(2, 0x82000000ull, FAKE_BASE + 0x400000ull, 0x04);
    put_entry(3, 0x83000000ull, FAKE_BASE + 0x500000ull, 0x02);
}

static int test_kva_ok(void)
{
    CHECK(ax_papt_kva_ok(0xFFFFFFF007004000ull));
    CHECK(ax_papt_kva_ok(0xFFFF000000000000ull));
    CHECK(!ax_papt_kva_ok(0x0000000100000000ull));   /* app address */
    CHECK(!ax_papt_kva_ok(0x0000FFFF00000000ull));   /* top 16 bits clear */
    CHECK(!ax_papt_kva_ok(0));
    CHECK(!ax_papt_kva_ok(0x7FFFFFFFFFFFFFFFull));
    return 0;
}

static int test_translate(void)
{
    fake_va_t f;
    fake_reset(&f);

    ax_papt_t p;
    CHECK(ax_papt_load(&p, FAKE_BASE, fake_kread, &f));
    CHECK(p.count == 4);
    CHECK(p.cached == 4);
    CHECK(p.count_ptr == FAKE_BASE + TAB_COUNT_OFF);
    CHECK(p.ranges_ptr == FAKE_BASE + TAB_RANGES_OFF);
    CHECK(p.kernel_base == FAKE_BASE);

    /* entry lookup by index */
    ax_papt_entry_t e;
    CHECK(ax_papt_entry_at(&p, 2, &e));
    CHECK(e.pa == 0x82000000ull);
    CHECK(e.va == FAKE_BASE + 0x400000ull);
    CHECK(e.pages == 4);
    CHECK(!ax_papt_entry_at(&p, 4, &e));   /* == count, out of range */

    /* first byte of a run */
    uint64_t pa = 0;
    CHECK(ax_papt_vtophys(&p, FAKE_BASE + 0x100000ull, &pa));
    CHECK(pa == 0x80000000ull);

    /* last byte of a run */
    CHECK(ax_papt_vtophys(&p, FAKE_BASE + 0x1FFFFFull, &pa));
    CHECK(pa == 0x800FFFFFull);

    /* one past the end of run 0 lands in the hole, not in run 1 */
    CHECK(!ax_papt_vtophys(&p, FAKE_BASE + 0x200000ull, &pa));

    /* second run, offset inside */
    CHECK(ax_papt_vtophys(&p, FAKE_BASE + 0x312345ull, &pa));
    CHECK(pa == 0x81012345ull);

    /* below the first run */
    CHECK(!ax_papt_vtophys(&p, FAKE_BASE + 0x0FFFFFull, &pa));

    /* non-kernel VA never translates */
    CHECK(!ax_papt_vtophys(&p, 0x0000000100000000ull, &pa));

    /* PA -> VA round trip */
    uint64_t va = 0;
    CHECK(ax_papt_phys_to_kva(&p, 0x80000000ull + 0x1234ull, &va));
    CHECK(va == FAKE_BASE + 0x101234ull);
    CHECK(ax_papt_phys_to_kva(&p, 0x83000000ull + 0x7FFFull, &va));
    CHECK(va == FAKE_BASE + 0x507FFFull);
    /* PA in a hole */
    CHECK(!ax_papt_phys_to_kva(&p, 0x80500000ull, &va));
    /* PA past every run */
    CHECK(!ax_papt_phys_to_kva(&p, 0x90000000ull, &va));

    /* NULL arguments */
    CHECK(!ax_papt_vtophys(NULL, FAKE_BASE + 0x100000ull, &pa));
    CHECK(!ax_papt_vtophys(&p, FAKE_BASE + 0x100000ull, NULL));
    CHECK(!ax_papt_phys_to_kva(NULL, 0x80000000ull, &va));
    CHECK(!ax_papt_entry_at(&p, 0, NULL));
    return 0;
}

static int test_bad_header(void)
{
    fake_va_t f;
    ax_papt_t p;
    uint64_t pa = 0;

    /* count == 0 */
    fake_reset(&f);
    put32(TAB_COUNT_OFF, 0);
    memset(&p, 0x5A, sizeof(p));
    CHECK(!ax_papt_load(&p, FAKE_BASE, fake_kread, &f));
    CHECK(p.count == 0 && p.cached == 0 && p.kread == NULL);

    /* count above the sanity ceiling */
    fake_reset(&f);
    put32(TAB_COUNT_OFF, AX_PAPT_MAX_ENTRIES + 1);
    CHECK(!ax_papt_load(&p, FAKE_BASE, fake_kread, &f));

    /* count exactly at the ceiling is accepted */
    fake_reset(&f);
    put32(TAB_COUNT_OFF, AX_PAPT_MAX_ENTRIES);
    for (uint32_t i = 0; i < AX_PAPT_CACHE_SLOTS; i++) {
        put_entry(i,
                  0x80000000ull + (uint64_t)i * 0x01000000ull,
                  FAKE_BASE + 0x100000ull + (uint64_t)i * 0x10000ull,
                  1);
    }
    CHECK(ax_papt_load(&p, FAKE_BASE, fake_kread, &f));
    CHECK(p.count == AX_PAPT_MAX_ENTRIES);
    CHECK(p.cached == AX_PAPT_CACHE_SLOTS);

    /* count pointer is a user address -> refused, never dereferenced */
    fake_reset(&f);
    put64(HDR_COUNT_OFF, 0x0000000100000000ull);
    CHECK(!ax_papt_load(&p, FAKE_BASE, fake_kread, &f));

    /* ranges pointer is null -> refused */
    fake_reset(&f);
    put64(HDR_RANGES_OFF, 0);
    CHECK(!ax_papt_load(&p, FAKE_BASE, fake_kread, &f));

    /* ranges pointer points outside the mapped image: the header is still
     * well formed, so the load succeeds with an empty cache and every
     * translation fails. Callers see this as cached == 0. */
    fake_reset(&f);
    put64(HDR_RANGES_OFF, FAKE_BASE + FAKE_SIZE);
    CHECK(ax_papt_load(&p, FAKE_BASE, fake_kread, &f));
    CHECK(p.cached == 0);
    CHECK(!ax_papt_vtophys(&p, FAKE_BASE + 0x100000ull, &pa));

    /* kernel base is a user address */
    fake_reset(&f);
    CHECK(!ax_papt_load(&p, 0x0000000100000000ull, fake_kread, &f));

    /* no kread callback */
    CHECK(!ax_papt_load(&p, FAKE_BASE, NULL, &f));
    CHECK(!ax_papt_load(NULL, FAKE_BASE, fake_kread, &f));
    return 0;
}

static int test_malformed_entry(void)
{
    fake_va_t f;
    ax_papt_t p;

    /* Entry 2 is not page aligned: the cache must stop at 2 (prefix), the
     * entry must stay visible by index, and it must not translate. */
    fake_reset(&f);
    put_entry(2, 0x82000000ull, FAKE_BASE + 0x400008ull, 0x04);
    CHECK(ax_papt_load(&p, FAKE_BASE, fake_kread, &f));
    CHECK(p.count == 4);
    CHECK(p.cached == 2);

    ax_papt_entry_t e;
    CHECK(ax_papt_entry_at(&p, 2, &e));
    CHECK(e.va == FAKE_BASE + 0x400008ull);

    uint64_t pa = 0;
    CHECK(!ax_papt_vtophys(&p, FAKE_BASE + 0x400008ull, &pa));
    /* the entries after the bad one are still reachable via live reads */
    CHECK(ax_papt_vtophys(&p, FAKE_BASE + 0x500000ull, &pa));
    CHECK(pa == 0x83000000ull);

    /* pages == 0 is equally unusable */
    fake_reset(&f);
    put_entry(1, 0x81000000ull, FAKE_BASE + 0x300000ull, 0);
    CHECK(ax_papt_load(&p, FAKE_BASE, fake_kread, &f));
    CHECK(p.cached == 1);
    CHECK(!ax_papt_vtophys(&p, FAKE_BASE + 0x300000ull, &pa));

    /* a kread failure past the cached window aborts the lookup, it does not
     * silently answer with a stale entry */
    fake_reset(&f);
    put32(TAB_COUNT_OFF, 0x100);            /* more entries than the image has */
    put64(HDR_RANGES_OFF, FAKE_BASE + FAKE_SIZE - 8);
    CHECK(ax_papt_load(&p, FAKE_BASE, fake_kread, &f));
    CHECK(p.cached == 0);
    CHECK(!ax_papt_vtophys(&p, FAKE_BASE + 0x100000ull, &pa));
    return 0;
}

int main(void)
{
    if (test_kva_ok() != 0) {
        return 1;
    }
    if (test_translate() != 0) {
        return 1;
    }
    if (test_bad_header() != 0) {
        return 1;
    }
    if (test_malformed_entry() != 0) {
        return 1;
    }
    printf("test_papt: %d checks passed\n", gChecks);
    return 0;
}

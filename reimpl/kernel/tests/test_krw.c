//
//  test_krw.c
//  Host test for the KRW layer (M011 step 1).
//
//  A flat buffer plays the role of kernel virtual memory.  The socket pair is
//  mocked with the exact ABI the original uses:
//    setsockopt(stage_fd, 58, 18, {addr,0,0,0}, 32)   -> latch target
//    getsockopt(payload_fd, 58, 18, buf, &len)        -> read at target
//    setsockopt(payload_fd, 58, 18, buf, 32)          -> write at target
//  Every check below corresponds to one branch in the disassembly notes.
//
#include <stdio.h>
#include <string.h>

#include "ax_krw.h"

static int gChecks;
static void *gMock;

#define CHECK(cond) do { \
    gChecks++; \
    if (!(cond)) { \
        fprintf(stderr, "FAIL %s:%d  %s\n", __FILE__, __LINE__, #cond); \
        return 1; \
    } \
} while (0)

enum {
    MOCK_MEM_BYTES = 0x200000,
    MOCK_STAGE_FD = 7,
    MOCK_PAYLOAD_FD = 9,
    MOCK_LOCK_FD = 11
};

typedef struct {
    uint8_t  mem[MOCK_MEM_BYTES];
    uint64_t base;
    uint64_t staged;
    int      stage_sets;
    int      payload_sets;
    int      gets;
    int      locks;
    int      unlocks;
    int      flocks;
    int      lock_fd_value;
    int      fail_get_at;      /* 1-based, -1 = never                    */
    int      short_get_at;     /* 1-based, -1 = never                    */
    int      fail_set_at;      /* 1-based, -1 = never                    */
    uint32_t last_stage_len;
    uint64_t last_stage[4];
    uint32_t last_set_len;
    uint32_t last_get_len;
} mock_t;

static int mock_offset(mock_t *m, uint64_t addr, uint64_t len, size_t *out)
{
    if (addr < m->base) {
        return -1;
    }
    uint64_t off = addr - m->base;
    if (off > MOCK_MEM_BYTES || len > MOCK_MEM_BYTES - off) {
        return -1;
    }
    *out = (size_t)off;
    return 0;
}

static int mock_getsockopt(int fd, int level, int optname, void *optval,
                           uint32_t *optlen)
{
    mock_t *m = (mock_t *)gMock;
    size_t off;
    uint32_t want;

    if (fd != MOCK_PAYLOAD_FD || level != AX_KRW_SO_LEVEL ||
        optname != AX_KRW_SO_OPTNAME || !optval || !optlen) {
        return -1;
    }
    m->gets++;
    if (m->fail_get_at == m->gets) {
        return -1;
    }

    want = *optlen;
    if (want == 0 || want > AX_KRW_CHUNK) {
        return -1;
    }
    if (mock_offset(m, m->staged, want, &off) != 0) {
        return -1;
    }
    memcpy(optval, m->mem + off, want);
    if (m->short_get_at == m->gets) {
        *optlen = want - 1;
    } else {
        *optlen = want;
    }
    m->last_get_len = *optlen;
    return 0;
}

static int mock_setsockopt(int fd, int level, int optname, const void *optval,
                           uint32_t optlen)
{
    mock_t *m = (mock_t *)gMock;
    size_t off;

    if (level != AX_KRW_SO_LEVEL || optname != AX_KRW_SO_OPTNAME || !optval) {
        return -1;
    }

    if (fd == MOCK_STAGE_FD) {
        if (optlen != 32) {
            return -1;
        }
        m->stage_sets++;
        memcpy(m->last_stage, optval, 32);
        m->last_stage_len = optlen;
        m->staged = m->last_stage[0];
        return 0;
    }

    if (fd == MOCK_PAYLOAD_FD) {
        m->payload_sets++;
        if (m->fail_set_at == m->payload_sets) {
            return -1;
        }
        if (optlen != AX_KRW_CHUNK) {
            return -1;
        }
        if (mock_offset(m, m->staged, optlen, &off) != 0) {
            return -1;
        }
        memcpy(m->mem + off, optval, optlen);
        m->last_set_len = optlen;
        return 0;
    }

    return -1;
}

static void mock_lock(void *ctx)
{
    ((mock_t *)ctx)->locks++;
}

static void mock_unlock(void *ctx)
{
    ((mock_t *)ctx)->unlocks++;
}

static int mock_lock_fd(void *ctx)
{
    return ((mock_t *)ctx)->lock_fd_value;
}

static int mock_flock(int fd, int op)
{
    mock_t *m = (mock_t *)gMock;
    if (fd != MOCK_LOCK_FD || (op != AX_KRW_LOCK_EX && op != AX_KRW_LOCK_UN)) {
        return -1;
    }
    m->flocks++;
    return 0;
}

static void mock_init(mock_t *m)
{
    memset(m, 0, sizeof(*m));
    m->base = 0xFFFFFE0000000000ull;
    m->fail_get_at = -1;
    m->short_get_at = -1;
    m->fail_set_at = -1;
    m->lock_fd_value = MOCK_LOCK_FD;
    gMock = m;
}

static void mock_put64(mock_t *m, uint64_t addr, uint64_t value)
{
    size_t off = 0;
    if (mock_offset(m, addr, 8, &off) == 0) {
        memcpy(m->mem + off, &value, 8);
    }
}

static uint64_t mock_get64(mock_t *m, uint64_t addr)
{
    size_t off = 0;
    uint64_t value = 0;
    if (mock_offset(m, addr, 8, &off) == 0) {
        memcpy(&value, m->mem + off, 8);
    }
    return value;
}

static ax_krw_host_ops_t mock_ops(void)
{
    ax_krw_host_ops_t ops;
    memset(&ops, 0, sizeof(ops));
    ops.getsockopt_opt = mock_getsockopt;
    ops.setsockopt_opt = mock_setsockopt;
    ops.lock = mock_lock;
    ops.unlock = mock_unlock;
    ops.lock_fd = mock_lock_fd;
    ops.flock_fn = mock_flock;
    return ops;
}

static void mock_krw(ax_krw_t *krw, mock_t *m)
{
    ax_krw_host_ops_t ops = mock_ops();
    ax_krw_state_init(krw, &ops, m);
    krw->fd_stage = MOCK_STAGE_FD;
    krw->fd_payload = MOCK_PAYLOAD_FD;
}

/* ------------------------------------------------------------------ */

static int test_stage_addr(void)
{
    mock_t m;
    ax_krw_t krw;

    mock_init(&m);
    mock_krw(&krw, &m);

    /* User-space address: original raises, here it reports. */
    CHECK(ax_krw_stage_addr(&krw, 0x100004000ull, 0) ==
          AX_KRW_ERR_INVALID_ADDRESS);
    CHECK(m.stage_sets == 0);
    CHECK(krw.invalid_addresses == 1);

    /* Boundary: exactly 0xFFFFFDFFFFFFFFFF is still rejected. */
    CHECK(ax_krw_stage_addr(&krw, AX_KRW_LAST_USER_ADDRESS, 0) ==
          AX_KRW_ERR_INVALID_ADDRESS);
    CHECK(m.stage_sets == 0);

    /* First kernel address passes and lands as {addr,0,0,0}. */
    CHECK(ax_krw_stage_addr(&krw, 0xFFFFFE0000000000ull, 0) == AX_KRW_OK);
    CHECK(m.stage_sets == 1);
    CHECK(m.last_stage[0] == 0xFFFFFE0000000000ull);
    CHECK(m.last_stage[1] == 0);
    CHECK(m.last_stage[2] == 0);
    CHECK(m.last_stage[3] == 0);
    CHECK(m.last_stage_len == 32);

    /* tag == 0 only; a mismatching non-zero tag is rejected. */
    CHECK(ax_krw_stage_addr(&krw, 0xFFFFFE0000000100ull, 0x1ff) ==
          AX_KRW_ERR_INVALID_ADDRESS);
    CHECK(m.stage_sets == 1);

    /* Matching tag bits pass: (addr ^ tag) & tag == 0. */
    CHECK(ax_krw_stage_addr(&krw, 0xFFFFFE00000001ffull, 0x1ff) == AX_KRW_OK);
    CHECK(m.stage_sets == 2);

    CHECK(m.locks == 0); /* stage_addr never takes the mutex itself */
    return 0;
}

static int test_read_chunk(void)
{
    mock_t m;
    ax_krw_t krw;
    uint8_t buf[0x20];
    uint64_t addr = 0xFFFFFE0000010000ull;
    int i;

    mock_init(&m);
    mock_krw(&krw, &m);
    for (i = 0; i < 0x20; i++) {
        m.mem[0x10000 + i] = (uint8_t)(0xa0 + i);
    }

    /* len == 0 and len > 0x20: no staging, no socket call. */
    CHECK(ax_krw_read_chunk(&krw, addr, buf, 0) == AX_KRW_ERR_ARG);
    CHECK(ax_krw_read_chunk(&krw, addr, buf, 0x21) == AX_KRW_ERR_ARG);
    CHECK(m.stage_sets == 0);
    CHECK(m.gets == 0);

    /* 1..0x20 are accepted. */
    memset(buf, 0, sizeof(buf));
    CHECK(ax_krw_read_chunk(&krw, addr, buf, 1) == AX_KRW_OK);
    CHECK(buf[0] == 0xa0);
    CHECK(m.stage_sets == 1);
    CHECK(m.gets == 1);

    memset(buf, 0, sizeof(buf));
    CHECK(ax_krw_read_chunk(&krw, addr, buf, 0x20) == AX_KRW_OK);
    CHECK(buf[0] == 0xa0 && buf[0x1f] == 0xbf);
    CHECK(m.last_get_len == 0x20);

    /* Locking order: mutex + flock wrap every accepted chunk. */
    /* The two rejected lengths also take the mutex: 0x10050e364 runs first. */
    CHECK(m.locks == 4 && m.unlocks == 4);
    CHECK(m.flocks == 4); /* EX + UN per chunk */

    /* Socket failure surfaces as ERR_SOCKOPT. */
    m.fail_get_at = m.gets + 1;
    CHECK(ax_krw_read_chunk(&krw, addr, buf, 8) == AX_KRW_ERR_SOCKOPT);
    CHECK(krw.sockopt_failures == 1);
    return 0;
}

static int test_read_batch(void)
{
    mock_t m;
    ax_krw_t krw;
    uint8_t buf[0x60];
    uint64_t page = 0xFFFFFE0000020000ull;
    uint64_t addr = page + 0x3ff0; /* 0x10 left in the page */
    int i;

    mock_init(&m);
    mock_krw(&krw, &m);
    for (i = 0; i < 0x60; i++) {
        m.mem[0x20000 + 0x3ff0 + i] = (uint8_t)i;
    }

    memset(buf, 0xee, sizeof(buf));
    CHECK(ax_krw_read(&krw, addr, buf, 0x50) == AX_KRW_OK);
    CHECK(buf[0] == 0x00 && buf[0xf] == 0x0f);
    CHECK(buf[0x10] == 0x10 && buf[0x4f] == 0x4f);
    /* Chunks: 0x10 (page tail), 0x20, 0x20. */
    CHECK(m.gets == 3);

    /* Zero length does nothing at all. */
    CHECK(ax_krw_read(&krw, addr, buf, 0) == AX_KRW_OK);
    CHECK(m.gets == 3);

    /* Fixed-width helpers. */
    mock_put64(&m, page, 0x1122334455667788ull);
    CHECK(ax_krw_read64(&krw, page) == 0x1122334455667788ull);
    CHECK(ax_krw_read32(&krw, page) == 0x55667788u);
    CHECK(ax_krw_read16(&krw, page) == 0x7788u);
    return 0;
}

static int test_read8loop(void)
{
    mock_t m;
    ax_krw_t krw;
    uint8_t buf[0x14];
    uint64_t addr = 0xFFFFFE0000030000ull;
    int i;

    mock_init(&m);
    mock_krw(&krw, &m);
    for (i = 0; i < 0x20; i++) {
        m.mem[0x30000 + i] = (uint8_t)(0x40 + i);
    }

    memset(buf, 0, sizeof(buf));
    CHECK(ax_krw_read8loop(&krw, addr, buf, 0x14) == AX_KRW_OK);
    CHECK(buf[0] == 0x40 && buf[7] == 0x47);
    CHECK(buf[8] == 0x48 && buf[0x13] == 0x53);
    /* Three 8-byte reads, even though the last one only copies 4 bytes. */
    CHECK(m.gets == 3);
    return 0;
}

static int test_read_tag(void)
{
    mock_t m;
    ax_krw_t krw;
    uint8_t buf[0x40];
    uint64_t addr = 0xFFFFFE0000040000ull;
    int i;

    mock_init(&m);
    mock_krw(&krw, &m);
    for (i = 0; i < 0x40; i++) {
        m.mem[0x40000 + i] = (uint8_t)i;
    }

    memset(buf, 0xee, sizeof(buf));
    CHECK(ax_krw_read_tag(&krw, addr, buf, 0x40, 0));
    CHECK(buf[0] == 0 && buf[0x3f] == 0x3f);
    CHECK(m.gets == 2);

    /* Short read: whole buffer is zeroed and the call reports failure. */
    memset(buf, 0xee, sizeof(buf));
    m.short_get_at = m.gets + 1;
    CHECK(!ax_krw_read_tag(&krw, addr, buf, 0x40, 0));
    for (i = 0; i < 0x40; i++) {
        CHECK(buf[i] == 0);
    }
    CHECK(krw.last_status == AX_KRW_ERR_SHORT_READ);

    /* NULL / zero length are rejected before any socket call. */
    CHECK(!ax_krw_read_tag(&krw, addr, NULL, 8, 0));
    CHECK(!ax_krw_read_tag(&krw, addr, buf, 0, 0));
    return 0;
}

static int test_write_chunk(void)
{
    mock_t m;
    ax_krw_t krw;
    uint8_t buf[0x20];
    uint64_t addr = 0xFFFFFE0000050000ull;
    int i;

    mock_init(&m);
    mock_krw(&krw, &m);
    for (i = 0; i < 0x20; i++) {
        buf[i] = (uint8_t)(0x10 + i);
    }

    CHECK(ax_krw_write_chunk(&krw, addr, buf) == AX_KRW_OK);
    for (i = 0; i < 0x20; i++) {
        CHECK(m.mem[0x50000 + i] == (uint8_t)(0x10 + i));
    }
    CHECK(m.last_set_len == 0x20);
    CHECK(krw.write_chunks == 1);

    /* Payload write failure surfaces. */
    m.fail_set_at = m.payload_sets + 1;
    CHECK(ax_krw_write_chunk(&krw, addr, buf) == AX_KRW_ERR_SOCKOPT);
    return 0;
}

static int test_write_rmw(void)
{
    mock_t m;
    ax_krw_t krw;
    uint64_t addr = 0xFFFFFE0000060000ull;
    uint8_t value[8] = {1, 2, 3, 4, 5, 6, 7, 8};
    int i;

    mock_init(&m);
    mock_krw(&krw, &m);
    for (i = 0; i < 0x40; i++) {
        m.mem[0x60000 + i] = 0xcc;
    }

    CHECK(ax_krw_write64(&krw, addr + 8, 0x0807060504030201ull) == AX_KRW_OK);
    CHECK(mock_get64(&m, addr + 8) == 0x0807060504030201ull);
    /* Neighbours untouched: the window was read first. */
    CHECK(mock_get64(&m, addr) == 0xccccccccccccccccull);
    CHECK(mock_get64(&m, addr + 0x10) == 0xccccccccccccccccull);

    CHECK(ax_krw_write32(&krw, addr + 0x18, 0xdeadbeefu) == AX_KRW_OK);
    CHECK(m.mem[0x60018] == 0xef && m.mem[0x6001b] == 0xde);
    CHECK(m.mem[0x6001c] == 0xcc);

    CHECK(ax_krw_write16(&krw, addr + 0x1e, 0x1234u) == AX_KRW_OK);
    CHECK(m.mem[0x6001e] == 0x34 && m.mem[0x6001f] == 0x12);

    /* len == 0 rewrites the unchanged window (original does the same). */
    {
        int before = m.payload_sets;
        CHECK(ax_krw_write_chunk_rmw(&krw, addr, value, 0) == AX_KRW_OK);
        CHECK(m.payload_sets == before + 1);
        CHECK(mock_get64(&m, addr) == 0xccccccccccccccccull);
    }

    /* len > 0x20 is a no-op. */
    {
        int before = m.payload_sets;
        CHECK(ax_krw_write_chunk_rmw(&krw, addr, value, 0x21) == AX_KRW_ERR_ARG);
        CHECK(m.payload_sets == before);
    }
    return 0;
}

static int test_write_rmw_page_tail(void)
{
    mock_t m;
    ax_krw_t krw;
    uint64_t page = 0xFFFFFE0000070000ull;
    uint64_t addr = page + 0x3fff;
    uint8_t value[8] = {9, 9, 9, 9, 9, 9, 9, 9};

    mock_init(&m);
    mock_krw(&krw, &m);
    memset(m.mem + 0x70000 + 0x3fe0, 0xcc, 0x20);

    CHECK(ax_krw_write_chunk_rmw(&krw, addr, value, 8) == AX_KRW_OK);
    /* skew = 0x20 - 8 = 0x18, base = 0x3fe7, target sits at +0x18. */
    CHECK(m.last_stage[0] == page + 0x3fe7);
    CHECK(m.mem[0x70000 + 0x3fff] == 9);
    CHECK(m.mem[0x70000 + 0x3fe7] == 0xcc);
    return 0;
}

static int test_write_batch(void)
{
    mock_t m;
    ax_krw_t krw;
    uint8_t buf[0x40];
    uint64_t addr = 0xFFFFFE0000080000ull;
    int i;

    mock_init(&m);
    mock_krw(&krw, &m);
    for (i = 0; i < 0x40; i++) {
        buf[i] = (uint8_t)(0x80 + i);
    }

    /* len < 0x20: whole call is a silent no-op. */
    CHECK(ax_krw_write(&krw, addr, buf, 0x1f) == AX_KRW_OK);
    CHECK(m.payload_sets == 0);

    /* Exactly 0x20: one full chunk. */
    CHECK(ax_krw_write(&krw, addr, buf, 0x20) == AX_KRW_OK);
    CHECK(m.payload_sets == 1);
    CHECK(m.mem[0x80000] == 0x80 && m.mem[0x8001f] == 0x9f);

    /* 0x28: one full chunk + tail anchored at addr + 8. */
    for (i = 0; i < 0x40; i++) {
        m.mem[0x80000 + i] = 0xcc;
    }
    CHECK(ax_krw_write(&krw, addr, buf, 0x28) == AX_KRW_OK);
    CHECK(m.mem[0x80000] == 0x80 && m.mem[0x8001f] == 0x9f);
    CHECK(m.mem[0x80020] == 0xa0 && m.mem[0x80027] == 0xa7);
    CHECK(m.mem[0x80028] == 0xcc);
    /* Tail window base = addr + 0x28 - 0x20 = addr + 8. */
    CHECK(m.last_stage[0] == addr + 8);
    return 0;
}

static int test_write_loop_and_masked(void)
{
    mock_t m;
    ax_krw_t krw;
    uint8_t buf[0x30];
    uint64_t addr = 0xFFFFFE0000090000ull;
    int i;

    mock_init(&m);
    mock_krw(&krw, &m);
    for (i = 0; i < 0x30; i++) {
        buf[i] = (uint8_t)(0x30 + i);
    }

    CHECK(ax_krw_write_loop(&krw, addr, buf, 0x30) == AX_KRW_OK);
    CHECK(m.mem[0x90000] == 0x30 && m.mem[0x9002f] == 0x5f);

    for (i = 0; i < 0x30; i++) {
        m.mem[0x90000 + i] = 0xcc;
    }
    CHECK(ax_krw_write_masked(&krw, addr, buf, 0x13) == AX_KRW_OK);
    CHECK(m.mem[0x90000] == 0x30 && m.mem[0x9000f] == 0x3f);
    CHECK(m.mem[0x90010] == 0x40 && m.mem[0x90012] == 0x42);
    CHECK(m.mem[0x90013] == 0xcc); /* byte after the tail stays */
    return 0;
}

static int test_init_and_scan(void)
{
    mock_t m;
    ax_krw_t krw;
    uint64_t kernel = 0xFFFFFE0000100000ull;
    uint64_t found = 0;
    uint64_t derived;

    mock_init(&m);
    mock_krw(&krw, &m);

    /* Wrong magic -> false. */
    mock_put64(&m, kernel, 0x1122334455667788ull);
    CHECK(!ax_krw_init(&krw, MOCK_STAGE_FD, MOCK_PAYLOAD_FD, kernel, 0));
    CHECK(krw.last_status == AX_KRW_ERR_MAGIC);

    /* Right magic -> true and slots populated. */
    mock_put64(&m, kernel, AX_KRW_MACH_HEADER_ARM64);
    CHECK(ax_krw_init(&krw, MOCK_STAGE_FD, MOCK_PAYLOAD_FD, kernel, 0x55));
    CHECK(krw.fd_stage == MOCK_STAGE_FD);
    CHECK(krw.fd_payload == MOCK_PAYLOAD_FD);
    CHECK(krw.kernel_base == kernel);
    CHECK(krw.kernel_base_aux == 0x55);

    /* Zero base never touches the slots. */
    CHECK(!ax_krw_init(&krw, 1, 2, 0, 0));

    /* Scan walks backwards in 0x4000 steps and stops on the header. */
    krw.kernel_base = 0;
    CHECK(ax_krw_scan_kernel_base(&krw, kernel + 0x8000, 0x10, &found));
    CHECK(found == kernel);
    CHECK(krw.kernel_base == kernel);

    /* Exhausted budget -> NOT_FOUND. */
    krw.kernel_base = 0;
    CHECK(!ax_krw_scan_kernel_base(&krw, kernel - 0x4000, 2, &found));
    CHECK(krw.last_status == AX_KRW_ERR_NOT_FOUND);

    /* kread_base = *(u64*)(slot + off + 8) - off. */
    {
        uint8_t slot[0x40];
        memset(slot, 0, sizeof(slot));
        mock_put64(&m, kernel, 0); /* keep the buffer deterministic */
        {
            uint64_t value = kernel + 0x1234 + 0x20;
            memcpy(slot + 0x20 + 8, &value, 8);
        }
        derived = ax_krw_derive_kread_base(slot, 0x20);
        CHECK(derived == kernel + 0x1234);
    }
    return 0;
}

static int test_physrw_adapter(void)
{
    ax_physrw_host_ops_t physrw;
    ax_krw_host_ops_t ops;

    memset(&physrw, 0, sizeof(physrw));
    physrw.getsockopt_int = mock_getsockopt;
    physrw.setsockopt_int = mock_setsockopt;

    ax_krw_ops_from_physrw(&ops, &physrw);
    CHECK(ops.getsockopt_opt == mock_getsockopt);
    CHECK(ops.setsockopt_opt == mock_setsockopt);
    CHECK(ops.lock == NULL);
    CHECK(ops.flock_fn == NULL);
    return 0;
}

/* 0x10050de84..0x10050dfd4 — orchestrator flag patch. */
static int test_patch_flags(void)
{
    mock_t m;
    ax_krw_t krw;
    uint64_t proc;
    uint64_t kread;
    const uint32_t f = 0x22c;   /* 0x1010d8f68 on 22B83 */
    const uint32_t t = 0x150;   /* 0x1010d8f5c on 22B83 */

    mock_init(&m);
    mock_krw(&krw, &m);
    proc = m.base + 0x10000;
    kread = m.base + 0x18000;

    /* Either pointer zero -> failure epilogue, nothing written. */
    krw.kread_base = 0;
    CHECK(ax_krw_patch_flags(&krw, proc, f, t) == AX_KRW_ERR_NOT_READY);
    krw.kread_base = kread;
    CHECK(ax_krw_patch_flags(&krw, 0, f, t) == AX_KRW_ERR_NOT_READY);
    CHECK(m.payload_sets == 0);

    /* Normal path: both fields get the addend, the tail word is cleared. */
    mock_put64(&m, proc + f, 0x1122334455667788ull);
    mock_put64(&m, kread + f, 0x0102030405060708ull);
    mock_put64(&m, proc + f + 8, 0xAAAAAAAAAAAAAAAAull);
    mock_put64(&m, kread + f + 8, 0xBBBBBBBBBBBBBBBBull);
    mock_put64(&m, kread + t, 0x1111111111111111ull);
    mock_put64(&m, kread + t + 8, 0xDEADBEEFDEADBEEFull);
    mock_put64(&m, kread + t + 16, 0x2222222222222222ull);

    CHECK(ax_krw_patch_flags(&krw, proc, f, t) == AX_KRW_OK);
    CHECK(mock_get64(&m, proc + f) ==
          0x1122334455667788ull + AX_KRW_FLAG_ADDEND);
    CHECK(mock_get64(&m, kread + f) ==
          0x0102030405060708ull + AX_KRW_FLAG_ADDEND);
    CHECK(mock_get64(&m, proc + f + 8) == 0xAAAAAAAAAAAAAAAAull);
    CHECK(mock_get64(&m, kread + f + 8) == 0xBBBBBBBBBBBBBBBBull);
    CHECK(mock_get64(&m, kread + t) == 0x1111111111111111ull);
    CHECK(mock_get64(&m, kread + t + 8) == 0);
    CHECK(mock_get64(&m, kread + t + 16) == 0x2222222222222222ull);
    CHECK(m.payload_sets == 3);   /* three 8-byte RMW writes            */
    CHECK(m.gets == 5);           /* two field reads + three RMW reads  */

    /* A failing first write leaves the second object untouched. */
    mock_init(&m);
    mock_krw(&krw, &m);
    proc = m.base + 0x10000;
    kread = m.base + 0x18000;
    krw.kread_base = kread;
    mock_put64(&m, proc + f, 0);
    mock_put64(&m, kread + f, 0x42);
    m.fail_set_at = 1;
    CHECK(ax_krw_patch_flags(&krw, proc, f, t) == AX_KRW_ERR_SOCKOPT);
    CHECK(mock_get64(&m, kread + f) == 0x42);

    /* The addend is a plain 64-bit add, not a bitwise OR. */
    CHECK(AX_KRW_FLAG_ADDEND == 0x0000100100001001ull);
    return 0;
}

int main(void)
{
    if (test_stage_addr() != 0) return 1;
    if (test_read_chunk() != 0) return 1;
    if (test_read_batch() != 0) return 1;
    if (test_read8loop() != 0) return 1;
    if (test_read_tag() != 0) return 1;
    if (test_write_chunk() != 0) return 1;
    if (test_write_rmw() != 0) return 1;
    if (test_write_rmw_page_tail() != 0) return 1;
    if (test_write_batch() != 0) return 1;
    if (test_write_loop_and_masked() != 0) return 1;
    if (test_init_and_scan() != 0) return 1;
    if (test_physrw_adapter() != 0) return 1;
    if (test_patch_flags() != 0) return 1;

    printf("test_krw: %d checks passed\n", gChecks);
    return 0;
}

//
//  test_physrw_bootstrap.c
//  Host test for the physrw bootstrap chain (M011 step 0).
//
//  Everything Mach/BSD is mocked through ax_physrw_host_ops_t, including a
//  tiny file model so the OVERWRITE trick is exercised end to end:
//    pwritev copies map[0x3f00 .. 0x4f00) into file[0x3f00 .. 0x4f00)
//    pread  copies file[0x4000 .. 0x4f00) back into the read-back buffer
//  The canary planted at map_base + 0x4000 therefore has to travel through
//  the file object to be seen again, exactly like the original.
//
#include <stdio.h>
#include <string.h>

#include "ax_physrw_bootstrap.h"

static int gChecks;

#define CHECK(cond) do { \
    gChecks++; \
    if (!(cond)) { \
        fprintf(stderr, "FAIL %s:%d  %s\n", __FILE__, __LINE__, #cond); \
        return 1; \
    } \
} while (0)

enum {
    AX_MOCK_MAP_BYTES = 0x10000,
    AX_MOCK_FILE_BYTES = 0x5000,
    AX_MOCK_LOG_MAX = 64,
    AX_MOCK_TOKEN_COUNT = 8
};

typedef enum {
    LOG_CONFSTR = 0,
    LOG_CREATE_FILE,
    LOG_OPEN,
    LOG_REMOVE,
    LOG_FCNTL,
    LOG_CLOSE,
    LOG_SOCKET,
    LOG_FILEPORT,
    LOG_SYSCALL,
    LOG_PWRITEV,
    LOG_PREAD,
    LOG_USLEEP,
    LOG_MAP,
    LOG_MEM_ENTRY,
    LOG_SURFACE_CREATE,
    LOG_SURFACE_PREFETCH,
    LOG_SURFACE_RELEASE,
    LOG_PORT_DEALLOC,
    LOG_MAKEFD,
    LOG_GETSOCKOPT,
    LOG_SETSOCKOPT,
    LOG_PWRITE,
    LOG_PREADV,
    LOG_PROGRESS
} mock_log_t;

typedef struct {
    /* behaviour switches */
    int socket_ret;
    int fileport_ret;
    int map_ret;
    int mem_entry_ret;
    int open_fail_index;   /* -1 = never fail */
    int create_fail_index; /* -1 = never fail, 1-based */
    int pread_mode;        /* 0 = echo file, 1 = never match, 2 = short read */
    int makefd_ret;        /* 0 = succeed, else that error code           */
    int makefd_fail_at;    /* -1 = never, 1-based call index              */
    int getsockopt_ret;    /* 0 = succeed                                 */
    uint64_t getsockopt_probe; /* value written back through optval      */

    /* call counters */
    int confstr_calls;
    int create_calls;
    int open_calls;
    int remove_calls;
    int fcntl_calls;
    int close_calls;
    int socket_calls;
    int fileport_calls;
    int syscall_calls;
    int pwritev_calls;
    int pread_calls;
    int usleep_calls;
    int map_calls;
    int mem_entry_calls;
    int dealloc_calls;
    int surface_created;
    int surface_released;
    int surface_prefetched;
    int surface_n;
    int makefd_calls;
    int getsockopt_calls;
    int setsockopt_calls;
    int pwrite_calls;
    int preadv_calls;
    int progress_calls;

    /* recorded arguments */
    char opened_paths[4][AX_PHYSRW_TEMP_PATH_MAX];
    int socket_args[3];
    int64_t syscall_args[7];
    uint64_t map_size;
    uint32_t map_flags;
    uint64_t map_addr_in;
    uint32_t map_object;
    uint64_t mem_entry_size;
    uint64_t mem_entry_offset;
    uint32_t mem_entry_prot;
    uint64_t pwritev_offset;
    uint64_t pwritev_len;
    const void *pwritev_src;
    uint64_t pread_offset;
    uint64_t pread_len;
    uint64_t surface_sizes[8];
    char surface_regions[8][32];
    uint32_t dealloc_ports[8];
    uint32_t last_port;
    uint64_t leaked_ptr;
    double last_progress;
    int last_makefd_port;
    uint32_t last_getsockopt_len;
    uint64_t last_pwrite_offset;
    uint64_t last_pwrite_len;
    uint64_t last_preadv_offset;
    uint64_t last_preadv_len;

    mock_log_t log[AX_MOCK_LOG_MAX];
    int log_n;

    /* storage */
    uint8_t file[AX_MOCK_FILE_BYTES];
    uint8_t map[AX_MOCK_MAP_BYTES];
} mock_t;

static mock_t g_mock;
static uint8_t g_tokens[AX_MOCK_TOKEN_COUNT][8];
static int g_token_next;
static uint32_t g_random_state;

static void mock_log(mock_log_t event)
{
    if (g_mock.log_n < AX_MOCK_LOG_MAX) {
        g_mock.log[g_mock.log_n++] = event;
    }
}

static void mock_reset(void)
{
    memset(&g_mock, 0, sizeof(g_mock));
    memset(g_tokens, 0, sizeof(g_tokens));
    g_token_next = 0;
    g_random_state = 0;
    g_mock.socket_ret = 3;
    g_mock.fileport_ret = 0;
    g_mock.map_ret = 0;
    g_mock.mem_entry_ret = 0;
    g_mock.open_fail_index = -1;
    g_mock.create_fail_index = -1;
    g_mock.pread_mode = 0;
    g_mock.makefd_ret = 0;
    g_mock.makefd_fail_at = -1;
    g_mock.getsockopt_ret = 0;
    g_mock.getsockopt_probe = 0x1122334455667788ull;
    g_mock.leaked_ptr = 0xfffffff007a12340ull;
}

/* ------------------------------------------------------------------ */
/* Mock host operations                                                */
/* ------------------------------------------------------------------ */

static int mock_socket(int domain, int type, int protocol)
{
    mock_log(LOG_SOCKET);
    g_mock.socket_calls++;
    g_mock.socket_args[0] = domain;
    g_mock.socket_args[1] = type;
    g_mock.socket_args[2] = protocol;
    return g_mock.socket_ret;
}

static int mock_fileport_makeport(int fd, uint32_t *port_out)
{
    (void)fd;
    mock_log(LOG_FILEPORT);
    g_mock.fileport_calls++;
    if (g_mock.fileport_ret != 0) {
        return g_mock.fileport_ret;
    }
    /* ports must look like real mach names: non-zero and distinct */
    uint32_t port = 0x100u + (uint32_t)g_mock.fileport_calls;
    g_mock.last_port = port;
    if (port_out) {
        *port_out = port;
    }
    return 0;
}

static int mock_close(int fd)
{
    (void)fd;
    mock_log(LOG_CLOSE);
    g_mock.close_calls++;
    return 0;
}

static int64_t mock_syscall6(int64_t number, int64_t a1, int64_t a2, int64_t a3,
                             int64_t a4, int64_t a5, int64_t a6)
{
    mock_log(LOG_SYSCALL);
    g_mock.syscall_calls++;
    g_mock.syscall_args[0] = number;
    g_mock.syscall_args[1] = a1;
    g_mock.syscall_args[2] = a2;
    g_mock.syscall_args[3] = a3;
    g_mock.syscall_args[4] = a4;
    g_mock.syscall_args[5] = a5;
    g_mock.syscall_args[6] = a6;

    uint8_t *buf = (uint8_t *)(uintptr_t)a5;
    if (buf && a6 >= 0x400) {
        memset(buf, 0xcc, (size_t)a6);
        memcpy(buf + 0x110, &g_mock.leaked_ptr, sizeof(g_mock.leaked_ptr));
    }
    return 0;
}

static int mock_confstr(int name, char *buf, size_t len)
{
    (void)name;
    mock_log(LOG_CONFSTR);
    g_mock.confstr_calls++;
    const char *dir = (g_mock.confstr_calls == 1) ? "/tmp" : "/var/tmp";
    size_t n = strlen(dir);
    if (len < n + 1) {
        return 0;
    }
    memcpy(buf, dir, n + 1);
    return (int)(n + 1);
}

static uint32_t mock_arc4random(void)
{
    g_random_state += 0x01010101u;
    return g_random_state;
}

static int mock_create_file(const char *path)
{
    mock_log(LOG_CREATE_FILE);
    g_mock.create_calls++;
    if (g_mock.create_fail_index == g_mock.create_calls) {
        return -1;
    }
    (void)path;
    return 0;
}

static int mock_open_rdwr(const char *path, int flags)
{
    (void)flags;
    mock_log(LOG_OPEN);
    if (g_mock.open_calls < 4) {
        size_t n = strlen(path);
        if (n >= sizeof(g_mock.opened_paths[0])) {
            n = sizeof(g_mock.opened_paths[0]) - 1;
        }
        memcpy(g_mock.opened_paths[g_mock.open_calls], path, n);
        g_mock.opened_paths[g_mock.open_calls][n] = '\0';
    }
    g_mock.open_calls++;
    if (g_mock.open_fail_index == g_mock.open_calls) {
        return -1;
    }
    return 10 + g_mock.open_calls;
}

static int mock_remove_file(const char *path)
{
    (void)path;
    mock_log(LOG_REMOVE);
    g_mock.remove_calls++;
    return 0;
}

static int mock_fcntl_set(int fd, int cmd, int64_t arg)
{
    (void)fd;
    (void)cmd;
    (void)arg;
    mock_log(LOG_FCNTL);
    g_mock.fcntl_calls++;
    return 0;
}

static int mock_getpid(void)
{
    return 0x1234;
}

static int64_t mock_pwritev_one(int fd, const void *src, uint64_t len, uint64_t offset)
{
    (void)fd;
    mock_log(LOG_PWRITEV);
    g_mock.pwritev_calls++;
    g_mock.pwritev_offset = offset;
    g_mock.pwritev_len = len;
    g_mock.pwritev_src = src;
    if (src && offset + len <= (uint64_t)sizeof(g_mock.file)) {
        memcpy(g_mock.file + offset, src, (size_t)len);
    }
    return (int64_t)len;
}

static int64_t mock_pread(int fd, void *dst, uint64_t len, uint64_t offset)
{
    (void)fd;
    mock_log(LOG_PREAD);
    g_mock.pread_calls++;
    g_mock.pread_offset = offset;
    g_mock.pread_len = len;
    if (g_mock.pread_mode == 1) {
        memset(dst, 0, (size_t)len); /* the canary is never zero */
        return (int64_t)len;
    }
    if (g_mock.pread_mode == 2) {
        return -1;
    }
    if (!dst || offset + len > (uint64_t)sizeof(g_mock.file)) {
        return -1;
    }
    memcpy(dst, g_mock.file + offset, (size_t)len);
    return (int64_t)len;
}

static int mock_usleep(uint32_t usec)
{
    (void)usec;
    mock_log(LOG_USLEEP);
    g_mock.usleep_calls++;
    return 0;
}

static int mock_make_memory_entry(uint64_t *size_inout, uint64_t offset,
                                  uint32_t prot, uint32_t *object_out)
{
    mock_log(LOG_MEM_ENTRY);
    g_mock.mem_entry_calls++;
    g_mock.mem_entry_size = size_inout ? *size_inout : 0;
    g_mock.mem_entry_offset = offset;
    g_mock.mem_entry_prot = prot;
    if (g_mock.mem_entry_ret == 0 && object_out) {
        *object_out = 0x4242;
    }
    return g_mock.mem_entry_ret;
}

static int mock_vm_map(uint64_t *addr_inout, uint64_t size, uint64_t mask,
                       uint32_t flags, uint32_t object, uint64_t offset,
                       bool copy, uint32_t cur_prot, uint32_t max_prot,
                       uint32_t inheritance)
{
    (void)mask;
    (void)offset;
    (void)copy;
    (void)cur_prot;
    (void)max_prot;
    (void)inheritance;
    mock_log(LOG_MAP);
    g_mock.map_calls++;
    g_mock.map_size = size;
    g_mock.map_flags = flags;
    g_mock.map_object = object;
    g_mock.map_addr_in = addr_inout ? *addr_inout : 0;
    if (g_mock.map_ret != 0) {
        return g_mock.map_ret;
    }
    if (addr_inout && *addr_inout == 0) {
        *addr_inout = (uint64_t)(uintptr_t)g_mock.map;
    }
    return 0;
}

static int mock_port_deallocate(uint32_t port)
{
    mock_log(LOG_PORT_DEALLOC);
    if (g_mock.dealloc_calls < 8) {
        g_mock.dealloc_ports[g_mock.dealloc_calls] = port;
    }
    g_mock.dealloc_calls++;
    return 0;
}

static void *mock_surface_create(uint64_t size, uint64_t address, const char *region)
{
    mock_log(LOG_SURFACE_CREATE);
    if (g_mock.surface_n < 8) {
        g_mock.surface_sizes[g_mock.surface_n] = size;
        if (region) {
            size_t n = strlen(region);
            if (n >= sizeof(g_mock.surface_regions[0])) {
                n = sizeof(g_mock.surface_regions[0]) - 1;
            }
            memcpy(g_mock.surface_regions[g_mock.surface_n], region, n);
            g_mock.surface_regions[g_mock.surface_n][n] = '\0';
        }
    }
    g_mock.surface_n++;
    g_mock.surface_created++;
    (void)address;
    void *token = g_tokens[g_token_next % AX_MOCK_TOKEN_COUNT];
    g_token_next++;
    return token;
}

static void mock_surface_prefetch(void *surface)
{
    (void)surface;
    mock_log(LOG_SURFACE_PREFETCH);
    g_mock.surface_prefetched++;
}

static void mock_surface_release(void *surface)
{
    (void)surface;
    mock_log(LOG_SURFACE_RELEASE);
    g_mock.surface_released++;
}

static uint64_t mock_surface_base_address(void *surface)
{
    (void)surface;
    return (uint64_t)(uintptr_t)g_mock.map;
}

/* 0x100512750 / 0x1005127c8 — port -> fd.  Each call hands out a fresh fd so
 * the scan test can prove kread_fd/kwrite_fd come from ports[idx]/[idx+1]. */
static int mock_fileport_makefd(uint32_t port)
{
    mock_log(LOG_MAKEFD);
    g_mock.makefd_calls++;
    g_mock.last_makefd_port = (int)port;
    if (g_mock.makefd_ret != 0) {
        return g_mock.makefd_ret;
    }
    if (g_mock.makefd_fail_at == g_mock.makefd_calls) {
        return -1;
    }
    return 0x50 + g_mock.makefd_calls;
}

/* level 0x3a / optname 0x12 probe.  0x10051279c treats ~0 as "not the
 * darksword channel", so the value is part of the contract. */
static int mock_getsockopt_int(int fd, int level, int optname, void *optval,
                               uint32_t *optlen)
{
    (void)fd;
    mock_log(LOG_GETSOCKOPT);
    g_mock.getsockopt_calls++;
    if (level != AX_PHYSRW_SO_LEVEL || optname != AX_PHYSRW_SO_OPTNAME) {
        return -1;
    }
    if (g_mock.getsockopt_ret != 0) {
        return g_mock.getsockopt_ret;
    }
    if (optlen) {
        g_mock.last_getsockopt_len = *optlen;
        if (*optlen >= sizeof(g_mock.getsockopt_probe)) {
            memcpy(optval, &g_mock.getsockopt_probe,
                   sizeof(g_mock.getsockopt_probe));
        }
    }
    return 0;
}

static int mock_setsockopt_int(int fd, int level, int optname,
                               const void *optval, uint32_t optlen)
{
    (void)fd;
    (void)level;
    (void)optname;
    (void)optval;
    (void)optlen;
    mock_log(LOG_SETSOCKOPT);
    g_mock.setsockopt_calls++;
    return 0;
}

/* 0x1005124d8 — write the patched scratch page back through the file. */
static int64_t mock_pwrite(int fd, const void *src, uint64_t len, uint64_t offset)
{
    (void)fd;
    mock_log(LOG_PWRITE);
    g_mock.pwrite_calls++;
    g_mock.last_pwrite_offset = offset;
    g_mock.last_pwrite_len = len;
    if (src && offset + len <= (uint64_t)sizeof(g_mock.file)) {
        memcpy(g_mock.file + offset, src, (size_t)len);
    }
    return (int64_t)len;
}

/* 0x1005124fc — pull the page back into the mapping. */
static int64_t mock_preadv_one(int fd, void *dst, uint64_t len, uint64_t offset)
{
    (void)fd;
    mock_log(LOG_PREADV);
    g_mock.preadv_calls++;
    g_mock.last_preadv_offset = offset;
    g_mock.last_preadv_len = len;
    if (!dst || offset + len > (uint64_t)sizeof(g_mock.file)) {
        return -1;
    }
    memcpy(dst, g_mock.file + offset, (size_t)len);
    return (int64_t)len;
}

static void mock_progress(double fraction)
{
    mock_log(LOG_PROGRESS);
    g_mock.progress_calls++;
    g_mock.last_progress = fraction;
}

static ax_physrw_host_ops_t mock_ops(void)
{
    ax_physrw_host_ops_t ops;
    memset(&ops, 0, sizeof(ops));
    ops.socket = mock_socket;
    ops.fileport_makeport = mock_fileport_makeport;
    ops.close_fd = mock_close;
    ops.syscall6 = mock_syscall6;
    ops.confstr = mock_confstr;
    ops.arc4random = mock_arc4random;
    ops.create_file = mock_create_file;
    ops.open_rdwr = mock_open_rdwr;
    ops.remove_file = mock_remove_file;
    ops.fcntl_set = mock_fcntl_set;
    ops.getpid = mock_getpid;
    ops.pwritev_one = mock_pwritev_one;
    ops.pread = mock_pread;
    ops.usleep = mock_usleep;
    ops.mach_make_memory_entry_64 = mock_make_memory_entry;
    ops.mach_vm_map = mock_vm_map;
    ops.mach_port_deallocate = mock_port_deallocate;
    ops.surface_create = mock_surface_create;
    ops.surface_prefetch = mock_surface_prefetch;
    ops.surface_release = mock_surface_release;
    ops.surface_base_address = mock_surface_base_address;
    ops.fileport_makefd = mock_fileport_makefd;
    ops.getsockopt_int = mock_getsockopt_int;
    ops.setsockopt_int = mock_setsockopt_int;
    ops.pwrite = mock_pwrite;
    ops.preadv_one = mock_preadv_one;
    ops.progress = mock_progress;
    return ops;
}

static int contains(const char *haystack, const char *needle)
{
    return strstr(haystack, needle) != NULL;
}

/* ------------------------------------------------------------------ */
/* Tests                                                               */
/* ------------------------------------------------------------------ */

static int test_init(void)
{
    ax_physrw_bootstrap_t st;
    ax_physrw_host_ops_t ops = mock_ops();

    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);

    CHECK(st.temp_fd[0] == -1);
    CHECK(st.temp_fd[1] == -1);
    CHECK(st.verify_pattern != 0);
    CHECK(st.verify_extra == AX_PHYSRW_VERIFY_EXTRA_ATTEMPTS);
    CHECK(st.verify_log_at == AX_PHYSRW_VERIFY_LOG_AT);
    CHECK(st.verify_max_attempts == 0);
    CHECK(st.map_overwrite == false);
    CHECK(st.handle_index == 0);
    CHECK(st.surface_count == 0);
    CHECK(st.ops.socket == mock_socket);

    /* NULL ops must not crash and must still produce a usable canary. */
    ax_physrw_bootstrap_init(&st, NULL);
    CHECK(st.verify_pattern != 0);
    return 0;
}

static int test_temp_files(void)
{
    ax_physrw_bootstrap_t st;
    ax_physrw_host_ops_t ops = mock_ops();

    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    CHECK(ax_physrw_temp_files(&st) == AX_PHYSRW_OK);

    CHECK(g_mock.confstr_calls == 2);
    CHECK(g_mock.create_calls == 2);
    CHECK(g_mock.open_calls == 2);
    CHECK(g_mock.remove_calls == 2);
    CHECK(g_mock.fcntl_calls == 2);
    CHECK(st.temp_fd[0] == 11);   /* first open  -> 0x101062354 */
    CHECK(st.temp_fd[1] == 12);   /* second open -> 0x101062350 */

    CHECK(contains(g_mock.opened_paths[0], "/tmp/"));
    CHECK(contains(g_mock.opened_paths[1], "/var/tmp/"));
    /* "/%08x" -> 9 characters after the directory prefix */
    CHECK(strlen(g_mock.opened_paths[0]) == strlen("/tmp") + 9);
    CHECK(strlen(g_mock.opened_paths[1]) == strlen("/var/tmp") + 9);

    CHECK(g_mock.log[0] == LOG_CONFSTR);
    CHECK(g_mock.log[1] == LOG_CONFSTR);
    CHECK(g_mock.log[2] == LOG_CREATE_FILE);
    CHECK(g_mock.log[3] == LOG_CREATE_FILE);
    CHECK(g_mock.log[4] == LOG_OPEN);
    CHECK(g_mock.log[5] == LOG_OPEN);
    CHECK(g_mock.log[6] == LOG_REMOVE);
    CHECK(g_mock.log[7] == LOG_REMOVE);
    CHECK(g_mock.log[8] == LOG_FCNTL);
    CHECK(g_mock.log[9] == LOG_FCNTL);

    /* create failure aborts before any open() */
    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    g_mock.create_fail_index = 2;
    CHECK(ax_physrw_temp_files(&st) == AX_PHYSRW_ERR_TEMP_CREATE);
    CHECK(g_mock.open_calls == 0);
    CHECK(st.temp_fd[0] == -1);

    /* second open fails -> the first fd is closed and nothing is stored */
    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    g_mock.open_fail_index = 2;
    CHECK(ax_physrw_temp_files(&st) == AX_PHYSRW_ERR_TEMP_OPEN);
    CHECK(g_mock.close_calls == 1);
    CHECK(st.temp_fd[0] == -1);
    CHECK(st.temp_fd[1] == -1);
    return 0;
}

static int test_surface_a(void)
{
    ax_physrw_bootstrap_t st;
    ax_physrw_host_ops_t ops = mock_ops();

    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    CHECK(ax_physrw_surface_a(&st) == AX_PHYSRW_OK);

    CHECK(g_mock.surface_created == 1);
    CHECK(g_mock.surface_sizes[0] == AX_PHYSRW_SURFACE_A_SIZE);
    CHECK(strcmp(g_mock.surface_regions[0], "PurpleGfxMem") == 0);
    CHECK(g_mock.mem_entry_calls == 1);
    CHECK(g_mock.mem_entry_size == 0x8000);
    CHECK(g_mock.mem_entry_offset == (uint64_t)(uintptr_t)g_mock.map);
    CHECK(g_mock.mem_entry_prot == 3);
    CHECK(g_mock.map_calls == 1);
    CHECK(g_mock.map_addr_in == 0);
    CHECK(g_mock.map_flags == AX_PHYSRW_VM_FLAGS_ANYWHERE);
    CHECK(g_mock.map_size == 0x8000);
    CHECK(g_mock.map_object == 0x4242);
    CHECK(st.map_overwrite == true);
    CHECK(st.mem_object == 0x4242);
    CHECK(st.map_base == (uint64_t)(uintptr_t)g_mock.map);
    CHECK(g_mock.surface_released == 1);

    /* canaries planted at +0 and +8 of the mapping */
    uint64_t canary = 0;
    memcpy(&canary, g_mock.map, sizeof(canary));
    CHECK(canary == st.verify_pattern);
    memcpy(&canary, g_mock.map + 8, sizeof(canary));
    CHECK(canary == st.verify_pattern);

    /* memory-entry failure rolls the surface back */
    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    g_mock.mem_entry_ret = 5;
    CHECK(ax_physrw_surface_a(&st) == AX_PHYSRW_ERR_MEM_ENTRY);
    CHECK(g_mock.surface_released == 1);
    CHECK(st.map_base == 0);
    return 0;
}

static int test_surface_b(void)
{
    ax_physrw_bootstrap_t st;
    ax_physrw_host_ops_t ops = mock_ops();

    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    CHECK(ax_physrw_surface_b(&st, AX_PHYSRW_SURFACE_B_SIZE_BIG, 0) == AX_PHYSRW_OK);
    CHECK(ax_physrw_surface_b(&st, AX_PHYSRW_SURFACE_B_SIZE_SMALL, 0) == AX_PHYSRW_OK);

    CHECK(st.surface_count == 2);
    CHECK(st.surfaces[0].size == 0x40000000ull);
    CHECK(st.surfaces[1].size == 0x2000000ull);
    CHECK(st.surfaces[0].ref != NULL);
    CHECK(st.surfaces[0].ref != st.surfaces[1].ref);
    CHECK(g_mock.surface_prefetched == 2);

    /* full array is refused and does not create anything */
    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    st.surface_count = AX_PHYSRW_MAX_SURFACES;
    CHECK(ax_physrw_surface_b(&st, 0x1000, 0) == AX_PHYSRW_ERR_SURFACES_FULL);
    CHECK(g_mock.surface_created == 0);
    return 0;
}

static int test_verify_success(void)
{
    ax_physrw_bootstrap_t st;
    ax_physrw_host_ops_t ops = mock_ops();

    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    CHECK(ax_physrw_temp_files(&st) == AX_PHYSRW_OK);
    CHECK(ax_physrw_surface_a(&st) == AX_PHYSRW_OK);
    CHECK(ax_physrw_verify_map(&st) == AX_PHYSRW_OK);

    CHECK(g_mock.pwritev_calls == 1);
    CHECK(g_mock.pwritev_offset == AX_PHYSRW_VERIFY_WRITE_OFFSET);
    CHECK(g_mock.pwritev_len == AX_PHYSRW_VERIFY_WRITE_LENGTH);
    CHECK(g_mock.pwritev_src == (const void *)(uintptr_t)(st.map_base + 0x3f00));

    CHECK(g_mock.map_calls == 2);
    CHECK(g_mock.map_flags == AX_PHYSRW_VM_FLAGS_OVERWRITE);
    CHECK(g_mock.map_size == AX_PHYSRW_VERIFY_MAP_SIZE);
    CHECK(g_mock.map_addr_in == st.map_base);

    CHECK(g_mock.pread_calls == 1);
    CHECK(g_mock.pread_offset == AX_PHYSRW_VERIFY_READ_OFFSET);
    CHECK(g_mock.pread_len == AX_PHYSRW_VERIFY_READ_LENGTH);
    CHECK(st.verify_iterations == 0);
    CHECK(st.inflight_fd == 0);
    CHECK(g_mock.usleep_calls == 0);

    /* second pass reuses the mapping and still verifies */
    CHECK(ax_physrw_verify_map(&st) == AX_PHYSRW_OK);
    CHECK(g_mock.pread_calls == 2);
    CHECK(st.verify_iterations == 0);
    return 0;
}

static int test_verify_retry(void)
{
    ax_physrw_bootstrap_t st;
    ax_physrw_host_ops_t ops = mock_ops();

    /* explicit budget: verify_extra = 0 and max_attempts = 2 -> exactly two
     * read-backs and two sleeps before AX_PHYSRW_ERR_VERIFY */
    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    CHECK(ax_physrw_temp_files(&st) == AX_PHYSRW_OK);
    CHECK(ax_physrw_surface_a(&st) == AX_PHYSRW_OK);

    /* pread_mode 1 never matches, so drive the counter by hand: run with a
     * patched mock that mismatches the first two reads. */
    g_mock.pread_mode = 1;
    st.verify_extra = 0;      /* bound = max(0 + 0, 2) = 2 */
    st.verify_max_attempts = 2;
    CHECK(ax_physrw_verify_map(&st) == AX_PHYSRW_ERR_VERIFY);
    CHECK(g_mock.pread_calls == 2);
    CHECK(g_mock.usleep_calls == 2);

    /* a stale iteration count raises the retry budget: 2 + 100 */
    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    CHECK(ax_physrw_temp_files(&st) == AX_PHYSRW_OK);
    CHECK(ax_physrw_surface_a(&st) == AX_PHYSRW_OK);
    st.verify_iterations = 7;
    g_mock.pread_mode = 1;
    CHECK(ax_physrw_verify_map(&st) == AX_PHYSRW_ERR_VERIFY);
    CHECK(g_mock.pread_calls == 107);
    return 0;
}

static int test_leak(void)
{
    ax_physrw_bootstrap_t st;
    ax_physrw_host_ops_t ops = mock_ops();

    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    CHECK(ax_physrw_leak(&st) == AX_PHYSRW_OK);

    CHECK(g_mock.socket_calls == 1);
    CHECK(g_mock.socket_args[0] == 30);
    CHECK(g_mock.socket_args[1] == 2);
    CHECK(g_mock.socket_args[2] == 0x3a);
    CHECK(g_mock.fileport_calls == 1);
    CHECK(g_mock.close_calls == 1);
    CHECK(g_mock.syscall_calls == 1);
    CHECK(g_mock.syscall_args[0] == 0x150);
    CHECK(g_mock.syscall_args[1] == 6);
    CHECK(g_mock.syscall_args[2] == 0x1234);
    CHECK(g_mock.syscall_args[3] == 3);
    CHECK(g_mock.syscall_args[4] == (int64_t)g_mock.last_port);
    CHECK(g_mock.syscall_args[6] == 0x400);

    CHECK(st.handle_index == 1);
    CHECK(st.ports[0] == g_mock.last_port);
    /* the pointer is taken from buf + 0x110, not from the buffer start */
    CHECK(st.ptrs[0] == 0xfffffff007a12340ull);
    CHECK(st.last_syscall_ret == 0);

    /* index advances, ports stay distinct */
    uint32_t first = st.ports[0];
    CHECK(ax_physrw_leak(&st) == AX_PHYSRW_OK);
    CHECK(st.handle_index == 2);
    CHECK(st.ports[1] != first);
    CHECK(st.ptrs[1] == 0xfffffff007a12340ull);
    return 0;
}

static int test_failures(void)
{
    ax_physrw_bootstrap_t st;
    ax_physrw_host_ops_t ops = mock_ops();

    /* socket() == -1 */
    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    g_mock.socket_ret = -1;
    CHECK(ax_physrw_leak(&st) == AX_PHYSRW_ERR_SOCKET);
    CHECK(g_mock.fileport_calls == 0);
    CHECK(st.handle_index == 0);

    /* fileport_makeport() != 0 -> the fd is still closed */
    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    g_mock.fileport_ret = 22;
    CHECK(ax_physrw_leak(&st) == AX_PHYSRW_ERR_FILEPORT);
    CHECK(g_mock.close_calls == 1);
    CHECK(g_mock.syscall_calls == 0);

    /* mach_vm_map() != 0 inside surface A */
    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    g_mock.map_ret = 3;
    CHECK(ax_physrw_surface_a(&st) == AX_PHYSRW_ERR_MAP);
    CHECK(g_mock.surface_released == 1);
    CHECK(st.map_base == 0);
    CHECK(st.mem_object == 0);

    /* 500 read-backs that never match */
    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    CHECK(ax_physrw_temp_files(&st) == AX_PHYSRW_OK);
    CHECK(ax_physrw_surface_a(&st) == AX_PHYSRW_OK);
    g_mock.pread_mode = 1;
    st.verify_max_attempts = 500;
    CHECK(ax_physrw_verify_map(&st) == AX_PHYSRW_ERR_VERIFY);
    CHECK(g_mock.pread_calls == 500);
    CHECK(g_mock.usleep_calls == 500);
    CHECK(st.verify_iterations == 0);
    CHECK(st.inflight_fd != 0); /* left set, the original only clears on success */

    /* pread that returns -1 must not be mistaken for a match (deviation D1) */
    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    CHECK(ax_physrw_temp_files(&st) == AX_PHYSRW_OK);
    CHECK(ax_physrw_surface_a(&st) == AX_PHYSRW_OK);
    g_mock.pread_mode = 2;
    st.verify_extra = 0;
    st.verify_max_attempts = 3;
    CHECK(ax_physrw_verify_map(&st) == AX_PHYSRW_ERR_VERIFY);
    CHECK(st.last_pread_ret == -1);

    /* handle array full -> no socket is opened */
    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    st.handle_index = AX_PHYSRW_MAX_HANDLES;
    CHECK(ax_physrw_leak(&st) == AX_PHYSRW_ERR_HANDLES_FULL);
    CHECK(g_mock.socket_calls == 0);
    return 0;
}

/* ------------------------------------------------------------------ */
/* 0x100510850 / 0x100510918 — identity key table                      */
/* ------------------------------------------------------------------ */

static int test_keys(void)
{
    ax_physrw_bootstrap_t st;
    ax_physrw_host_ops_t ops = mock_ops();

    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);

    /* NULL / empty are silent rejects in 0x100510918 (both arms land on the
     * epilogue 0x100510ac0), so nothing is stored. */
    CHECK(ax_physrw_key_register(&st, NULL) == AX_PHYSRW_ERR_KEY_INVALID);
    CHECK(ax_physrw_key_register(&st, "") == AX_PHYSRW_ERR_KEY_INVALID);
    CHECK(st.key_count == 0);

    /* 11 bytes -> one slot; the wrapper only adds the prefix copy above 15. */
    CHECK(ax_physrw_key_register(&st, "LiveProcess") == AX_PHYSRW_OK);
    CHECK(st.key_count == 1);
    CHECK(strcmp(st.keys[0], "LiveProcess") == 0);

    /* duplicate is a silent no-op (memcmp arm -> 0x100510ac0) */
    CHECK(ax_physrw_key_register(&st, "LiveProcess") == AX_PHYSRW_OK);
    CHECK(st.key_count == 1);

    /* exactly 15 bytes is still "short": one slot */
    CHECK(ax_physrw_key_register(&st, "abcdefghijklmno") == AX_PHYSRW_OK);
    CHECK(st.key_count == 2);

    /* 16 bytes -> full key + 15-byte prefix, i.e. two slots */
    CHECK(ax_physrw_key_register(&st, "0123456789abcdef") == AX_PHYSRW_OK);
    CHECK(st.key_count == 4);
    CHECK(strcmp(st.keys[2], "0123456789abcdef") == 0);
    CHECK(strcmp(st.keys[3], "0123456789abcde") == 0);

    /* the real long-path case (_NSGetExecutablePath): strnlen caps at 0x3f,
     * so the full entry is 63 bytes, and the 15-byte prefix follows. */
    char path[96];
    memset(path, 'p', sizeof(path) - 1);
    path[sizeof(path) - 1] = '\0';
    CHECK(ax_physrw_key_register(&st, path) == AX_PHYSRW_OK);
    CHECK(st.key_count == 6);
    CHECK(strlen(st.keys[4]) == AX_PHYSRW_KEY_CAPACITY - 1); /* 63 */
    CHECK(strlen(st.keys[5]) == AX_PHYSRW_KEY_MAX_LENGTH);   /* 15 */
    CHECK(strncmp(st.keys[5], path, AX_PHYSRW_KEY_MAX_LENGTH) == 0);

    /* fill the table, then prove the 9th distinct key is refused while a
     * duplicate of an existing key still answers OK. */
    CHECK(ax_physrw_key_register(&st, "k7") == AX_PHYSRW_OK);
    CHECK(ax_physrw_key_register(&st, "k8") == AX_PHYSRW_OK);
    CHECK(st.key_count == AX_PHYSRW_KEY_SLOTS);
    CHECK(ax_physrw_key_register(&st, "k9") == AX_PHYSRW_ERR_KEYS_FULL);
    CHECK(st.key_count == AX_PHYSRW_KEY_SLOTS);
    CHECK(ax_physrw_key_register(&st, "k7") == AX_PHYSRW_OK);
    CHECK(st.key_count == AX_PHYSRW_KEY_SLOTS);
    return 0;
}

/* ------------------------------------------------------------------ */
/* 0x100511c30 — window scan                                           */
/* ------------------------------------------------------------------ */

enum { SCAN_HIT_POS = 0x200 };

/* Lay a hit into the mapping the refresh step reads back from.  Everything
 * travels map[0x4000..) -> pwritev -> file -> pread -> window, so only the
 * first 8 bytes (the canary) are rewritten by the refresh itself. */
static void scan_seed_hit(uint64_t field, uint64_t raw, bool sentinel_ok,
                          bool pair_ok)
{
    uint8_t *w = g_mock.map + AX_PHYSRW_VERIFY_READ_OFFSET;
    uint64_t sentinel = sentinel_ok ? AX_PHYSRW_SCAN_SENTINEL : 0ull;
    uint64_t pair = pair_ok ? field : (field ^ 0x40ull);

    memset(w, 0, AX_PHYSRW_SCAN_SPAN);
    memcpy(w + SCAN_HIT_POS - 8, &sentinel, sizeof(sentinel));
    memcpy(w + SCAN_HIT_POS, "LiveProcess", sizeof("LiveProcess") - 1);
    memcpy(w + SCAN_HIT_POS + AX_PHYSRW_SCAN_PAIR_OFFSET, &pair, sizeof(pair));
    memcpy(w + SCAN_HIT_POS + AX_PHYSRW_OFF_STRUCT_A + 8, &raw, sizeof(raw));
}

static void scan_setup(ax_physrw_bootstrap_t *st, ax_physrw_host_ops_t *ops,
                       int handles)
{
    mock_reset();
    ax_physrw_bootstrap_init(st, ops);
    st->map_base = (uint64_t)(uintptr_t)g_mock.map;
    st->mem_object = 0x4242;
    st->map_overwrite = true;
    st->struct_off_a = AX_PHYSRW_OFF_STRUCT_A;
    st->struct_off_b = AX_PHYSRW_OFF_STRUCT_B;
    for (int i = 0; i < handles; i++) {
        st->ports[i] = 0x100u + (uint32_t)i;
        st->ptrs[i] = 0xfffffff007a00000ull + (uint64_t)i * 0x40ull;
    }
    st->handle_index = (uint32_t)handles;
}

static int test_scan(void)
{
    static ax_physrw_bootstrap_t st;
    static uint8_t window[AX_PHYSRW_SCAN_SPAN];
    static uint8_t scratch[AX_PHYSRW_SCAN_SPAN];
    ax_physrw_host_ops_t ops = mock_ops();
    const uint64_t raw = 0xfffffff007a12340ull;

    /* ---- success ---- */
    scan_setup(&st, &ops, 2);
    CHECK(ax_physrw_key_register(&st, "LiveProcess") == AX_PHYSRW_OK);
    scan_seed_hit(st.ptrs[0], raw, true, true);
    memset(window, 0xaa, sizeof(window));
    memset(scratch, 0xbb, sizeof(scratch));
    CHECK(ax_physrw_scan_window(&st, 11, 0, window, scratch) == AX_PHYSRW_OK);

    CHECK(st.kread_base == raw - AX_PHYSRW_OFF_STRUCT_A);
    CHECK(st.kread_fd == 0x51);    /* fileport_makefd(ports[0]) */
    CHECK(st.kwrite_fd == 0x52);   /* fileport_makefd(ports[1]) */
    CHECK(g_mock.makefd_calls == 2);
    CHECK(g_mock.getsockopt_calls == 1);
    CHECK(g_mock.last_getsockopt_len == AX_PHYSRW_SO_OPTLEN);
    CHECK(st.scan_hits == 1);
    CHECK(st.scan_hit_values[0] == st.ptrs[0]);

    /* write-back proof: one pwrite of the scratch page, 0x14 preadvs */
    CHECK(g_mock.pwrite_calls == 1);
    CHECK(g_mock.preadv_calls == (int)AX_PHYSRW_SCAN_WRITEBACK);
    CHECK(g_mock.last_pwrite_offset == AX_PHYSRW_VERIFY_READ_OFFSET);
    CHECK(g_mock.last_pwrite_len == AX_PHYSRW_SCAN_SPAN);
    CHECK(g_mock.last_preadv_offset == AX_PHYSRW_VERIFY_WRITE_OFFSET);
    CHECK(g_mock.last_preadv_len == AX_PHYSRW_VERIFY_WRITE_LENGTH);

    uint64_t patched = 0;
    uint64_t cleared = 1;
    memcpy(&patched, scratch + SCAN_HIT_POS + AX_PHYSRW_OFF_STRUCT_B, 8);
    memcpy(&cleared, scratch + SCAN_HIT_POS + AX_PHYSRW_OFF_STRUCT_B + 8, 8);
    CHECK(patched == st.kread_base + AX_PHYSRW_OFF_STRUCT_B);
    CHECK(cleared == 0);

    /* the window itself is never patched, only copied from */
    CHECK(window[SCAN_HIT_POS] == 'L');
    CHECK(g_mock.progress_calls == 1);
    CHECK(g_mock.last_progress > 0.5099 && g_mock.last_progress < 0.5101);

    /* ---- fewer than two leaked handles: refused before any I/O ---- */
    scan_setup(&st, &ops, 1);
    CHECK(ax_physrw_key_register(&st, "LiveProcess") == AX_PHYSRW_OK);
    CHECK(ax_physrw_scan_window(&st, 11, 0, window, scratch) ==
          AX_PHYSRW_ERR_SCAN);
    CHECK(g_mock.pread_calls == 0);
    CHECK(g_mock.makefd_calls == 0);

    /* ---- no key: the refresh runs first, then the key check fails ---- */
    scan_setup(&st, &ops, 2);
    CHECK(ax_physrw_scan_window(&st, 11, 0, window, scratch) ==
          AX_PHYSRW_ERR_KEY_INVALID);
    CHECK(g_mock.pread_calls > 0);

    /* ---- no hit anywhere in the window ---- */
    scan_setup(&st, &ops, 2);
    CHECK(ax_physrw_key_register(&st, "LiveProcess") == AX_PHYSRW_OK);
    memset(g_mock.map + AX_PHYSRW_VERIFY_READ_OFFSET, 0, AX_PHYSRW_SCAN_SPAN);
    CHECK(ax_physrw_scan_window(&st, 11, 0, window, scratch) ==
          AX_PHYSRW_ERR_SCAN);
    CHECK(st.scan_hits == 0);

    /* ---- a hit inside the first 8 bytes cannot carry a sentinel ---- */
    scan_setup(&st, &ops, 2);
    CHECK(ax_physrw_key_register(&st, "AB") == AX_PHYSRW_OK);
    st.verify_pattern = 0x1122334455664241ull;  /* bytes 41 42 = "AB" */
    memset(g_mock.map + AX_PHYSRW_VERIFY_READ_OFFSET, 0, AX_PHYSRW_SCAN_SPAN);
    CHECK(ax_physrw_scan_window(&st, 11, 0, window, scratch) ==
          AX_PHYSRW_ERR_SCAN);
    CHECK(st.scan_hits == 0);

    /* ---- sentinel in front of the hit is not 0x0000ffffffffffff ---- */
    scan_setup(&st, &ops, 2);
    CHECK(ax_physrw_key_register(&st, "LiveProcess") == AX_PHYSRW_OK);
    scan_seed_hit(st.ptrs[0], raw, false, true);
    CHECK(ax_physrw_scan_window(&st, 11, 0, window, scratch) ==
          AX_PHYSRW_ERR_SCAN);
    CHECK(st.scan_hits == 0);

    /* ---- +0x78 does not equal any leaked pointer ---- */
    scan_setup(&st, &ops, 2);
    CHECK(ax_physrw_key_register(&st, "LiveProcess") == AX_PHYSRW_OK);
    scan_seed_hit(st.ptrs[0], raw, true, false);
    CHECK(ax_physrw_scan_window(&st, 11, 0, window, scratch) ==
          AX_PHYSRW_ERR_SCAN);
    CHECK(st.scan_hits == 0);

    /* ---- the pair has to leave room for ports[i+1] ---- */
    scan_setup(&st, &ops, 2);
    CHECK(ax_physrw_key_register(&st, "LiveProcess") == AX_PHYSRW_OK);
    scan_seed_hit(st.ptrs[1], raw, true, true);   /* last index -> no i+1 */
    CHECK(ax_physrw_scan_window(&st, 11, 0, window, scratch) ==
          AX_PHYSRW_ERR_SCAN);
    CHECK(g_mock.makefd_calls == 0);

    /* ---- getsockopt says the fd is not the darksword channel ---- */
    scan_setup(&st, &ops, 2);
    CHECK(ax_physrw_key_register(&st, "LiveProcess") == AX_PHYSRW_OK);
    scan_seed_hit(st.ptrs[0], raw, true, true);
    g_mock.getsockopt_probe = ~0ull;              /* 0x10051279c: cmn x8,#1 */
    CHECK(ax_physrw_scan_window(&st, 11, 0, window, scratch) ==
          AX_PHYSRW_ERR_SOCKOPT);
    CHECK(st.kread_fd == -1);
    CHECK(g_mock.makefd_calls == 1);              /* bailed before the writer */

    /* ---- fileport_makefd fails on the first port ---- */
    scan_setup(&st, &ops, 2);
    CHECK(ax_physrw_key_register(&st, "LiveProcess") == AX_PHYSRW_OK);
    scan_seed_hit(st.ptrs[0], raw, true, true);
    g_mock.makefd_fail_at = 1;
    CHECK(ax_physrw_scan_window(&st, 11, 0, window, scratch) ==
          AX_PHYSRW_ERR_SOCKOPT);
    CHECK(st.kread_fd == -1);
    CHECK(st.kwrite_fd == -1);
    return 0;
}

static ax_physrw_status_t prefs_ok(void *ctx, ax_physrw_bootstrap_t *st)
{
    int *hits = (int *)ctx;
    (*hits)++;
    st->verify_pattern = 0x1122334455667788ull;
    return AX_PHYSRW_OK;
}

static ax_physrw_status_t prefs_fail(void *ctx, ax_physrw_bootstrap_t *st)
{
    (void)ctx;
    (void)st;
    return AX_PHYSRW_ERR_PREFS;
}

static int test_run(void)
{
    static ax_physrw_bootstrap_t st;
    ax_physrw_host_ops_t ops = mock_ops();
    int hits = 0;

    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    CHECK(ax_physrw_bootstrap_run(&st, prefs_ok, &hits) == AX_PHYSRW_OK);

    CHECK(hits == 1);
    CHECK(st.verify_pattern == 0x1122334455667788ull);
    CHECK(st.temp_fd[0] >= 0);
    CHECK(st.temp_fd[1] >= 0);
    CHECK(st.surface_count == 2);
    CHECK(st.handle_index == 1);
    CHECK(st.map_base == (uint64_t)(uintptr_t)g_mock.map);

    static const mock_log_t expect[] = {
        LOG_CONFSTR, LOG_CONFSTR,
        LOG_CREATE_FILE, LOG_CREATE_FILE,
        LOG_OPEN, LOG_OPEN,
        LOG_REMOVE, LOG_REMOVE,
        LOG_FCNTL, LOG_FCNTL,
        LOG_SURFACE_CREATE, LOG_MEM_ENTRY, LOG_MAP, LOG_SURFACE_RELEASE,
        LOG_SURFACE_CREATE, LOG_MEM_ENTRY, LOG_MAP, LOG_SURFACE_RELEASE,
        LOG_SURFACE_CREATE, LOG_SURFACE_PREFETCH,
        LOG_SOCKET, LOG_FILEPORT, LOG_CLOSE, LOG_SYSCALL,
        LOG_SURFACE_CREATE, LOG_SURFACE_PREFETCH,
        LOG_PWRITEV, LOG_MAP, LOG_PREAD,
    };
    size_t n = sizeof(expect) / sizeof(expect[0]);
    CHECK((size_t)g_mock.log_n >= n);
    for (size_t i = 0; i < n; i++) {
        CHECK(g_mock.log[i] == expect[i]);
    }

    /* prefs hook failing aborts before any allocation */
    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    CHECK(ax_physrw_bootstrap_run(&st, prefs_fail, NULL) == AX_PHYSRW_ERR_PREFS);
    CHECK(g_mock.log_n == 0);

    /* a stage failure rolls the whole state back */
    mock_reset();
    ax_physrw_bootstrap_init(&st, &ops);
    g_mock.fileport_ret = 9;
    CHECK(ax_physrw_bootstrap_run(&st, NULL, NULL) == AX_PHYSRW_ERR_FILEPORT);
    CHECK(st.temp_fd[0] == -1);
    CHECK(st.temp_fd[1] == -1);
    CHECK(st.surface_count == 0);
    CHECK(g_mock.surface_released == 3); /* A + the two B surfaces */
    CHECK(g_mock.close_calls >= 3); /* two temp files + the socket fd */
    return 0;
}

static int test_status_names(void)
{
    CHECK(strcmp(ax_physrw_status_name(AX_PHYSRW_OK), "OK") == 0);
    CHECK(strcmp(ax_physrw_status_name(AX_PHYSRW_ERR_VERIFY), "ERR_VERIFY") == 0);
    CHECK(strcmp(ax_physrw_status_name(AX_PHYSRW_ERR_HANDLES_FULL),
                 "ERR_HANDLES_FULL") == 0);
    CHECK(ax_physrw_status_name((ax_physrw_status_t)-999) != NULL);
    return 0;
}

int main(void)
{
    if (test_init()) return 1;
    if (test_temp_files()) return 1;
    if (test_surface_a()) return 1;
    if (test_surface_b()) return 1;
    if (test_verify_success()) return 1;
    if (test_verify_retry()) return 1;
    if (test_leak()) return 1;
    if (test_failures()) return 1;
    if (test_keys()) return 1;
    if (test_scan()) return 1;
    if (test_run()) return 1;
    if (test_status_names()) return 1;

    printf("test_physrw_bootstrap: %d checks passed\n", gChecks);
    return 0;
}

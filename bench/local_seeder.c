// High-throughput zero-copy mmap BEP 3/6/10 loopback seeder for deterministic
// offline BitTorrent engine benchmarks (512 MiB x 4 seeders, 128 MiB x 1 seeder).
//
// Build: cc -O3 -Wall -Wextra -pthread bench/local_seeder.c -o /tmp/transfuse_local_seeder
// Usage: local_seeder <payload_file> <info_hash_hex> <piece_len> <port> [seed_idx]

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/uio.h>
#include <time.h>
#include <unistd.h>

static volatile sig_atomic_t g_stop = 0;
static const uint8_t *g_data = NULL;
static uint64_t g_file_size = 0;
static uint32_t g_piece_len = 0;
static uint32_t g_num_pieces = 0;
static uint8_t g_info_hash[20];
static uint8_t g_peer_id[20];
static int g_listen_fd = -1;

static _Atomic uint64_t g_first_req_ns = 0;
static _Atomic uint64_t g_last_send_ns = 0;
static _Atomic uint64_t g_bytes_sent = 0;
static _Atomic uint64_t g_blocks_sent = 0;

static void on_sig(int sig) {
    (void)sig;
    g_stop = 1;
    if (g_listen_fd >= 0) {
        close(g_listen_fd);
        g_listen_fd = -1;
    }
}

static uint64_t now_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

static uint32_t load_be32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static void store_be32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

static int parse_hex20(const char *hex, uint8_t out[20]) {
    if (strlen(hex) != 40) return -1;
    for (int i = 0; i < 20; i++) {
        unsigned int b = 0;
        if (sscanf(hex + i * 2, "%2x", &b) != 1) return -1;
        out[i] = (uint8_t)b;
    }
    return 0;
}

static int send_all(int fd, const uint8_t *buf, size_t len) {
    size_t pos = 0;
    while (pos < len) {
        ssize_t n = send(fd, buf + pos, len - pos, 0);
        if (n < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        if (n == 0) return -1;
        pos += (size_t)n;
    }
    return 0;
}

static int send_piece_iov(int fd, uint32_t piece, uint32_t begin, const uint8_t *payload, uint32_t len) {
    uint8_t hdr[13];
    store_be32(hdr, 9u + len);
    hdr[4] = 7u; // Piece
    store_be32(hdr + 5, piece);
    store_be32(hdr + 9, begin);

    struct iovec iov[2];
    iov[0].iov_base = hdr;
    iov[0].iov_len = sizeof(hdr);
    iov[1].iov_base = (void *)payload;
    iov[1].iov_len = len;

    size_t total = sizeof(hdr) + (size_t)len;
    size_t sent = 0;
    while (sent < total) {
        struct iovec cur[2];
        int cnt = 0;
        if (sent < sizeof(hdr)) {
            cur[0].iov_base = hdr + sent;
            cur[0].iov_len = sizeof(hdr) - sent;
            cur[1].iov_base = (void *)payload;
            cur[1].iov_len = len;
            cnt = 2;
        } else {
            size_t off = sent - sizeof(hdr);
            cur[0].iov_base = (void *)(payload + off);
            cur[0].iov_len = (size_t)len - off;
            cnt = 1;
        }
        ssize_t n = writev(fd, cur, cnt);
        if (n < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        if (n == 0) return -1;
        sent += (size_t)n;
    }
    return 0;
}

static int recv_exact(int fd, uint8_t *buf, size_t len) {
    size_t pos = 0;
    while (pos < len) {
        ssize_t n = recv(fd, buf + pos, len - pos, 0);
        if (n < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        if (n == 0) return -1;
        pos += (size_t)n;
    }
    return 0;
}

static void *handle_client(void *arg) {
    int fd = (int)(intptr_t)arg;
    int one = 1;
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    int sockbuf = 4 * 1024 * 1024;
    setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &sockbuf, sizeof(sockbuf));
    setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &sockbuf, sizeof(sockbuf));

    uint8_t hs[68];
    if (recv_exact(fd, hs, 68) != 0) {
        close(fd);
        return NULL;
    }
    if (hs[0] != 19 || memcmp(hs + 1, "BitTorrent protocol", 19) != 0 ||
        memcmp(hs + 28, g_info_hash, 20) != 0) {
        close(fd);
        return NULL;
    }
    int client_fast = (hs[27] & 0x04) != 0;
    int client_ext = (hs[25] & 0x10) != 0;

    // Reply handshake (BEP 3 + BEP 6 Fast + BEP 10 Extended).
    uint8_t reply_hs[68];
    memset(reply_hs, 0, sizeof(reply_hs));
    reply_hs[0] = 19;
    memcpy(reply_hs + 1, "BitTorrent protocol", 19);
    reply_hs[25] = 0x10; // BEP 10
    reply_hs[27] = 0x04; // BEP 6 Fast
    memcpy(reply_hs + 28, g_info_hash, 20);
    memcpy(reply_hs + 48, g_peer_id, 20);
    if (send_all(fd, reply_hs, 68) != 0) {
        close(fd);
        return NULL;
    }

    // Send HaveAll (if BEP 6) or full Bitfield.
    if (client_fast) {
        uint8_t have_all[5] = { 0, 0, 0, 1, 0x0E };
        if (send_all(fd, have_all, 5) != 0) { close(fd); return NULL; }
    } else {
        size_t bf_len = (g_num_pieces + 7u) / 8u;
        uint8_t *bf = malloc(5 + bf_len);
        if (!bf) { close(fd); return NULL; }
        store_be32(bf, (uint32_t)(1u + bf_len));
        bf[4] = 5u;
        memset(bf + 5, 0xFF, bf_len);
        uint32_t rem = g_num_pieces % 8u;
        if (rem != 0) {
            bf[5 + bf_len - 1] = (uint8_t)(0xFFu << (8u - rem));
        }
        int ok = send_all(fd, bf, 5 + bf_len);
        free(bf);
        if (ok != 0) { close(fd); return NULL; }
    }

    // Send BEP 10 extended handshake advertising high reqq=2048 so clients pipeline freely.
    if (client_ext) {
        const char *ext_payload = "d1:md0:i0ee4:reqqi2048e1:v15:LocalSeeder/1.0e";
        // Valid minimal BEP 10 dict: d4:reqqi2048e1:v15:LocalSeeder/1.0e
        ext_payload = "d4:reqqi2048e1:v15:LocalSeeder/1.0e";
        size_t plen = strlen(ext_payload);
        uint8_t ext[128];
        store_be32(ext, (uint32_t)(2u + plen));
        ext[4] = 20u;
        ext[5] = 0u;
        memcpy(ext + 6, ext_payload, plen);
        if (send_all(fd, ext, 6 + plen) != 0) { close(fd); return NULL; }
    }

    // Immediately unchoke the peer so zero rechoke delay occurs.
    uint8_t unchoke[5] = { 0, 0, 0, 1, 1 };
    if (send_all(fd, unchoke, 5) != 0) { close(fd); return NULL; }

    size_t cap = 262144;
    uint8_t *buf = malloc(cap);
    if (!buf) { close(fd); return NULL; }
    size_t len = 0;

    while (!g_stop) {
        ssize_t n = recv(fd, buf + len, cap - len, 0);
        if (n < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (n == 0) break;
        len += (size_t)n;

        size_t pos = 0;
        int failed = 0;
        while (len - pos >= 4) {
            uint32_t mlen = load_be32(buf + pos);
            if (mlen == 0) {
                pos += 4;
                continue;
            }
            if (mlen > 131072) {
                failed = 1;
                break;
            }
            if (len - pos < 4u + mlen) break;
            uint8_t id = buf[pos + 4];
            if (id == 6u && mlen == 13u) {
                uint32_t piece = load_be32(buf + pos + 5);
                uint32_t begin = load_be32(buf + pos + 9);
                uint32_t req_len = load_be32(buf + pos + 13);
                uint64_t off = (uint64_t)piece * (uint64_t)g_piece_len + (uint64_t)begin;
                if (req_len > 0 && req_len <= 131072u && off + req_len <= g_file_size) {
                    uint64_t t = now_ns();
                    uint64_t zero = 0;
                    atomic_compare_exchange_strong(&g_first_req_ns, &zero, t);
                    if (send_piece_iov(fd, piece, begin, g_data + off, req_len) != 0) {
                        failed = 1;
                        break;
                    }
                    uint64_t t_done = now_ns();
                    atomic_store(&g_last_send_ns, t_done);
                    atomic_fetch_add(&g_bytes_sent, req_len);
                    atomic_fetch_add(&g_blocks_sent, 1);
                } else if (client_fast) {
                    uint8_t rej[17];
                    store_be32(rej, 13u);
                    rej[4] = 0x10;
                    store_be32(rej + 5, piece);
                    store_be32(rej + 9, begin);
                    store_be32(rej + 13, req_len);
                    if (send_all(fd, rej, 17) != 0) { failed = 1; break; }
                }
            }
            pos += 4u + mlen;
        }
        if (failed) break;
        if (pos > 0) {
            if (pos < len) memmove(buf, buf + pos, len - pos);
            len -= pos;
        }
    }

    free(buf);
    close(fd);
    return NULL;
}

int main(int argc, char **argv) {
    if (argc < 5) {
        fprintf(stderr, "usage: %s <payload> <info_hash_hex> <piece_len> <port> [seed_idx] [bind_ip]\n", argv[0]);
        return 2;
    }
    const char *path = argv[1];
    if (parse_hex20(argv[2], g_info_hash) != 0) {
        fprintf(stderr, "invalid info_hash hex\n");
        return 2;
    }
    g_piece_len = (uint32_t)strtoul(argv[3], NULL, 10);
    uint16_t port = (uint16_t)strtoul(argv[4], NULL, 10);
    int seed_idx = argc >= 6 ? atoi(argv[5]) : 0;
    const char *bind_ip = argc >= 7 ? argv[6] : "127.0.0.1";

    int fd = open(path, O_RDONLY);
    if (fd < 0) { perror("open"); return 1; }
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size <= 0) { perror("fstat"); close(fd); return 1; }
    g_file_size = (uint64_t)st.st_size;
    g_num_pieces = (uint32_t)((g_file_size + g_piece_len - 1) / g_piece_len);

    void *map = mmap(NULL, (size_t)g_file_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (map == MAP_FAILED) { perror("mmap"); return 1; }
    madvise(map, (size_t)g_file_size, MADV_WILLNEED);
    g_data = (const uint8_t *)map;
    // Touch one byte per 64 KiB so pages are resident before timing starts.
    volatile uint8_t sink = 0;
    for (uint64_t off = 0; off < g_file_size; off += 65536) sink ^= g_data[off];
    (void)sink;

    char pid_buf[32];
    snprintf(pid_buf, sizeof(pid_buf), "-LS0001-%05u-%06d", (unsigned)port, seed_idx);
    memcpy(g_peer_id, pid_buf, 20);

    signal(SIGPIPE, SIG_IGN);
    signal(SIGTERM, on_sig);
    signal(SIGINT, on_sig);

    g_listen_fd = socket(AF_INET, SOCK_STREAM, 0);
    if (g_listen_fd < 0) { perror("socket"); return 1; }
    int one = 1;
    setsockopt(g_listen_fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    if (inet_pton(AF_INET, bind_ip, &addr.sin_addr) != 1) {
        addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    }
    addr.sin_port = htons(port);
    if (bind(g_listen_fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        perror("bind");
        close(g_listen_fd);
        return 1;
    }
    if (listen(g_listen_fd, 64) != 0) {
        perror("listen");
        close(g_listen_fd);
        return 1;
    }

    // Signal readiness to parent harness.
    fprintf(stderr, "READY %u\n", (unsigned)port);
    fflush(stderr);

    while (!g_stop) {
        int cfd = accept(g_listen_fd, NULL, NULL);
        if (cfd < 0) {
            if (errno == EINTR) continue;
            break;
        }
        pthread_t th;
        if (pthread_create(&th, NULL, handle_client, (void *)(intptr_t)cfd) == 0) {
            pthread_detach(th);
        } else {
            close(cfd);
        }
    }

    if (g_listen_fd >= 0) close(g_listen_fd);
    printf("{\"port\":%u,\"bytes_sent\":%llu,\"blocks_sent\":%llu,\"first_req_ns\":%llu,\"last_send_ns\":%llu}\n",
           (unsigned)port,
           (unsigned long long)atomic_load(&g_bytes_sent),
           (unsigned long long)atomic_load(&g_blocks_sent),
           (unsigned long long)atomic_load(&g_first_req_ns),
           (unsigned long long)atomic_load(&g_last_send_ns));
    fflush(stdout);
    munmap((void *)g_data, (size_t)g_file_size);
    return 0;
}

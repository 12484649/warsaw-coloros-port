#define _FILE_OFFSET_BITS 64
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define SPARSE_MAGIC 0xed26ff3au
#define CHUNK_RAW 0xCAC1u
#define CHUNK_FILL 0xCAC2u
#define CHUNK_DONT_CARE 0xCAC3u
#define CHUNK_CRC32 0xCAC4u
#define IO_BUF_SZ (4 * 1024 * 1024)

static int read_exact(int fd, void *buf, size_t n) {
    uint8_t *p = (uint8_t *)buf;
    while (n > 0) {
        ssize_t r = read(fd, p, n);
        if (r < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        if (r == 0) return -2;
        p += r;
        n -= (size_t)r;
    }
    return 0;
}

static int write_exact(int fd, const void *buf, size_t n) {
    const uint8_t *p = (const uint8_t *)buf;
    while (n > 0) {
        ssize_t w = write(fd, p, n);
        if (w < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        p += w;
        n -= (size_t)w;
    }
    return 0;
}

static uint16_t rd16(const uint8_t *p) { return (uint16_t)p[0] | ((uint16_t)p[1] << 8); }
static uint32_t rd32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

int main(int argc, char **argv) {
    if (argc != 2) {
        fprintf(stderr, "Usage: sparse2raw <output_block_or_file>\n");
        return 2;
    }
    int out = open(argv[1], O_WRONLY | O_CREAT, 0644);
    if (out < 0) {
        fprintf(stderr, "open(%s) failed: %s\n", argv[1], strerror(errno));
        return 1;
    }
    uint8_t *buf = (uint8_t *)malloc(IO_BUF_SZ);
    if (!buf) return 1;

    uint8_t hdr[28];
    int rc = read_exact(STDIN_FILENO, hdr, sizeof(hdr));
    if (rc != 0) {
        fprintf(stderr, "Failed reading header\n");
        return 1;
    }

    if (rd32(hdr) != SPARSE_MAGIC) {
        /* Raw passthrough */
        if (write_exact(out, hdr, sizeof(hdr)) != 0) return 1;
        uint64_t total = sizeof(hdr);
        for (;;) {
            ssize_t r = read(STDIN_FILENO, buf, IO_BUF_SZ);
            if (r < 0) { if (errno == EINTR) continue; return 1; }
            if (r == 0) break;
            if (write_exact(out, buf, (size_t)r) != 0) return 1;
            total += (uint64_t)r;
        }
        fsync(out);
        close(out);
        fprintf(stderr, "RAW_OK %llu bytes\n", (unsigned long long)total);
        return 0;
    }

    uint16_t file_hdr_sz = rd16(hdr + 8);
    uint16_t chunk_hdr_sz = rd16(hdr + 10);
    uint32_t blk_sz = rd32(hdr + 12);
    uint32_t total_blks = rd32(hdr + 16);
    uint32_t total_chunks = rd32(hdr + 20);
    if (file_hdr_sz < 28 || chunk_hdr_sz < 12 || blk_sz == 0) {
        fprintf(stderr, "Invalid sparse header\n");
        return 1;
    }
    if (file_hdr_sz > 28) {
        size_t extra = (size_t)file_hdr_sz - 28;
        if (extra > IO_BUF_SZ || read_exact(STDIN_FILENO, buf, extra) != 0) return 1;
    }

    uint64_t out_off = 0;
    uint8_t chdr[12];
    for (uint32_t c = 0; c < total_chunks; c++) {
        if (read_exact(STDIN_FILENO, chdr, sizeof(chdr)) != 0) {
            fprintf(stderr, "EOF at chunk %u/%u\n", c, total_chunks);
            return 1;
        }
        if (chunk_hdr_sz > 12) {
            size_t extra = (size_t)chunk_hdr_sz - 12;
            if (extra > IO_BUF_SZ || read_exact(STDIN_FILENO, buf, extra) != 0) return 1;
        }
        uint16_t ctype = rd16(chdr + 0);
        uint32_t cblks = rd32(chdr + 4);
        uint32_t csz = rd32(chdr + 8);
        uint64_t bytes = (uint64_t)cblks * (uint64_t)blk_sz;

        if (ctype == CHUNK_RAW) {
            uint64_t rem = bytes;
            while (rem > 0) {
                size_t step = rem > IO_BUF_SZ ? IO_BUF_SZ : (size_t)rem;
                if (read_exact(STDIN_FILENO, buf, step) != 0) return 1;
                if (write_exact(out, buf, step) != 0) return 1;
                rem -= step;
            }
            out_off += bytes;
        } else if (ctype == CHUNK_FILL) {
            uint8_t fv[4];
            if (read_exact(STDIN_FILENO, fv, 4) != 0) return 1;
            for (size_t i = 0; i < IO_BUF_SZ; i += 4) memcpy(buf + i, fv, 4);
            uint64_t rem = bytes;
            while (rem > 0) {
                size_t step = rem > IO_BUF_SZ ? IO_BUF_SZ : (size_t)rem;
                if (write_exact(out, buf, step) != 0) return 1;
                rem -= step;
            }
            out_off += bytes;
        } else if (ctype == CHUNK_DONT_CARE) {
            out_off += bytes;
            if (lseek(out, (off_t)out_off, SEEK_SET) < 0) {
                fprintf(stderr, "lseek failed: %s\n", strerror(errno));
                return 1;
            }
        } else if (ctype == CHUNK_CRC32) {
            uint8_t crc[4];
            if (read_exact(STDIN_FILENO, crc, 4) != 0) return 1;
        } else {
            fprintf(stderr, "Unknown chunk type 0x%x (sz=%u)\n", ctype, csz);
            return 1;
        }
    }
    if (fsync(out) != 0 && errno != EINVAL) {
        fprintf(stderr, "fsync failed: %s\n", strerror(errno));
        return 1;
    }
    close(out);
    free(buf);
    fprintf(stderr, "SPARSE_OK %llu bytes (%u blocks, %u chunks)\n",
            (unsigned long long)out_off, total_blks, total_chunks);
    return 0;
}

// Build a new ad hoc signature for our own thin Mach-O executable. The
// linker reserves the load command and __LINKEDIT space. No signed pages,
// code words or page digests from an earlier compilation are reused.
#include <CommonCrypto/CommonDigest.h>
#include <fcntl.h>
#include <dispatch/dispatch.h>
#include <sys/mman.h>

typedef struct {
    unsigned char *base, *hashes;
    size_t limit;
} PageRange;

static void sign_pages(void *data, size_t group) {
    PageRange *r = data;
    for (size_t i = group * 16; i < (group + 1) * 16; ++i) {
        size_t pos = i << 14;
        if (pos >= r->limit)
            break;
        size_t n = r->limit - pos;
        CC_SHA256(r->base + pos, n < 16384 ? (CC_LONG)n : 16384, r->hashes + i * 32);
    }
}

static void be32(unsigned char *p, uint32_t v) {
    v = __builtin_bswap32(v);
    memcpy(p, &v, 4);
}

static bool sign_program(unsigned char *base, size_t size) {
    struct mach_header_64 *h = (void *)base;
    if (size < sizeof *h || h->magic != MH_MAGIC_64 || h->cputype != CPU_TYPE_ARM64 ||
        h->filetype != MH_EXECUTE || h->sizeofcmds > size - sizeof *h)
        return false;
    size_t cursor = sizeof *h, end = cursor + h->sizeofcmds;
    size_t limit = 0, text = 0;
    for (unsigned i = 0; i < h->ncmds; ++i) {
        if (end - cursor < sizeof(struct load_command))
            return false;
        struct load_command *cmd = (void *)(base + cursor);
        if (cmd->cmdsize < sizeof *cmd || cmd->cmdsize > end - cursor || (cmd->cmdsize & 7))
            return false;
        if (cmd->cmd == LC_CODE_SIGNATURE && cmd->cmdsize == sizeof(struct linkedit_data_command)) {
            struct linkedit_data_command *sig = (void *)cmd;
            limit = sig->dataoff;
            if (limit > size || sig->datasize != size - limit)
                return false;
        }
        if (cmd->cmd == LC_SEGMENT_64 && cmd->cmdsize >= sizeof(struct segment_command_64)) {
            struct segment_command_64 *segment = (void *)cmd;
            if (!strncmp(segment->segname, "__TEXT", 16))
                text = segment->filesize;
        }
        cursor += cmd->cmdsize;
    }
    const char id[] = "org.lispect.arm64";
    const size_t pages = (limit + 16383) >> 14, hashes = 88 + sizeof id;
    const size_t directory = hashes + 32 * pages;
    if (cursor != end || text < end || limit < text || 20 + directory > size - limit)
        return false;
    unsigned char *blob = base + limit, *cd = blob + 20;
    memset(blob, 0, size - limit);
    be32(blob, 0xfade0cc0);
    be32(blob + 4, 20 + directory);
    be32(blob + 8, 1);
    be32(blob + 16, 20);
    be32(cd, 0xfade0c02);
    be32(cd + 4, directory);
    be32(cd + 8, 0x20400);
    be32(cd + 12, 0x20002); // linker signed, ad hoc
    be32(cd + 16, hashes);
    be32(cd + 20, 88);
    be32(cd + 28, pages);
    be32(cd + 32, limit);
    cd[36] = 32;
    cd[37] = 2;
    cd[39] = 14; // SHA-256, 16 KiB pages
    be32(cd + 76, text);
    be32(cd + 84, 1); // main executable
    memcpy(cd + 88, id, sizeof id);
    PageRange range = {base, cd + hashes, limit};
    dispatch_apply_f((pages + 15) / 16, DISPATCH_APPLY_AUTO, &range, sign_pages);
    return true;
}

static bool image_bytes(int fd, unsigned char *at, size_t n, off_t pos, bool write_out) {
    while (n) {
        ssize_t done = write_out ? pwrite(fd, at, n, pos) : pread(fd, at, n, pos);
        if (done < 0 && errno == EINTR)
            continue;
        if (done <= 0)
            return false;
        at += done;
        n -= done;
        pos += done;
    }
    return true;
}

static bool write_program(const uint32_t *words, size_t count, const char *dest) {
    if (!count || count > IMAGE_BYTES / 4 || (words[0] >> 26) != 5 ||
        (words[0] & 0x3ffffff) >= count)
        return false;
    char path[PATH_MAX];
    uint32_t cap = sizeof path;
    if (_NSGetExecutablePath(path, &cap))
        return false;
    int fd = open(path, O_RDONLY);
    if (fd < 0)
        return false;
    const size_t offset = (uintptr_t)image_code() - (uintptr_t)&_mh_execute_header;
    const size_t tail = offset + IMAGE_BYTES;
    struct stat st;
    if (fstat(fd, &st) || st.st_size < (off_t)tail || st.st_size > (off_t)tail + (16 << 20)) {
        close(fd);
        return false;
    }
    size_t size = st.st_size;
    // Fresh zero-filled pages. Read just the runtime, never the parent's code.
    unsigned char *image = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    bool ok = image != MAP_FAILED && image_bytes(fd, image, offset, 0, false) &&
              image_bytes(fd, image + tail, size - tail, tail, false);
    close(fd);
    if (ok) {
        memcpy(image + offset, words, count * 4);
        ok = sign_program(image, size);
    }
    if (ok) {
        fd = open(dest, O_WRONLY | O_CREAT | O_EXCL, 0755);
        ok = fd >= 0 && image_bytes(fd, image, offset + count * 4, 0, true) &&
             image_bytes(fd, image + tail, size - tail, tail, true);
        if (fd >= 0 && close(fd))
            ok = false;
    }
    if (image != MAP_FAILED)
        munmap(image, size);
    return ok;
}

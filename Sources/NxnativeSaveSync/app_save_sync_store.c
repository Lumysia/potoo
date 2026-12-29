#if defined(__APPLE__)
#include "app_save_sync_store.h"
#include "include/save_sync_people.h"
#include <CommonCrypto/CommonDigest.h>
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static _Thread_local char replaceable[SAVE_SYNC_DAMAGE];

void save_sync_replaceable(const char *digest) {
    snprintf(replaceable, sizeof replaceable, "%s", digest ? digest : "");
}

static int digest_of(const char *path, char *out) {
    FILE *file = fopen(path, "rb");
    if (!file) return -1;
    CC_SHA256_CTX sum;
    CC_SHA256_Init(&sum);
    unsigned char part[65536], hash[CC_SHA256_DIGEST_LENGTH];
    size_t n;
    while ((n = fread(part, 1, sizeof part, file)) > 0) CC_SHA256_Update(&sum, part, (CC_LONG)n);
    int failed = ferror(file);
    fclose(file);
    if (failed) return -1;
    CC_SHA256_Final(hash, &sum);
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) snprintf(out + 2 * i, 3, "%02x", hash[i]);
    return 0;
}

int save_sync_damage(const char *file, char *digest) {
    ss_meta meta;
    switch (ss_read(file, NULL, &meta)) {
    case SS_READ_OK: return 0;
    case SS_READ_MALFORMED: return digest_of(file, digest) ? -1 : 1;
    default: return -1;
    }
}

static int is_same(const ss_cloud_id *a, const ss_cloud_id *b) {
    return a->present == b->present && a->dev == b->dev && a->ino == b->ino && a->size == b->size && a->mtime_sec == b->mtime_sec && a->mtime_nsec == b->mtime_nsec;
}

int app_save_sync_store(const char *local, const char *cloud, const ss_cloud_id *expected) {
    if (expected && expected->present) {
        char there[PATH_MAX], digest[SAVE_SYNC_DAMAGE];
        ss_cloud_id now;
        if (snprintf(there, sizeof there, "%s.there", local) >= (int)sizeof there) { errno = ENAMETOOLONG; return SS_STORE_ERR; }
        int got = front_save_sync_fetch(cloud, there, &now);
        int damaged = got == 1 ? save_sync_damage(there, digest) : 0;
        unlink(there);
        if (got < 0 || damaged < 0) { errno = EIO; return SS_STORE_ERR; }
        if (!got || !is_same(&now, expected) || (damaged && strcmp(digest, replaceable))) return SS_STORE_STALE;
    }
    return front_save_sync_store(local, cloud, expected);
}
#endif

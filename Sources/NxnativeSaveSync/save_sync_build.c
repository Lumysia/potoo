#if defined(__APPLE__)
#include "include/save_sync.h"
#include "include/save_sync_people.h"
#include "app_save_sync_store.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static _Thread_local char people[512];
static _Thread_local int named;

void save_sync_people(const char *users) {
    named = users != NULL;
    snprintf(people, sizeof people, "%s", users ? users : "");
}

static char *app_environment(const char *name) {
    if (!strcmp(name, "DM_SAVE_SYNC_USERS")) return named ? people : NULL;
    return strncmp(name, "DM_", 3) ? getenv(name) : NULL;
}

#define getenv app_environment
#define front_save_sync_store app_save_sync_store
#include "vendor/save_sync.c"
#undef front_save_sync_store

int save_sync_settle_pull(const char *save, int part) {
    pull_journal journal;
    int found = journal_read(save, &journal);
    return found > 0 ? recover_n(save, part_folders(part), &journal) : found;
}

int save_sync_replace(const char *save, int part, const char *bundle) {
    ss_meta brought;
    char kept[PATH_MAX];
    return replace_n(save, part_folders(part), bundle, "local", &brought, kept, sizeof kept);
}
#endif

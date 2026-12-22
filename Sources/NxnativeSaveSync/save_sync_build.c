#if defined(__APPLE__)
#include "include/save_sync_people.h"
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
#include "vendor/save_sync.c"
#endif

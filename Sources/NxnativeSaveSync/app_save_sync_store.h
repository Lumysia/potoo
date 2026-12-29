#pragma once
#include "include/save_sync.h"

/// Where the engine's sends store: a file that can't be read is replaced only when this thread may.
int app_save_sync_store(const char *local, const char *cloud, const ss_cloud_id *expected);

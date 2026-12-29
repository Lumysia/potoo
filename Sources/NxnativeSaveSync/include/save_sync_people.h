#pragma once

/// Names who plays as each user for the save sync calls this thread makes, as DM_SAVE_SYNC_USERS
/// does for a game: with a list, even an empty one, every save syncs on its own; NULL reads the
/// folder as before saves were separate. The app's calls never see a game's own switches, so a
/// game in the same process and the app can't change each other's.
void save_sync_people(const char *users);

/// Puts this device's save back when a pull of the cloud's never finished, as a game's next start
/// does. 0: no pull is left; -1: this device's save isn't where the pull's record says. The
/// caller holds the save's lock.
int save_sync_settle_pull(const char *save, int part);

/// Puts the save packed in `bundle` in place of this device's, its size record with it, under the
/// same record as a pull: cut short at any moment, the next settle or start puts this device's
/// save back. 0: replaced; -1: this device's save is as it was; -2: it isn't, and its record stays.
/// errno names the failure. The caller holds the save's lock.
int save_sync_replace(const char *save, int part, const char *bundle);

enum { SAVE_SYNC_DAMAGE = 65 };

/// Whether no save can be read from a file: 1 with the digest of what is in it (SAVE_SYNC_DAMAGE
/// characters), 0 when a save can be read, -1 when that can't be told now.
int save_sync_damage(const char *file, char *digest);

/// The cloud file no save can be read from that this thread's sends may replace, by its digest;
/// NULL, as before any call: none. The engine alone would keep a copy and replace any.
void save_sync_replaceable(const char *digest);

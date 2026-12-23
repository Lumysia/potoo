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

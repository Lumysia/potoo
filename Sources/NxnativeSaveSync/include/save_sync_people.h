#pragma once

/// Names who plays as each user for the save sync calls this thread makes, as DM_SAVE_SYNC_USERS
/// does for a game: with a list, even an empty one, every save syncs on its own; NULL reads the
/// folder as before saves were separate. The app's calls never see a game's own switches, so a
/// game in the same process and the app can't change each other's.
void save_sync_people(const char *users);

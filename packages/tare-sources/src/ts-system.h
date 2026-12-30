/* SPDX-License-Identifier: MIT */

#pragma once

#include <glib.h>

#include "ts-source.h"

/* Where things are. The definitions and the state are system paths, for ts_paths_resolve().
 * The two programs are real paths, whatever the root is: a test puts others in their place. */
typedef struct {
	char	*root;
	char	*definitions;
	char	*state;
	char	*apt_get;
	char	*debconf;
	guint	 retry_seconds;	/* how long to wait when another program has apt's lock */
	guint	 retries;	/* how many times to run apt before giving up */
} TsPaths;

/* The root is "/", or the folder that a test uses in its place. */
TsPaths		*ts_paths_new		(const char	 *root);
void		 ts_paths_free		(TsPaths	 *paths);

/* The real path of a system path. Nothing else joins the root to a path.
 * NULL for a path that does not start with "/" or has ".." between its slashes, which could leave the root. Whoever
 * has a path that was read from a file, such as that of a key, must check for NULL. */
char		*ts_paths_resolve	(const TsPaths	 *paths,
					 const char	 *system_path);

/* Files to write and delete together, and to put back if apt can no longer read its sources. */
typedef struct _TsChange TsChange;

/* The paths must be there for as long as the change is. */
TsChange	*ts_change_new		(const TsPaths	 *paths);
void		 ts_change_free		(TsChange	 *change);

/* These take system paths, and do nothing until ts_change_apply(). A new file has mode 0644, in folders of mode
 * 0755 that are made if needed. One that is there keeps its mode, and its owner when root writes it: it can have a
 * password in it. It is no fault to delete a file that is not there.
 * With a path that ts_paths_resolve() does not take, ts_change_apply() fails before it changes anything. */
void		 ts_change_write	(TsChange	 *change,
					 const char	 *path,
					 GBytes		 *content);
/* Writes a file that has something of the source in it, with the permissions that the source has before the change,
 * whether the file is there or not. Without a source ts_change_apply() fails before it changes anything. */
void		 ts_change_write_copy	(TsChange	 *change,
					 const char	 *path,
					 GBytes		 *content,
					 const char	 *source);
void		 ts_change_delete	(TsChange	 *change,
					 const char	 *path);

/* Does it all, or fails with every file as it was: with TS_ERROR_APT_UNREADABLE and apt's reason when apt could
 * read its sources before and not after, and with TS_ERROR_FAILED when a file cannot be written or deleted.
 *
 * When apt could not read them before either, the change stays, and still_broken, which may be NULL, is apt's
 * reason after it. In every other case still_broken is set to NULL. A change can be applied once. */
gboolean	 ts_change_apply	(TsChange	 *change,
					 char		**still_broken,
					 GError		**error);

/* One file of sources on this computer, or one of Tare's definitions that is not on it. */
typedef struct {
	char		*name;		/* that of the file without its ending. The whole file name for an X.list
					 * beside an X.sources, and where it would still end in one of the two */
	char		*title;		/* to show, never empty */
	char		*address;	/* the host of its first address, or "" for one without a host */
	char		*path;		/* the system path of the file, or of where it would go */
	TsFile		*file;		/* NULL when it is not present or not readable */
	gboolean	 present;	/* on this computer */
	gboolean	 enabled;	/* at least one of its entries of type deb is on */
	gboolean	 readable;	/* FALSE for a file that cannot be read, which counts as on */
	gboolean	 predefined;	/* it has the name of a definition */
	gboolean	 can_switch;	/* also TRUE for one that is not present, which can be turned on */
	gboolean	 can_remove;	/* FALSE for one that is not present */
} TsRow;

/* Every file that apt reads its sources from, by title, and then the definitions that are not on this computer, by
 * title. A sources.list in which nothing is on is left out. A file that cannot be read is named on standard error,
 * and is a row all the same, so that it can be deleted.
 * Gives an array of TsRow, or fails with TS_ERROR_FAILED when the folder of sources cannot be read. */
GPtrArray	*ts_list		(const TsPaths	 *paths,
					 GError		**error);

/* The names of the sources that Tare predefines, sorted. None on a computer without definitions. */
GStrv		 ts_definition_names	(const TsPaths	 *paths);

/* One of them, with the key as text. Fails with TS_ERROR_UNKNOWN_NAME for any name that is not in
 * ts_definition_names(), so the name can be what a person gave. */
TsEntry		*ts_definition_entry	(const TsPaths	 *paths,
					 const char	 *name,
					 GError		**error);

/* The same source as Tare's installers wrote it before this package, with the key in a file.
 * It is not to be freed. NULL for any other name. */
const TsEntry	*ts_legacy_entry	(const char	 *name);

G_DEFINE_AUTOPTR_CLEANUP_FUNC (TsPaths, ts_paths_free)
G_DEFINE_AUTOPTR_CLEANUP_FUNC (TsChange, ts_change_free)

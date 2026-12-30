/* SPDX-License-Identifier: MIT */

#pragma once

#include <glib.h>

#include "ts-source.h"
#include "ts-system.h"

/* The commands that change this computer's sources. Each checks everything first and is one change, which is made
 * whole or not at all. The caller sees to it that no two run at once.
 *
 * The names are those that ts_list() gives, or it is TS_ERROR_UNKNOWN_NAME. An error of ts_change_apply() is
 * given as it is. */

/* What went well enough, but is worth saying. */
typedef struct {
	char		*still_broken;		/* why apt cannot read its sources, as before the change, or NULL */
	char		*update_failed;		/* why the lists were not updated, or NULL. It can be about any source
						 * on this computer, not only one that was changed */
	gboolean	 describes_apps;	/* for a source that was added: it has data about apps */
} TsOutcome;

/* Each command sets all of the outcome, also when it fails, and frees nothing that was in it. */
void		 ts_outcome_clear	(TsOutcome		 *outcome);

/* Turns sources on, and first adds those of Tare's that are not on this computer. One of Tare's takes the place of
 * every other copy of it. One that is on already is left as it is, also what is off inside it. A file of
 * priorities that a person changed is left, and named on standard error.
 * TS_ERROR_PROTECTED for sources.list, TS_ERROR_INVALID for a file with nothing in it to turn on, and
 * TS_ERROR_EXISTS when another file has one of Tare's sources on, together with more. */
gboolean	 ts_enable		(const TsPaths		 *paths,
					 const char *const	 *names,
					 gboolean		  update,
					 TsOutcome		 *outcome,
					 GError			**error);

/* Turns sources off and keeps their files, so that ts_enable() can give back exactly what they were.
 * TS_ERROR_PROTECTED for sources.list, and TS_ERROR_INVALID for a file that cannot be read. */
gboolean	 ts_disable		(const TsPaths		 *paths,
					 const char *const	 *names,
					 TsOutcome		 *outcome,
					 GError			**error);

/* Adds a source from text as ts_check_strict() takes it, once apt could download its lists.
 * TS_ERROR_EXISTS when its name is taken, or its address and suite are on this computer, on or off. */
gboolean	 ts_add			(const TsPaths		 *paths,
					 const char		 *name,
					 const char		 *text,
					 gssize			  length,
					 TsOutcome		 *outcome,
					 GError			**error);

/* The part of ts_add() after the strict check, for tests alone: it writes the entry as it is. */
gboolean	 ts_add_entry		(const TsPaths		 *paths,
					 const char		 *name,
					 const TsEntry		 *entry,
					 TsOutcome		 *outcome,
					 GError			**error);

/* Deletes a source, what Tare put beside it, and the key files that only it named.
 * TS_ERROR_PROTECTED for debian, tare and sources.list. */
gboolean	 ts_remove		(const TsPaths		 *paths,
					 const char		 *name,
					 TsOutcome		 *outcome,
					 GError			**error);

/* Replaces Tare's sources that are on this computer with the package's new definitions. It is in src/ts-refresh.c. */
gboolean	 ts_refresh		(const TsPaths		 *paths,
					 GError			**error);

G_DEFINE_AUTO_CLEANUP_CLEAR_FUNC (TsOutcome, ts_outcome_clear)

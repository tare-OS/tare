/* SPDX-License-Identifier: MIT */

#pragma once

#include <glib.h>

#include "ts-commands.h"
#include "ts-error.h"

/* What src/ts-refresh.c shares with the other commands. The functions are in src/ts-commands.c. Those that take a
 * Work add to its change, and nothing is done before work_apply(). */

#define CLAUDE "claude-desktop"

/* What a command works with. The rows follow what the change does to their files. */
typedef struct {
	const TsPaths	*paths;
	GPtrArray	*rows;		/* of TsRow */
	TsChange	*change;
	GPtrArray	*left;		/* the paths of files that stay, as a person changed them */
} Work;

void		 work_clear		(Work			 *work);

/* Makes the change, and then says which files it left. */
gboolean	 work_apply		(Work			 *work,
					 TsOutcome		 *outcome,
					 GError			**error);

/* Always gives FALSE, for a caller to return. */
gboolean	 refuse			(GError			**error,
					 TsError		  code,
					 const char		 *format,
					 ...) G_GNUC_PRINTF (3, 4);

/* Fails with G_FILE_ERROR_NOENT for a file that is not there. */
GBytes		*read_bytes		(const TsPaths		 *paths,
					 const char		 *path,
					 GError			**error);
gboolean	 has_bytes		(const TsPaths		 *paths,
					 const char		 *path,
					 GBytes			 *expected);

/* Whether there is anything with this path, also a link that leads nowhere. */
gboolean	 path_exists		(const TsPaths		 *paths,
					 const char		 *path);

/* The system paths of what a definition puts on the computer: its file, the copy that tells later whether a person
 * changed it, and its priorities. */
char		*get_source_path	(const char		 *name);
char		*get_copy_path		(Work			 *work,
					 const char		 *name);
char		*get_pref_path		(const char		 *name);

/* The path of the priorities that come with a definition, or NULL when it has none. */
char		*get_definition_pref	(Work			 *work,
					 const char		 *name);

/* What a definition has for the store. For each file with_file is called with its path in the definition
 * and the one it has on the computer. */
gboolean	 for_each_catalog_file	(Work			 *work,
					 const char		 *name,
					 gboolean		(*with_file) (Work	  *work,
									      const char  *from,
									      const char  *to,
									      GError	 **error),
					 GError			**error);

/* Puts a definition on the computer, with all that belongs to it. The source is what its file is to be, on or off:
 * it is written once, and what was kept of an earlier file is forgotten. With NULL that file stays as it is. */
gboolean	 write_definition	(Work			 *work,
					 const char		 *name,
					 GBytes			 *source,
					 GError			**error);

/* Deletes the key files that the row's file names and nothing else on the computer does. */
void		 remove_keys		(Work			 *work,
					 const TsRow		 *row);

/* Tells Claude's package not to add its own source, unless a person has told it what to do. */
gboolean	 set_claude_default	(Work			 *work,
					 GError			**error);

G_DEFINE_AUTO_CLEANUP_CLEAR_FUNC (Work, work_clear)

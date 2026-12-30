/* SPDX-License-Identifier: MIT */

#pragma once

#include <glib.h>

typedef enum {
	TS_FORMAT_DEB822,	/* a .sources file */
	TS_FORMAT_LIST		/* a .list file, and sources.list */
} TsFormat;

/* One stanza of a .sources file, or one line of a .list file. */
typedef struct {
	/* never NULL, may be empty */
	GStrv		 types;
	GStrv		 uris;
	GStrv		 suites;
	GStrv		 components;
	GStrv		 architectures;
	char		*signed_by;	/* a path, or the key as text: indent removed, "." lines empty,
					 * no newline at the end; or NULL */
	char		*title;		/* X-Tare-Name, or NULL */
	GStrv		 other_fields;	/* names of fields and options that are none of the above */
	gboolean	 enabled;
} TsEntry;

typedef struct {
	TsFormat	 format;
	char		*text;
	GPtrArray	*entries;	/* of TsEntry */
	/*< private >*/
	GArray		*spans;		/* where in the text each entry is */
} TsFile;

/* Fails with TS_ERROR_INVALID. A line of a .list file that is commented out is an entry that is off. */
TsFile		*ts_file_parse		(TsFormat	  format,
					 const char	 *text,
					 GError		**error);
void		 ts_file_free		(TsFile		 *file);

/* The text with its entries on or off. Entries that are so already keep their bytes,
 * and one of deb-src alone that is off stays off. */
char		*ts_file_set_enabled	(const TsFile	 *file,
					 gboolean	  enabled);

/* The text without one entry and the comments joined to it. NULL when no entry is left. */
char		*ts_file_without	(const TsFile	 *file,
					 guint		  index);

void		 ts_entry_free		(TsEntry	 *entry);

/* The entry as a stanza of a .sources file, ending in a newline.
 * The other fields are left out: only their names are known. */
char		*ts_entry_to_text	(const TsEntry	 *entry);

/* Whether the two have an address and a suite in common. */
gboolean	 ts_entry_same_place	(const TsEntry	 *a,
					 const TsEntry	 *b);

/* Whether every field but enabled is the same. The order of the words in a field does not matter,
 * and addresses are compared as in ts_entry_same_place(). Of the other fields only the names are compared.
 * Space at the end of signed_by does not matter. */
gboolean	 ts_entry_same_fields	(const TsEntry	 *a,
					 const TsEntry	 *b);

G_DEFINE_AUTOPTR_CLEANUP_FUNC (TsEntry, ts_entry_free)
G_DEFINE_AUTOPTR_CLEANUP_FUNC (TsFile, ts_file_free)

/* SPDX-License-Identifier: MIT */

#include <string.h>

#include "ts-check.h"
#include "ts-commands-private.h"
#include "ts-commands.h"
#include "ts-error.h"

/* The one source in a file, or NULL when there is none, more than one, or no file that could be read. */
static const TsEntry *
get_only_entry (const TsFile *file)
{
	return file != NULL && file->entries->len == 1 ? g_ptr_array_index (file->entries, 0) : NULL;
}

/* Reads a .sources file that is not in a row: a definition, or the copy of one. */
static TsFile *
read_source (const TsPaths *paths, const char *path, GError **error)
{
	g_autoptr(GBytes) content = read_bytes (paths, path, error);
	g_autofree char *text = NULL;
	const char *data;
	gsize length;

	if (content == NULL)
		return NULL;

	data = g_bytes_get_data (content, &length);
	if (length == 0 || length > TS_MAX_INPUT || memchr (data, '\0', length) != NULL) {
		refuse (error, TS_ERROR_INVALID, "%s is not a source", path);
		return NULL;
	}
	text = g_strndup (data, length);

	return ts_file_parse (TS_FORMAT_DEB822, text, error);
}

/* Whether the source is as Tare wrote it, on or off: this program earlier, or the installers. */
static gboolean
is_tares (Work *work, const char *name, const TsEntry *entry)
{
	const TsEntry *legacy = ts_legacy_entry (name);
	g_autofree char *copy_path = get_copy_path (work, name);
	g_autoptr(TsFile) copy_file = NULL;
	const TsEntry *copy;

	if (legacy != NULL && ts_entry_same_fields (entry, legacy))
		return TRUE;

	/* A copy that cannot be read is as good as none. */
	copy_file = read_source (work->paths, copy_path, NULL);
	copy = get_only_entry (copy_file);

	return copy != NULL && ts_entry_same_fields (entry, copy);
}

static gboolean
is_file_current (Work *work, const char *from, const char *to, GError **error)
{
	g_autoptr(GBytes) content = read_bytes (work->paths, from, error);

	return content != NULL && has_bytes (work->paths, to, content);
}

/* Whether all that belongs to the definition is up to date beside the source file. Any failure is one that
 * write_definition() finds too, and gives. */
static gboolean
is_rest_current (Work *work, const char *name)
{
	g_autofree char *from = g_strdup_printf ("%s/%s.sources", work->paths->definitions, name);
	g_autofree char *copy_path = get_copy_path (work, name);
	g_autofree char *defined_pref = get_definition_pref (work, name);
	g_autofree char *pref_path = get_pref_path (name);

	return is_file_current (work, from, copy_path, NULL) &&
	       /* One that is there and differs stays as it is. */
	       (defined_pref == NULL || path_exists (work->paths, pref_path)) &&
	       for_each_catalog_file (work, name, is_file_current, NULL);
}

/* Refuses when apt reads the definition's source from another file too, with another key: it takes no such two. One
 * without a key is no trouble to it.
 * When apt can read nothing even before the change, it cannot tell this, so it is not left to ts_change_apply(). */
static gboolean
check_other_files (Work *work, const TsRow *row, const TsEntry *definition, GError **error)
{
	for (guint i = 0; i < work->rows->len; i++) {
		const TsRow *other = g_ptr_array_index (work->rows, i);

		if (other == row || other->file == NULL)
			continue;

		for (guint j = 0; j < other->file->entries->len; j++) {
			const TsEntry *entry = g_ptr_array_index (other->file->entries, j);

			if (entry->enabled && entry->signed_by != NULL && ts_entry_same_place (entry, definition) &&
			    g_strcmp0 (entry->signed_by, definition->signed_by) != 0)
				return refuse (error, TS_ERROR_EXISTS,
					       "%s has this source too, with another key, so %s stays as it was",
					       other->path, row->path);
		}
	}

	return TRUE;
}

/* Puts the definition in the place of the row's file, on or off as that is. Gives what the file will be. */
static TsFile *
replace_source (Work *work, const TsRow *row, const TsEntry *entry, const TsEntry *definition, GError **error)
{
	g_autofree char *from = g_strdup_printf ("%s/%s.sources", work->paths->definitions, row->name);
	g_autoptr(TsFile) file = NULL;
	g_autoptr(GBytes) source = NULL;

	if (entry->enabled && !check_other_files (work, row, definition, error))
		return NULL;

	file = read_source (work->paths, from, error);
	if (file != NULL && !entry->enabled) {
		g_autofree char *text = ts_file_set_enabled (file, FALSE);

		ts_file_free (file);
		file = ts_file_parse (TS_FORMAT_DEB822, text, error);
	}
	if (file == NULL)
		return NULL;

	source = g_bytes_new (file->text, strlen (file->text));
	if (!write_definition (work, row->name, source, error))
		return NULL;
	remove_keys (work, row);

	return g_steal_pointer (&file);
}

/* Brings one of Tare's sources that is on this computer up to date, as one change. The rows are those of all the
 * sources, and follow it. */
static gboolean
refresh_source (const TsPaths *paths, GPtrArray *rows, TsRow *row, TsOutcome *outcome, GError **error)
{
	g_auto(Work) work = {
		.paths = paths,
		.rows = g_ptr_array_ref (rows),
		.change = ts_change_new (paths),
		.left = g_ptr_array_new_with_free_func (g_free),
	};
	g_autoptr(TsEntry) definition = ts_definition_entry (paths, row->name, error);
	g_autoptr(TsFile) file = NULL;
	const TsEntry *entry = get_only_entry (row->file);
	gboolean is_claude = g_str_equal (row->name, CLAUDE);
	gboolean is_changed = FALSE;

	if (definition == NULL)
		return FALSE;

	if (entry != NULL && ts_entry_same_fields (entry, definition)) {
		/* The file can have a person's comments in it, and what was kept of it still holds. */
		is_changed = !is_rest_current (&work, row->name);
		if (is_changed && !write_definition (&work, row->name, NULL, error))
			return FALSE;
	} else if (entry != NULL && is_tares (&work, row->name, entry)) {
		is_changed = TRUE;
		file = replace_source (&work, row, entry, definition, error);
		if (file == NULL)
			return FALSE;
	}
	if (!is_changed && !is_claude)
		return TRUE;

	/* Also for a source that a person changed: the package would add its own beside that one. */
	if (is_claude && !set_claude_default (&work, error))
		return FALSE;

	/* For Claude there may be nothing in the change, which then does nothing. */
	if (!work_apply (&work, outcome, error))
		return FALSE;

	if (file != NULL) {
		ts_file_free (row->file);
		row->file = g_steal_pointer (&file);
	}

	return TRUE;
}

/* The first error stays, with the message of each later one on a line of its own. */
static void
add_error (GError **all, GError *error)
{
	g_autofree char *message = NULL;

	if (*all == NULL) {
		*all = error;
		return;
	}

	message = g_strconcat ((*all)->message, "\n", error->message, NULL);
	g_free ((*all)->message);
	(*all)->message = g_steal_pointer (&message);
	g_error_free (error);
}

gboolean
ts_refresh (const TsPaths *paths, GError **error)
{
	g_autoptr(GPtrArray) rows = ts_list (paths, error);
	g_autofree char *still_broken = NULL;
	GError *failures = NULL;

	if (rows == NULL)
		return FALSE;

	for (guint i = 0; i < rows->len; i++) {
		TsRow *row = g_ptr_array_index (rows, i);
		g_autofree char *own_path = get_source_path (row->name);
		g_auto(TsOutcome) outcome = { 0 };
		GError *failure = NULL;

		/* A NAME.list was never Tare's. */
		if (!row->present || !row->predefined || !g_str_equal (row->path, own_path))
			continue;

		if (!refresh_source (paths, rows, row, &outcome, &failure)) {
			g_prefix_error (&failure, "%s: ", row->name);
			add_error (&failures, failure);
		}
		if (outcome.still_broken != NULL) {
			g_free (still_broken);
			still_broken = g_steal_pointer (&outcome.still_broken);
		}
	}

	if (still_broken != NULL)
		g_printerr ("tare-sources: apt cannot read its sources, as before: %s\n", still_broken);
	if (failures != NULL) {
		g_propagate_error (error, failures);
		return FALSE;
	}

	return TRUE;
}

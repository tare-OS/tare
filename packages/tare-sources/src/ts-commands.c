/* SPDX-License-Identifier: MIT */

/* For pipe2(). */
#define _GNU_SOURCE

#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <unistd.h>

#include <gio/gio.h>
#include <glib/gstdio.h>

#include "ts-apt.h"
#include "ts-check.h"
#include "ts-commands-private.h"
#include "ts-commands.h"
#include "ts-error.h"

#define SOURCES_LIST "/etc/apt/sources.list"
#define SOURCES_PARTS "/etc/apt/sources.list.d"
#define PREFERENCES_PARTS "/etc/apt/preferences.d"
#define KEYRINGS "/etc/apt/keyrings/"
#define CATALOGS "/usr/share/swcatalog"

/* The packages of these two add a source of their own, unless they are told not to. */
#define VSCODE "vscode"
#define VSCODE_ANSWER "code code/add-microsoft-repo boolean false\n"
#define CLAUDE_DEFAULT "/etc/default/claude-desktop"
#define CLAUDE_SETTING "^[[:space:]]*(export[[:space:]]+)?CLAUDE_DESKTOP_ADD_REPO="
#define CLAUDE_LINE "CLAUDE_DESKTOP_ADD_REPO=\"false\"\n"

void
work_clear (Work *work)
{
	g_clear_pointer (&work->rows, g_ptr_array_unref);
	g_clear_pointer (&work->change, ts_change_free);
	g_clear_pointer (&work->left, g_ptr_array_unref);
}

static gboolean
work_init (Work *work, const TsPaths *paths, GError **error)
{
	work->paths = paths;
	work->change = ts_change_new (paths);
	work->left = g_ptr_array_new_with_free_func (g_free);
	work->rows = ts_list (paths, error);

	return work->rows != NULL;
}

/* Makes the change, and then says which files it left. */
gboolean
work_apply (Work *work, TsOutcome *outcome, GError **error)
{
	if (!ts_change_apply (work->change, &outcome->still_broken, error))
		return FALSE;

	for (guint i = 0; i < work->left->len; i++)
		g_printerr ("tare-sources: %s was changed, so it stays\n", (const char *) g_ptr_array_index (work->left, i));

	return TRUE;
}

void
ts_outcome_clear (TsOutcome *outcome)
{
	g_clear_pointer (&outcome->still_broken, g_free);
	g_clear_pointer (&outcome->update_failed, g_free);
	outcome->describes_apps = FALSE;
}

/* Always gives FALSE, for a caller to return. */
gboolean
refuse (GError **error, TsError code, const char *format, ...)
{
	va_list arguments;

	va_start (arguments, format);
	if (error != NULL)
		*error = g_error_new_valist (TS_ERROR, (int) code, format, arguments);
	va_end (arguments);

	return FALSE;
}

/* Fails with G_FILE_ERROR_NOENT for a file that is not there. */
GBytes *
read_bytes (const TsPaths *paths, const char *path, GError **error)
{
	g_autofree char *full_path = ts_paths_resolve (paths, path);
	char *content;
	gsize length;

	if (full_path == NULL) {
		refuse (error, TS_ERROR_FAILED, "%s is not a full path", path);
		return NULL;
	}
	if (!g_file_get_contents (full_path, &content, &length, error))
		return NULL;

	return g_bytes_new_take (content, length);
}

static void
write_text (Work *work, const char *path, const char *text)
{
	g_autoptr(GBytes) bytes = g_bytes_new (text, strlen (text));

	ts_change_write (work->change, path, bytes);
}

/* Where the bytes of a source file from before or after it was turned off are kept. */
static char *
get_kept_path (Work *work, const char *path, const char *ending)
{
	g_autofree char *name = g_path_get_basename (path);

	return g_strconcat (work->paths->state, "/off/", name, ending, NULL);
}

static void
forget_kept (Work *work, const char *path)
{
	g_autofree char *before = get_kept_path (work, path, ".before");
	g_autofree char *after = get_kept_path (work, path, ".after");

	/* Nothing is kept of this one. What has its name is of the file sources.list in SOURCES_PARTS. */
	if (g_str_equal (path, SOURCES_LIST))
		return;

	ts_change_delete (work->change, before);
	ts_change_delete (work->change, after);
}

/* The one row with this name. */
static TsRow *
find_row (Work *work, const char *name, GError **error)
{
	TsRow *found = NULL;

	for (guint i = 0; i < work->rows->len; i++) {
		TsRow *row = g_ptr_array_index (work->rows, i);

		if (!g_str_equal (row->name, name))
			continue;
		if (found != NULL) {
			refuse (error, TS_ERROR_INVALID, "More than one source has the name “%s”", name);
			return NULL;
		}
		found = row;
	}
	if (found == NULL)
		refuse (error, TS_ERROR_UNKNOWN_NAME, "There is no source with the name “%s”", name);

	return found;
}

/* The row with this name, if it is one that can be turned on or off. */
static TsRow *
find_switch (Work *work, const char *name, GError **error)
{
	TsRow *row = find_row (work, name, error);

	if (row == NULL)
		return NULL;
	if (g_str_equal (row->path, SOURCES_LIST)) {
		refuse (error, TS_ERROR_PROTECTED, "%s cannot be turned on or off", row->path);
		return NULL;
	}
	if (!row->readable) {
		if (row->can_remove)
			refuse (error, TS_ERROR_INVALID, "%s cannot be read. Delete the source “%s”", row->path, name);
		else
			refuse (error, TS_ERROR_INVALID, "%s cannot be read, and has to be repaired", row->path);
		return NULL;
	}

	return row;
}

/* Gives an array of TsRow, each once, or NULL when one of the names is refused. */
static GPtrArray *
find_switches (Work *work, const char *const *names, GError **error)
{
	g_autoptr(GPtrArray) rows = g_ptr_array_new ();

	for (gsize i = 0; names[i] != NULL; i++) {
		TsRow *row = find_switch (work, names[i], error);

		if (row == NULL)
			return NULL;
		if (!g_ptr_array_find (rows, row, NULL))
			g_ptr_array_add (rows, row);
	}

	return g_steal_pointer (&rows);
}

/* Whether the file has an entry of type deb that is on, or one that is off. */
static gboolean
has_deb (const TsFile *file, gboolean enabled)
{
	for (guint i = 0; i < file->entries->len; i++) {
		const TsEntry *entry = g_ptr_array_index (file->entries, i);

		if (!entry->enabled == !enabled && g_strv_contains ((const char *const *) entry->types, "deb"))
			return TRUE;
	}

	return FALSE;
}

/* The first of the file's entries that is at the same place, or -1. */
static int
find_place (const TsFile *file, const TsEntry *entry)
{
	for (guint i = 0; i < file->entries->len; i++) {
		if (ts_entry_same_place (g_ptr_array_index (file->entries, i), entry))
			return (int) i;
	}

	return -1;
}

/* Whether one of the words is not among the others. */
static gboolean
has_other_word (GStrv words, GStrv others)
{
	for (gsize i = 0; words[i] != NULL; i++) {
		if (!g_strv_contains ((const char *const *) others, words[i]))
			return TRUE;
	}

	return FALSE;
}

/* Whether an entry has something for apt to read that the definition does not have. */
static gboolean
holds_more (const TsEntry *entry, const TsEntry *definition)
{
	/* An address can be written in more than one way, so each is compared as a place. */
	for (gsize i = 0; entry->uris[i] != NULL; i++) {
		char *uri[] = { entry->uris[i], NULL };
		TsEntry one = *definition;

		one.uris = uri;
		if (!ts_entry_same_place (&one, definition))
			return TRUE;
	}

	return has_other_word (entry->suites, definition->suites) ||
	       has_other_word (entry->components, definition->components) ||
	       has_other_word (entry->types, definition->types);
}

/* Whether the file has the definition's source, and nothing more at its place. What is off counts only when nothing
 * there is on. */
static gboolean
is_copy (const TsFile *file, const TsEntry *definition)
{
	gboolean has_on = FALSE;
	gboolean has_more_off = FALSE;

	for (guint i = 0; i < file->entries->len; i++) {
		const TsEntry *entry = g_ptr_array_index (file->entries, i);

		if (!ts_entry_same_place (entry, definition))
			continue;
		has_on |= entry->enabled;
		if (!holds_more (entry, definition))
			continue;
		if (entry->enabled)
			return FALSE;
		has_more_off = TRUE;
	}

	return has_on || (!has_more_off && find_place (file, definition) >= 0);
}

/* Takes the copies of a definition out of a file. One that holds more is a person's own: it is refused when apt
 * reads it, and stays when it is off. */
static gboolean
take_out_copies (Work *work, TsRow *row, const TsEntry *definition, const char *name, GError **error)
{
	guint index = 0;

	while (row->file != NULL && index < row->file->entries->len) {
		const TsEntry *entry = g_ptr_array_index (row->file->entries, index);
		g_autofree char *text = NULL;
		TsFile *file = NULL;

		if (!ts_entry_same_place (entry, definition) || (!entry->enabled && holds_more (entry, definition))) {
			index++;
			continue;
		}
		if (holds_more (entry, definition))
			return refuse (error, TS_ERROR_EXISTS,
				       "%s has the source “%s” together with other suites, components, addresses or types. "
				       "Take it out of that file by hand first", row->path, name);

		text = ts_file_without (row->file, index);

		if (text != NULL) {
			file = ts_file_parse (row->file->format, text, error);
			if (file == NULL)
				return FALSE;
			write_text (work, row->path, text);
		} else if (row->can_remove) {
			ts_change_delete (work->change, row->path);
		} else {
			/* Those of the system are never deleted. */
			write_text (work, row->path, "");
		}

		forget_kept (work, row->path);
		ts_file_free (row->file);
		row->file = file;
	}

	return TRUE;
}

/* Adds the system path of every file in the folder and those inside it. None when there is no such folder. */
static gboolean
list_files (const TsPaths *paths, const char *folder, GPtrArray *files, GError **error)
{
	g_autofree char *full_path = ts_paths_resolve (paths, folder);
	g_autoptr(GError) local_error = NULL;
	g_autoptr(GDir) dir = NULL;
	const char *name;

	if (full_path == NULL)
		return refuse (error, TS_ERROR_FAILED, "%s is not a full path", folder);

	dir = g_dir_open (full_path, 0, &local_error);
	if (dir == NULL) {
		if (g_error_matches (local_error, G_FILE_ERROR, G_FILE_ERROR_NOENT))
			return TRUE;
		g_propagate_error (error, g_steal_pointer (&local_error));
		return FALSE;
	}

	while ((name = g_dir_read_name (dir)) != NULL) {
		g_autofree char *path = g_build_filename (folder, name, NULL);
		g_autofree char *full_name = g_build_filename (full_path, name, NULL);

		if (!g_file_test (full_name, G_FILE_TEST_IS_DIR))
			g_ptr_array_add (files, g_steal_pointer (&path));
		else if (!list_files (paths, path, files, error))
			return FALSE;
	}

	return TRUE;
}

/* What a definition has for the store. For each file with_file is called with its path in the definition
 * and the one it has on the computer. */
gboolean
for_each_catalog_file (Work *work, const char *name,
		       gboolean (*with_file) (Work *work, const char *from, const char *to, GError **error),
		       GError **error)
{
	g_autofree char *folder = g_strdup_printf ("%s/%s.catalog", work->paths->definitions, name);
	g_autoptr(GPtrArray) files = g_ptr_array_new_with_free_func (g_free);

	if (!list_files (work->paths, folder, files, error))
		return FALSE;

	for (guint i = 0; i < files->len; i++) {
		const char *from = g_ptr_array_index (files, i);
		g_autofree char *to = g_strconcat (CATALOGS, from + strlen (folder), NULL);

		if (!with_file (work, from, to, error))
			return FALSE;
	}

	return TRUE;
}

static gboolean
copy_file (Work *work, const char *from, const char *to, GError **error)
{
	g_autoptr(GBytes) content = read_bytes (work->paths, from, error);

	if (content == NULL)
		return FALSE;
	ts_change_write (work->change, to, content);

	return TRUE;
}

/* Whether there is anything with this path, also a link that leads nowhere. */
gboolean
path_exists (const TsPaths *paths, const char *path)
{
	g_autofree char *full_path = ts_paths_resolve (paths, path);
	GStatBuf status;

	return full_path != NULL && g_lstat (full_path, &status) == 0;
}

gboolean
has_bytes (const TsPaths *paths, const char *path, GBytes *expected)
{
	g_autoptr(GBytes) content = read_bytes (paths, path, NULL);

	return content != NULL && g_bytes_equal (content, expected);
}

/* The same for a file that a person may have changed, which is then left. */
static gboolean
copy_unless_changed (Work *work, const char *from, const char *to, GError **error)
{
	g_autoptr(GBytes) content = read_bytes (work->paths, from, error);

	if (content == NULL)
		return FALSE;

	if (!path_exists (work->paths, to))
		ts_change_write (work->change, to, content);
	else if (!has_bytes (work->paths, to, content))
		g_ptr_array_add (work->left, g_strdup (to));

	return TRUE;
}

static gboolean
delete_copy (Work *work, G_GNUC_UNUSED const char *from, const char *to, G_GNUC_UNUSED GError **error)
{
	ts_change_delete (work->change, to);

	return TRUE;
}

/* The path of the priorities that come with a definition, or NULL when it has none. */
char *
get_definition_pref (Work *work, const char *name)
{
	g_autofree char *path = g_strdup_printf ("%s/%s.pref", work->paths->definitions, name);

	return path_exists (work->paths, path) ? g_steal_pointer (&path) : NULL;
}

/* The system path of a definition's file, and of the copy that tells later whether a person changed it. */
char *
get_source_path (const char *name)
{
	return g_strdup_printf ("%s/%s.sources", SOURCES_PARTS, name);
}

char *
get_copy_path (Work *work, const char *name)
{
	return g_strdup_printf ("%s/%s.sources", work->paths->state, name);
}

char *
get_pref_path (const char *name)
{
	return g_strdup_printf ("%s/%s.pref", PREFERENCES_PARTS, name);
}

gboolean
write_definition (Work *work, const char *name, GBytes *source, GError **error)
{
	g_autofree char *from = g_strdup_printf ("%s/%s.sources", work->paths->definitions, name);
	g_autofree char *copy_path = get_copy_path (work, name);
	g_autofree char *defined_pref = get_definition_pref (work, name);
	g_autofree char *pref_path = get_pref_path (name);

	if (source != NULL) {
		g_autofree char *path = get_source_path (name);

		ts_change_write (work->change, path, source);
		/* Of an earlier file with this name. */
		forget_kept (work, path);
	}

	if (!copy_file (work, from, copy_path, error))
		return FALSE;
	if (defined_pref != NULL && !copy_unless_changed (work, defined_pref, pref_path, error))
		return FALSE;

	return for_each_catalog_file (work, name, copy_file, error);
}

/* Sees to it that one of Tare's sources is there, and there only once. In is_new is whether it was written now. */
static gboolean
add_definition (Work *work, TsRow *row, gboolean *is_new, GError **error)
{
	g_autoptr(TsEntry) definition = ts_definition_entry (work->paths, row->name, error);
	g_autofree char *own_path = get_source_path (row->name);
	gboolean has_own_file = g_str_equal (row->path, own_path);
	gboolean is_empty;

	if (definition == NULL)
		return FALSE;

	is_empty = row->file == NULL || row->file->entries->len == 0;
	/* A .list file with the same source, such as the one of Claude's package, is a copy and not Tare's own.
	 * One that holds more is a source of the person's, with this name. */
	*is_new = is_empty || (!has_own_file && is_copy (row->file, definition));
	if (*is_new) {
		g_autofree char *from = g_strdup_printf ("%s/%s.sources", work->paths->definitions, row->name);
		g_autoptr(GBytes) source = read_bytes (work->paths, from, error);

		if (source == NULL)
			return FALSE;
		if (row->present && is_empty && !has_own_file) {
			ts_change_delete (work->change, row->path);
			forget_kept (work, row->path);
		}
		if (!write_definition (work, row->name, source, error))
			return FALSE;
	}

	/* A person made another source of this one, so what the other files have is no copy of it. */
	if (!*is_new && (!has_own_file || find_place (row->file, definition) < 0))
		return TRUE;
	/* Not write_definition(), as the copy it writes has to be of the file that is there. */
	if (!*is_new && !for_each_catalog_file (work, row->name, copy_file, error))
		return FALSE;

	for (guint i = 0; i < work->rows->len; i++) {
		TsRow *other = g_ptr_array_index (work->rows, i);

		if (!g_str_equal (other->path, own_path) && !take_out_copies (work, other, definition, row->name, error))
			return FALSE;
	}

	return TRUE;
}

/* Turns on a source that is on this computer: as it was before it was turned off, when that is known. */
static void
turn_on (Work *work, const TsRow *row)
{
	g_autofree char *before_path = get_kept_path (work, row->path, ".before");
	g_autofree char *after_path = get_kept_path (work, row->path, ".after");
	g_autoptr(GBytes) before = NULL;
	g_autoptr(GBytes) after = NULL;
	g_autoptr(GBytes) now = NULL;

	/* Nothing is left of one that was only a copy. */
	if (row->file == NULL || has_deb (row->file, TRUE) || !has_deb (row->file, FALSE))
		return;

	/* Without the two files, or when they cannot be read, there is still the other way. */
	before = read_bytes (work->paths, before_path, NULL);
	after = read_bytes (work->paths, after_path, NULL);
	now = g_bytes_new (row->file->text, strlen (row->file->text));

	if (before != NULL && after != NULL && g_bytes_equal (now, after)) {
		ts_change_write (work->change, row->path, before);
	} else {
		g_autofree char *text = ts_file_set_enabled (row->file, TRUE);

		write_text (work, row->path, text);
	}
	forget_kept (work, row->path);
}

/* Tells Claude's package not to add its own source, unless a person has told it what to do. */
gboolean
set_claude_default (Work *work, GError **error)
{
	g_autoptr(GRegex) setting = g_regex_new (CLAUDE_SETTING, G_REGEX_MULTILINE | G_REGEX_RAW, 0, NULL);
	g_autoptr(GBytes) old = NULL;
	g_autoptr(GBytes) new = NULL;
	g_autoptr(GError) local_error = NULL;
	GByteArray *content = NULL;
	const char *text = NULL;
	gsize length = 0;

	old = read_bytes (work->paths, CLAUDE_DEFAULT, &local_error);
	if (old != NULL) {
		text = g_bytes_get_data (old, &length);
	} else if (!g_error_matches (local_error, G_FILE_ERROR, G_FILE_ERROR_NOENT)) {
		g_propagate_error (error, g_steal_pointer (&local_error));
		return FALSE;
	}

	if (length > 0 && g_regex_match_full (setting, text, (gssize) length, 0, 0, NULL, NULL))
		return TRUE;

	content = g_byte_array_new ();
	if (length > 0) {
		g_byte_array_append (content, (const guint8 *) text, (guint) length);
		if (text[length - 1] != '\n')
			g_byte_array_append (content, (const guint8 *) "\n", 1);
	}
	g_byte_array_append (content, (const guint8 *) CLAUDE_LINE, strlen (CLAUDE_LINE));
	new = g_byte_array_free_to_bytes (content);
	ts_change_write (work->change, CLAUDE_DEFAULT, new);

	return TRUE;
}

/* A pipe that already holds the text, and has room for a few lines. */
static int
make_input (const char *text, GError **error)
{
	int ends[2];
	gsize length = strlen (text);

	if (pipe2 (ends, O_CLOEXEC) != 0) {
		refuse (error, TS_ERROR_FAILED, "A pipe could not be made: %s", g_strerror (errno));
		return -1;
	}
	if (write (ends[1], text, length) != (gssize) length) {
		refuse (error, TS_ERROR_FAILED, "A pipe could not be written: %s", g_strerror (errno));
		close (ends[0]);
		ends[0] = -1;
	}
	close (ends[1]);

	return ends[0];
}

/* ts_run() gives a program no input, and this one takes its answers there. */
static gboolean
run_debconf (const TsPaths *paths, const char *answers, GError **error)
{
	const char *const argv[] = { "/usr/bin/timeout", "--kill-after=5", "60", paths->debconf, NULL };
	char *const environment[] = {
		"PATH=/usr/sbin:/usr/bin:/sbin:/bin", "LC_ALL=C", "DEBIAN_FRONTEND=noninteractive", NULL
	};
	g_autoptr(GSubprocessLauncher) launcher = NULL;
	g_autoptr(GSubprocess) process = NULL;
	int input = make_input (answers, error);

	if (input < 0)
		return FALSE;

	launcher = g_subprocess_launcher_new (G_SUBPROCESS_FLAGS_STDOUT_SILENCE | G_SUBPROCESS_FLAGS_STDERR_SILENCE);
	g_subprocess_launcher_set_environ (launcher, (char **) environment);
	g_subprocess_launcher_take_stdin_fd (launcher, input);
	process = g_subprocess_launcher_spawnv (launcher, argv, error);

	return process != NULL && g_subprocess_wait_check (process, NULL, error);
}

static void
set_vscode_answer (const TsPaths *paths)
{
	g_autoptr(GError) error = NULL;

	if (!run_debconf (paths, VSCODE_ANSWER, &error))
		g_printerr ("tare-sources: debconf could not be told that VS Code's package must not add its own source: %s\n",
			    error->message);
}

static void
update_lists (const TsPaths *paths, TsOutcome *outcome)
{
	g_autoptr(GError) error = NULL;

	if (!ts_apt_update (paths, &error))
		outcome->update_failed = g_strdup (error->message);
}

/* Whether enable has something to turn on in the file, or can put a definition in its place. */
static gboolean
check_content (const TsRow *row, GError **error)
{
	if (!row->present || has_deb (row->file, TRUE) || has_deb (row->file, FALSE))
		return TRUE;
	if (row->predefined && row->file->entries->len == 0)
		return TRUE;

	return refuse (error, TS_ERROR_INVALID, "%s has no source of type deb to turn on", row->path);
}

gboolean
ts_enable (const TsPaths *paths, const char *const *names, gboolean update, TsOutcome *outcome, GError **error)
{
	g_auto(Work) work = { 0 };
	g_autoptr(GPtrArray) rows = NULL;
	g_autoptr(GPtrArray) there = g_ptr_array_new ();

	*outcome = (TsOutcome) { 0 };
	if (!work_init (&work, paths, error))
		return FALSE;

	rows = find_switches (&work, names, error);
	if (rows == NULL)
		return FALSE;
	for (guint i = 0; i < rows->len; i++) {
		if (!check_content (g_ptr_array_index (rows, i), error))
			return FALSE;
	}

	/* All the copies go first, as they can be in a file that is to be turned on. */
	for (guint i = 0; i < rows->len; i++) {
		TsRow *row = g_ptr_array_index (rows, i);
		gboolean is_new = FALSE;

		if (row->predefined && !add_definition (&work, row, &is_new, error))
			return FALSE;
		if (!is_new)
			g_ptr_array_add (there, row);
	}
	for (guint i = 0; i < there->len; i++)
		turn_on (&work, g_ptr_array_index (there, i));

	if (g_strv_contains (names, CLAUDE) && !set_claude_default (&work, error))
		return FALSE;

	if (!work_apply (&work, outcome, error))
		return FALSE;

	if (g_strv_contains (names, VSCODE))
		set_vscode_answer (paths);
	if (update)
		update_lists (paths, outcome);

	return TRUE;
}

static void
turn_off (Work *work, const TsRow *row)
{
	g_autofree char *before_path = get_kept_path (work, row->path, ".before");
	g_autofree char *after_path = get_kept_path (work, row->path, ".after");
	g_autofree char *text = ts_file_set_enabled (row->file, FALSE);

	g_autoptr(GBytes) before = g_bytes_new (row->file->text, strlen (row->file->text));
	g_autoptr(GBytes) after = g_bytes_new (text, strlen (text));

	/* Its address can have a password in it, so nobody can read these who could not read the file. */
	ts_change_write_copy (work->change, before_path, before, row->path);
	ts_change_write_copy (work->change, after_path, after, row->path);
	ts_change_write (work->change, row->path, after);
}

gboolean
ts_disable (const TsPaths *paths, const char *const *names, TsOutcome *outcome, GError **error)
{
	g_auto(Work) work = { 0 };
	g_autoptr(GPtrArray) rows = NULL;

	*outcome = (TsOutcome) { 0 };
	if (!work_init (&work, paths, error))
		return FALSE;

	rows = find_switches (&work, names, error);
	if (rows == NULL)
		return FALSE;

	for (guint i = 0; i < rows->len; i++) {
		const TsRow *row = g_ptr_array_index (rows, i);

		/* What is kept of one that is off already must stay. */
		if (row->present && row->enabled)
			turn_off (&work, row);
	}

	return work_apply (&work, outcome, error);
}

static gboolean
check_name_is_free (Work *work, const char *name, GError **error)
{
	const char *const endings[] = { ".sources", ".list" };

	for (guint i = 0; i < work->rows->len; i++) {
		const TsRow *row = g_ptr_array_index (work->rows, i);

		if (g_str_equal (row->name, name))
			return refuse (error, TS_ERROR_EXISTS, "The name “%s” is that of the source “%s”", name, row->title);
	}

	for (gsize i = 0; i < G_N_ELEMENTS (endings); i++) {
		g_autofree char *path = g_strconcat (SOURCES_PARTS "/", name, endings[i], NULL);

		if (path_exists (work->paths, path))
			return refuse (error, TS_ERROR_EXISTS, "The name “%s” is taken: there is a %s", name, path);
	}

	return TRUE;
}

static gboolean
check_place_is_free (Work *work, const TsEntry *entry, GError **error)
{
	for (guint i = 0; i < work->rows->len; i++) {
		const TsRow *row = g_ptr_array_index (work->rows, i);

		if (row->file != NULL && find_place (row->file, entry) >= 0)
			return refuse (error, TS_ERROR_EXISTS, "This source is on this computer already: it is “%s”%s", row->title,
				       row->enabled ? "" : ", which is off");
	}

	return TRUE;
}

gboolean
ts_add_entry (const TsPaths *paths, const char *name, const TsEntry *entry, TsOutcome *outcome, GError **error)
{
	g_auto(Work) work = { 0 };
	g_autofree char *path = NULL;
	g_autofree char *text = NULL;
	gboolean describes_apps = FALSE;

	*outcome = (TsOutcome) { 0 };
	if (!ts_check_name (name, error) ||
	    !work_init (&work, paths, error) ||
	    !check_name_is_free (&work, name, error) ||
	    !check_place_is_free (&work, entry, error) ||
	    !ts_apt_try (paths, entry, &describes_apps, error))
		return FALSE;

	path = get_source_path (name);
	text = ts_entry_to_text (entry);
	write_text (&work, path, text);
	/* Of an earlier file with this name. */
	forget_kept (&work, path);
	if (!work_apply (&work, outcome, error))
		return FALSE;

	outcome->describes_apps = describes_apps;
	update_lists (paths, outcome);

	return TRUE;
}

gboolean
ts_add (const TsPaths *paths, const char *name, const char *text, gssize length, TsOutcome *outcome, GError **error)
{
	g_autoptr(TsEntry) entry = NULL;

	*outcome = (TsOutcome) { 0 };
	entry = ts_check_strict (text, length, error);

	return entry != NULL && ts_add_entry (paths, name, entry, outcome, error);
}

/* Whether the path is that of a file directly in the folder of key files. */
static gboolean
is_key_file (const TsPaths *paths, const char *path)
{
	g_autofree char *full_path = NULL;

	if (!g_str_has_prefix (path, KEYRINGS) || strchr (path + strlen (KEYRINGS), '/') != NULL)
		return FALSE;
	full_path = ts_paths_resolve (paths, path);

	return full_path != NULL && g_file_test (full_path, G_FILE_TEST_IS_REGULAR);
}

/* Whether the entry names the key file, however the path is written. */
static gboolean
names_key (const TsEntry *entry, const char *key)
{
	g_auto(GStrv) words = g_strsplit_set (entry->signed_by != NULL ? entry->signed_by : "", ", \t\n", -1);

	for (gsize i = 0; words[i] != NULL; i++) {
		g_autofree char *path = NULL;

		if (*words[i] != '/')
			continue;
		path = g_canonicalize_filename (words[i], "/");
		if (g_str_equal (path, key))
			return TRUE;
	}

	return FALSE;
}

static gboolean
file_names_key (const TsFile *file, const char *key)
{
	for (guint i = 0; i < file->entries->len; i++) {
		if (names_key (g_ptr_array_index (file->entries, i), key))
			return TRUE;
	}

	return FALSE;
}

/* The same for sources.list when nothing in it is on: ts_list() leaves it out, but a person can turn it on. */
static gboolean
sources_list_names_key (const TsPaths *paths, const char *key)
{
	g_autoptr(GBytes) content = NULL;
	g_autofree char *text = NULL;
	g_autoptr(TsFile) file = NULL;

	if (!path_exists (paths, SOURCES_LIST))
		return FALSE;

	content = read_bytes (paths, SOURCES_LIST, NULL);
	if (content != NULL) {
		text = g_strndup (g_bytes_get_data (content, NULL), g_bytes_get_size (content));
		file = ts_file_parse (TS_FORMAT_LIST, text != NULL ? text : "", NULL);
	}

	return file == NULL || file_names_key (file, key);
}

static gboolean
is_key_used (Work *work, const TsRow *removed, const char *key)
{
	gboolean has_sources_list = FALSE;

	for (guint i = 0; i < work->rows->len; i++) {
		const TsRow *row = g_ptr_array_index (work->rows, i);

		if (g_str_equal (row->path, SOURCES_LIST))
			has_sources_list = TRUE;
		if (row == removed || !row->present)
			continue;
		/* A file that cannot be read may name it. */
		if (row->file == NULL || file_names_key (row->file, key))
			return TRUE;
	}

	return !has_sources_list && sources_list_names_key (work->paths, key);
}

void
remove_keys (Work *work, const TsRow *row)
{
	for (guint i = 0; row->file != NULL && i < row->file->entries->len; i++) {
		const TsEntry *entry = g_ptr_array_index (row->file->entries, i);
		const char *key = entry->signed_by;

		if (key != NULL && is_key_file (work->paths, key) && !is_key_used (work, row, key))
			ts_change_delete (work->change, key);
	}
}

/* Deletes what write_definition() put beside the source, but not priorities that a person changed. */
static gboolean
remove_definition (Work *work, const char *name, GError **error)
{
	g_autofree char *copy_path = get_copy_path (work, name);
	g_autofree char *pref_path = get_pref_path (name);
	g_autofree char *defined_pref = get_definition_pref (work, name);

	ts_change_delete (work->change, copy_path);

	if (defined_pref != NULL && path_exists (work->paths, pref_path)) {
		g_autoptr(GBytes) pref = read_bytes (work->paths, defined_pref, error);

		if (pref == NULL)
			return FALSE;
		if (has_bytes (work->paths, pref_path, pref))
			ts_change_delete (work->change, pref_path);
		else
			g_ptr_array_add (work->left, g_steal_pointer (&pref_path));
	}

	return for_each_catalog_file (work, name, delete_copy, error);
}

gboolean
ts_remove (const TsPaths *paths, const char *name, TsOutcome *outcome, GError **error)
{
	g_auto(Work) work = { 0 };
	const TsRow *row;

	*outcome = (TsOutcome) { 0 };
	if (!work_init (&work, paths, error))
		return FALSE;

	row = find_row (&work, name, error);
	if (row == NULL)
		return FALSE;
	if (!row->present)
		return refuse (error, TS_ERROR_UNKNOWN_NAME, "The source “%s” is not on this computer", name);
	if (!row->can_remove)
		return refuse (error, TS_ERROR_PROTECTED, "The source “%s” belongs to the system and cannot be deleted", name);

	ts_change_delete (work.change, row->path);
	forget_kept (&work, row->path);
	remove_keys (&work, row);
	if (row->predefined && !remove_definition (&work, name, error))
		return FALSE;

	return work_apply (&work, outcome, error);
}

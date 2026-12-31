/* SPDX-License-Identifier: MIT */

#include <errno.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include <glib/gstdio.h>

#include "ts-apt.h"
#include "ts-check.h"
#include "ts-error.h"
#include "ts-system.h"

#define SOURCES_LIST "/etc/apt/sources.list"
#define SOURCES_PARTS "/etc/apt/sources.list.d"

TsPaths *
ts_paths_new (const char *root)
{
	TsPaths *paths = g_new0 (TsPaths, 1);
	gboolean is_real;

	paths->root = g_canonicalize_filename (root, NULL);
	paths->definitions = g_strdup ("/usr/share/tare/sources");
	paths->state = g_strdup ("/var/lib/tare-sources");
	paths->apt_get = g_strdup ("/usr/bin/apt-get");
	paths->debconf = g_strdup ("/usr/bin/debconf-set-selections");

	is_real = g_str_equal (paths->root, "/");
	paths->retry_seconds = is_real ? 5 : 0;
	paths->retries = is_real ? 60 : 3;

	return paths;
}

void
ts_paths_free (TsPaths *paths)
{
	g_free (paths->root);
	g_free (paths->definitions);
	g_free (paths->state);
	g_free (paths->apt_get);
	g_free (paths->debconf);
	g_free (paths);
}

char *
ts_paths_resolve (const TsPaths *paths, const char *system_path)
{
	g_auto(GStrv) names = g_strsplit (system_path, "/", -1);

	/* Not made into a path without "..": that would be another file than the one that was named. */
	if (*system_path != '/' || g_strv_contains ((const char *const *) names, ".."))
		return NULL;

	return g_build_filename (paths->root, system_path, NULL);
}

/* One file to write or delete, and what was there before. */
typedef struct {
	char		*path;		/* the real one */
	GBytes		*content;	/* NULL to delete it */
	char		*source;	/* the real path of the file whose permissions it gets, or NULL for its own */
	int		 mode;		/* what it gets when it is written */
	gboolean	 begun;		/* there may be something to put back */

	gboolean	 existed;
	char		*old_target;	/* of a symbolic link, or NULL */
	GBytes		*old_content;	/* of a file, or NULL */
	GStatBuf	 old_status;
	uid_t		 old_owner;	/* of the file, also when old_status is that of a link to it */
	gid_t		 old_group;
} Step;

struct _TsChange {
	const TsPaths	*paths;
	GPtrArray	*steps;		/* of Step */
	char		*refused;	/* the first path that ts_paths_resolve() does not take, or NULL */
	gboolean	 applied;
};

static void
step_free (Step *step)
{
	g_free (step->path);
	g_clear_pointer (&step->content, g_bytes_unref);
	g_free (step->source);
	g_free (step->old_target);
	g_clear_pointer (&step->old_content, g_bytes_unref);
	g_free (step);
}

/* Always gives FALSE, for a caller to return. */
static gboolean
fail (GError **error, const char *path, const char *what, const char *reason)
{
	g_set_error (error, TS_ERROR, TS_ERROR_FAILED, "%s %s: %s", path, what, reason);

	return FALSE;
}

/* Keeps what step_undo() needs. */
static gboolean
step_remember (Step *step, GError **error)
{
	g_autoptr(GError) local_error = NULL;
	char *content;
	gsize length;

	if (g_lstat (step->path, &step->old_status) != 0) {
		if (errno == ENOENT)
			return TRUE;
		return fail (error, step->path, "could not be read", g_strerror (errno));
	}
	step->existed = TRUE;

	if (S_ISLNK (step->old_status.st_mode)) {
		step->old_target = g_file_read_link (step->path, &local_error);
		if (step->old_target == NULL)
			return fail (error, step->path, "could not be read", local_error->message);
		return TRUE;
	}

	if (!S_ISREG (step->old_status.st_mode))
		return fail (error, step->path, "could not be changed", "It is not a file");

	if (!g_file_get_contents (step->path, &content, &length, &local_error))
		return fail (error, step->path, "could not be read", local_error->message);
	step->old_content = g_bytes_new_take (content, length);

	return TRUE;
}

/* Finds the mode to write with. That of a link is the one of the file it leads to, which is what it let read. */
static gboolean
step_find_mode (Step *step, GError **error)
{
	GStatBuf status;

	step->mode = 0644;
	if (step->source != NULL) {
		if (g_stat (step->source, &status) != 0)
			return fail (error, step->source, "could not be read", g_strerror (errno));
		step->mode = (int) (status.st_mode & 0777);
	} else if (step->existed && g_stat (step->path, &status) == 0) {
		step->mode = (int) (status.st_mode & 07777);
		step->old_owner = status.st_uid;
		step->old_group = status.st_gid;
	}

	return TRUE;
}

/* Whole or not at all. A file that is there keeps its mode: the one given is for a new file. */
static gboolean
write_file (const char *path, GBytes *content, int mode, GError **error)
{
	g_autoptr(GError) local_error = NULL;
	gsize length;
	const char *data = g_bytes_get_data (content, &length);

	/* Empty bytes have no data. */
	if (!g_file_set_contents_full (path, data != NULL ? data : "", (gssize) length,
				       G_FILE_SET_CONTENTS_CONSISTENT | G_FILE_SET_CONTENTS_DURABLE, mode, &local_error))
		return fail (error, path, "could not be written", local_error->message);

	return TRUE;
}

/* Not finding it is as good. */
static gboolean
delete_file (const char *path, GError **error)
{
	if (g_unlink (path) != 0 && errno != ENOENT)
		return fail (error, path, "could not be deleted", g_strerror (errno));

	return TRUE;
}

static gboolean
step_do (Step *step, GError **error)
{
	g_autofree char *folder = NULL;

	if (step->content == NULL) {
		step->begun = delete_file (step->path, error);
		return step->begun;
	}

	folder = g_path_get_dirname (step->path);
	if (g_mkdir_with_parents (folder, 0755) != 0)
		return fail (error, folder, "could not be made", g_strerror (errno));

	/* An old copy may have a wider mode, which the new one would have for a moment. */
	if (step->source != NULL) {
		if (!delete_file (step->path, error))
			return FALSE;
		step->begun = TRUE;
	}

	if (!write_file (step->path, step->content, step->mode, error))
		return FALSE;
	step->begun = TRUE;
	/* The owner first, as a change of owner can take away a part of the mode. */
	if (step->existed && step->source == NULL && geteuid () == 0 &&
	    lchown (step->path, step->old_owner, step->old_group) != 0)
		return fail (error, step->path, "could not get its owner", g_strerror (errno));
	if (g_chmod (step->path, step->mode) != 0)
		return fail (error, step->path, "could not get its mode", g_strerror (errno));

	return TRUE;
}

static gboolean
step_undo (Step *step, GError **error)
{
	const GStatBuf *status = &step->old_status;

	if (!step->existed)
		return delete_file (step->path, error);

	if (step->old_target != NULL) {
		if (!delete_file (step->path, error))
			return FALSE;
		if (symlink (step->old_target, step->path) != 0)
			return fail (error, step->path, "could not be written", g_strerror (errno));
		return TRUE;
	}

	/* Nobody else can read it until it has its own owner and mode again. What was written may be there or not. */
	if (g_chmod (step->path, 0600) != 0 && errno != ENOENT)
		return fail (error, step->path, "could not be written", g_strerror (errno));
	if (!write_file (step->path, step->old_content, 0600, error))
		return FALSE;
	if (lchown (step->path, status->st_uid, status->st_gid) != 0 ||
	    g_chmod (step->path, (int) (status->st_mode & 07777)) != 0)
		return fail (error, step->path, "could not get its owner and mode back", g_strerror (errno));

	return TRUE;
}

/* Puts back what was done. The error, which is there already, also names what could not be
 * put back. */
static void
undo (TsChange *change, GError **error)
{
	for (guint i = 0; i < change->steps->len; i++) {
		Step *step = g_ptr_array_index (change->steps, i);
		g_autoptr(GError) local_error = NULL;

		if (step->begun && !step_undo (step, &local_error) && error != NULL) {
			g_autofree char *message = g_strdup_printf ("%s. It was not put back as it was: %s",
								    (*error)->message, local_error->message);

			g_free ((*error)->message);
			(*error)->message = g_steal_pointer (&message);
		}
	}
}

static gboolean
apply (TsChange *change, char **still_broken, GError **error)
{
	gboolean could_read;
	g_autofree char *reason = NULL;

	if (change->refused != NULL)
		return fail (error, change->refused, "could not be changed", "It is not a full path");

	/* All of them before any is changed, as a path may be there twice. */
	for (guint i = 0; i < change->steps->len; i++) {
		Step *step = g_ptr_array_index (change->steps, i);

		if (!step_remember (step, error) || (step->content != NULL && !step_find_mode (step, error)))
			return FALSE;
	}

	could_read = ts_apt_can_read (change->paths, NULL);

	for (guint i = 0; i < change->steps->len; i++) {
		if (!step_do (g_ptr_array_index (change->steps, i), error)) {
			undo (change, error);
			return FALSE;
		}
	}

	if (ts_apt_can_read (change->paths, &reason))
		return TRUE;

	if (could_read) {
		g_set_error_literal (error, TS_ERROR, TS_ERROR_APT_UNREADABLE, reason);
		undo (change, error);
		return FALSE;
	}

	if (still_broken != NULL)
		*still_broken = g_steal_pointer (&reason);

	return TRUE;
}

TsChange *
ts_change_new (const TsPaths *paths)
{
	TsChange *change = g_new0 (TsChange, 1);

	change->paths = paths;
	change->steps = g_ptr_array_new_with_free_func ((GDestroyNotify) step_free);

	return change;
}

void
ts_change_free (TsChange *change)
{
	g_ptr_array_unref (change->steps);
	g_free (change->refused);
	g_free (change);
}

/* The content is NULL to delete the file, and the source for one that is no copy. */
static void
add_step (TsChange *change, const char *path, GBytes *content, const char *source)
{
	g_autofree char *full_path = ts_paths_resolve (change->paths, path);
	g_autofree char *full_source = source != NULL ? ts_paths_resolve (change->paths, source) : NULL;
	Step *step;

	if (full_path == NULL || (source != NULL && full_source == NULL)) {
		if (change->refused == NULL)
			change->refused = g_strdup (full_path == NULL ? path : source);
		return;
	}

	step = g_new0 (Step, 1);
	step->path = g_steal_pointer (&full_path);
	step->content = content != NULL ? g_bytes_ref (content) : NULL;
	step->source = g_steal_pointer (&full_source);
	g_ptr_array_add (change->steps, step);
}

void
ts_change_write (TsChange *change, const char *path, GBytes *content)
{
	add_step (change, path, content, NULL);
}

void
ts_change_write_copy (TsChange *change, const char *path, GBytes *content, const char *source)
{
	add_step (change, path, content, source);
}

void
ts_change_delete (TsChange *change, const char *path)
{
	add_step (change, path, NULL, NULL);
}

gboolean
ts_change_apply (TsChange *change, char **still_broken, GError **error)
{
	gboolean result;
	mode_t mask;

	if (still_broken != NULL)
		*still_broken = NULL;
	if (change->applied) {
		g_set_error_literal (error, TS_ERROR, TS_ERROR_FAILED, "This change was already made");
		return FALSE;
	}
	change->applied = TRUE;

	/* The modes of what is made do not depend on who starts the program. */
	mask = umask (022);
	result = apply (change, still_broken, error);
	umask (mask);

	return result;
}

#define WORDS(...) ((char *[]) { __VA_ARGS__, NULL })
#define NO_WORDS ((char *[]) { NULL })
#define LEGACY(address, suite, component_words, key_file) { \
	.types = WORDS ("deb"), \
	.uris = WORDS (address), \
	.suites = WORDS (suite), \
	.components = component_words, \
	.architectures = WORDS ("amd64"), \
	.signed_by = "/etc/apt/keyrings/" key_file, \
	.other_fields = NO_WORDS, \
	.enabled = TRUE, \
}

/* What install.sh and debian-late.sh wrote. This does not change when a definition does. */
static const struct {
	const char	*name;
	TsEntry		 entry;
} legacy_entries[] = {
	{ "github-cli", LEGACY ("https://cli.github.com/packages", "stable", WORDS ("main"), "github-cli.gpg") },
	{ "mozilla", LEGACY ("https://packages.mozilla.org/apt", "mozilla", WORDS ("main"), "mozilla.gpg") },
	{ "nvidia", LEGACY ("https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/", "/", NO_WORDS,
			    "nvidia.gpg") },
	{ "docker", LEGACY ("https://download.docker.com/linux/debian", "trixie", WORDS ("stable"), "docker.gpg") },
	{ "vscode", LEGACY ("https://packages.microsoft.com/repos/code", "stable", WORDS ("main"),
			    "packages.microsoft.asc") },
	{ "claude-desktop", LEGACY ("https://downloads.claude.ai/claude-desktop/apt/stable", "stable", WORDS ("main"),
				    "downloads.claude.ai.asc") },
};

const TsEntry *
ts_legacy_entry (const char *name)
{
	for (gsize i = 0; i < G_N_ELEMENTS (legacy_entries); i++) {
		if (g_str_equal (legacy_entries[i].name, name))
			return &legacy_entries[i].entry;
	}

	return NULL;
}

static void
row_free (TsRow *row)
{
	g_free (row->name);
	g_free (row->title);
	g_free (row->address);
	g_free (row->path);
	ts_file_free (row->file);
	g_free (row);
}

static void
warn_unreadable (const char *path, const GError *error)
{
	g_printerr ("tare-sources: %s cannot be read: %s\n", path, error->message);
}

/* Whether apt reads a file with this name in a folder of sources. It leaves out the others,
 * such as "docker.sources.save". */
static gboolean
is_source_name (const char *name)
{
	if (*name == '.' || !(g_str_has_suffix (name, ".sources") || g_str_has_suffix (name, ".list")))
		return FALSE;

	for (const char *c = name; *c != '\0'; c++) {
		if (!g_ascii_isalnum (*c) && strchr ("_-.:", *c) == NULL)
			return FALSE;
	}

	return TRUE;
}

static int
compare_words (gconstpointer a, gconstpointer b)
{
	return strcmp (*(const char *const *) a, *(const char *const *) b);
}

/* The names of the files of sources in a folder, sorted. None when there is no such folder. */
static GStrv
list_folder (const TsPaths *paths, const char *folder, GError **error)
{
	g_autofree char *full_path = ts_paths_resolve (paths, folder);
	g_autoptr(GPtrArray) names = g_ptr_array_new_with_free_func (g_free);
	g_autoptr(GDir) dir = NULL;
	g_autoptr(GError) local_error = NULL;
	const char *name;

	if (full_path == NULL) {
		fail (error, folder, "could not be read", "It is not a system path");
		return NULL;
	}

	dir = g_dir_open (full_path, 0, &local_error);
	if (dir == NULL && !g_error_matches (local_error, G_FILE_ERROR, G_FILE_ERROR_NOENT)) {
		fail (error, folder, "could not be read", local_error->message);
		return NULL;
	}

	while (dir != NULL && (name = g_dir_read_name (dir)) != NULL) {
		g_autofree char *system_path = g_build_filename (folder, name, NULL);
		g_autofree char *path = ts_paths_resolve (paths, system_path);

		if (path != NULL && is_source_name (name) && g_file_test (path, G_FILE_TEST_IS_REGULAR))
			g_ptr_array_add (names, g_strdup (name));
	}
	g_ptr_array_sort (names, compare_words);
	g_ptr_array_add (names, NULL);

	return (GStrv) g_ptr_array_steal (names, NULL);
}

/* The whole file, which must be text of at most TS_MAX_INPUT bytes. */
static char *
read_text (const TsPaths *paths, const char *path, GError **error)
{
	g_autofree char *full_path = ts_paths_resolve (paths, path);
	g_autofree char *text = NULL;
	GStatBuf status;
	gsize length;

	if (full_path == NULL) {
		g_set_error_literal (error, TS_ERROR, TS_ERROR_FAILED, "It is not a system path");
		return NULL;
	}

	/* Before all of it is in memory. */
	if (g_stat (full_path, &status) == 0 && status.st_size > TS_MAX_INPUT) {
		g_set_error_literal (error, TS_ERROR, TS_ERROR_INVALID, "It is too long to be a source");
		return NULL;
	}

	if (!g_file_get_contents (full_path, &text, &length, error))
		return NULL;
	if (strlen (text) != length) {
		g_set_error_literal (error, TS_ERROR, TS_ERROR_INVALID, "It is not plain text");
		return NULL;
	}

	return g_steal_pointer (&text);
}

GStrv
ts_definition_names (const TsPaths *paths)
{
	g_auto(GStrv) files = list_folder (paths, paths->definitions, NULL);
	g_autoptr(GStrvBuilder) names = g_strv_builder_new ();

	for (gsize i = 0; files != NULL && files[i] != NULL; i++) {
		if (g_str_has_suffix (files[i], ".sources"))
			g_strv_builder_take (names, g_strndup (files[i], strlen (files[i]) - strlen (".sources")));
	}

	return g_strv_builder_end (names);
}

TsEntry *
ts_definition_entry (const TsPaths *paths, const char *name, GError **error)
{
	g_auto(GStrv) names = ts_definition_names (paths);
	g_autofree char *path = NULL;
	g_autofree char *text = NULL;
	TsEntry *entry = NULL;

	/* So it is also not a path to somewhere else. */
	if (!g_strv_contains ((const char *const *) names, name)) {
		g_set_error (error, TS_ERROR, TS_ERROR_UNKNOWN_NAME, "Tare has no source with the name “%s”", name);
		return NULL;
	}

	path = g_strdup_printf ("%s/%s.sources", paths->definitions, name);
	text = read_text (paths, path, error);
	if (text != NULL)
		entry = ts_check_strict (text, -1, error);
	if (entry == NULL)
		g_prefix_error (error, "%s: ", path);

	return entry;
}

/* The name of the row for a file, which no other file in the folder has. */
static char *
get_row_name (const char *file_name, GStrv all)
{
	g_autofree char *stem = g_strndup (file_name, strrchr (file_name, '.') - file_name);
	g_autofree char *other = g_strconcat (stem, ".sources", NULL);

	/* The stem of "x.list.sources" is the whole name of "x.list". */
	if (g_str_has_suffix (stem, ".list") || g_str_has_suffix (stem, ".sources"))
		return g_strdup (file_name);
	if (g_str_has_suffix (file_name, ".list") && g_strv_contains ((const char *const *) all, other))
		return g_strdup (file_name);

	return g_steal_pointer (&stem);
}

/* The host of the entry's first address, without a user name, a password or a port. "" when it has none. */
static char *
get_host (const TsEntry *entry)
{
	g_autofree char *host = NULL;

	if (entry->uris[0] == NULL ||
	    !g_uri_split (entry->uris[0], G_URI_FLAGS_PARSE_RELAXED | G_URI_FLAGS_ENCODED,
			  NULL, NULL, &host, NULL, NULL, NULL, NULL, NULL) ||
	    host == NULL)
		return g_strdup ("");

	return g_utf8_make_valid (host, -1);
}

static char *
get_title (const TsRow *row, const TsEntry *entry, const TsEntry *definition)
{
	if (entry != NULL && entry->title != NULL)
		return g_utf8_make_valid (entry->title, -1);
	if (definition != NULL && definition->title != NULL)
		return g_strdup (definition->title);
	if (g_str_equal (row->name, "debian") || g_str_equal (row->path, SOURCES_LIST))
		return g_strdup ("Debian");
	if (g_str_equal (row->name, "tare"))
		return g_strdup ("Tare");

	return g_strdup (*row->address != '\0' ? row->address : row->name);
}

/* Whether apt reads anything from the file, of any type. */
static gboolean
is_file_used (const TsFile *file)
{
	for (guint i = 0; i < file->entries->len; i++) {
		if (((const TsEntry *) g_ptr_array_index (file->entries, i))->enabled)
			return TRUE;
	}

	return FALSE;
}

/* Whether the switch of its row is on, which deb-src alone does not make it. */
static gboolean
is_file_enabled (const TsFile *file)
{
	for (guint i = 0; i < file->entries->len; i++) {
		const TsEntry *entry = g_ptr_array_index (file->entries, i);

		if (entry->enabled && g_strv_contains ((const char *const *) entry->types, "deb"))
			return TRUE;
	}

	return FALSE;
}

/* The row of a file that is there. The definition is the one with its name, or NULL. */
static TsRow *
row_new_present (const TsPaths *paths, const char *name, const char *path, const TsEntry *definition)
{
	TsRow *row = g_new0 (TsRow, 1);
	TsFormat format = g_str_has_suffix (path, ".list") ? TS_FORMAT_LIST : TS_FORMAT_DEB822;
	gboolean is_main = g_str_equal (path, SOURCES_LIST);
	g_autofree char *text = NULL;
	g_autoptr(GError) error = NULL;

	row->name = g_strdup (name);
	row->path = g_strdup (path);
	row->present = TRUE;
	row->can_remove = !is_main && !g_str_equal (name, "debian") && !g_str_equal (name, "tare");

	text = read_text (paths, path, &error);
	if (text != NULL)
		row->file = ts_file_parse (format, text, &error);
	if (row->file == NULL) {
		warn_unreadable (path, error);
		row->title = g_strdup (name);
		row->address = g_strdup ("");
		row->enabled = TRUE;
	} else {
		const TsEntry *first = row->file->entries->len > 0 ? g_ptr_array_index (row->file->entries, 0) : NULL;

		row->address = first != NULL ? get_host (first) : g_strdup ("");
		row->title = get_title (row, first, definition);
		row->enabled = is_file_enabled (row->file);
		row->readable = TRUE;
		row->can_switch = !is_main;
	}

	return row;
}

/* The row of a definition that is not on this computer. */
static TsRow *
row_new_absent (const char *name, const TsEntry *definition)
{
	TsRow *row = g_new0 (TsRow, 1);

	row->name = g_strdup (name);
	row->path = g_strdup_printf ("%s/%s.sources", SOURCES_PARTS, name);
	row->address = get_host (definition);
	row->title = get_title (row, NULL, definition);
	row->readable = TRUE;
	row->predefined = TRUE;
	row->can_switch = TRUE;

	return row;
}

static int
compare_rows (gconstpointer a, gconstpointer b)
{
	const TsRow *row_a = *(const TsRow *const *) a;
	const TsRow *row_b = *(const TsRow *const *) b;
	g_autofree char *title_a = NULL;
	g_autofree char *title_b = NULL;
	int order;

	if (row_a->present != row_b->present)
		return row_a->present ? -1 : 1;

	title_a = g_utf8_casefold (row_a->title, -1);
	title_b = g_utf8_casefold (row_b->title, -1);
	order = strcmp (title_a, title_b);

	return order != 0 ? order : strcmp (row_a->name, row_b->name);
}

GPtrArray *
ts_list (const TsPaths *paths, GError **error)
{
	g_autoptr(GPtrArray) rows = g_ptr_array_new_with_free_func ((GDestroyNotify) row_free);
	g_autoptr(GHashTable) present = g_hash_table_new_full (g_str_hash, g_str_equal, g_free, NULL);
	g_autoptr(GHashTable) definitions = g_hash_table_new_full (g_str_hash, g_str_equal, NULL,
								   (GDestroyNotify) ts_entry_free);
	g_auto(GStrv) names = ts_definition_names (paths);
	g_auto(GStrv) files = list_folder (paths, SOURCES_PARTS, error);
	g_autofree char *main_file = ts_paths_resolve (paths, SOURCES_LIST);

	if (files == NULL)
		return NULL;

	for (gsize i = 0; names[i] != NULL; i++) {
		g_autoptr(GError) local_error = NULL;
		TsEntry *entry = ts_definition_entry (paths, names[i], &local_error);

		if (entry != NULL)
			g_hash_table_insert (definitions, names[i], entry);
		else
			g_printerr ("tare-sources: %s\n", local_error->message);
	}

	if (main_file != NULL && g_file_test (main_file, G_FILE_TEST_IS_REGULAR)) {
		TsRow *row = row_new_present (paths, "sources.list", SOURCES_LIST, NULL);

		/* One with only a comment is common. Its row would be off, and have no switch. */
		if (row->file == NULL || is_file_used (row->file))
			g_ptr_array_add (rows, row);
		else
			row_free (row);
	}

	for (gsize i = 0; files[i] != NULL; i++) {
		char *name = get_row_name (files[i], files);
		g_autofree char *path = g_build_filename (SOURCES_PARTS, files[i], NULL);
		TsRow *row = row_new_present (paths, name, path, g_hash_table_lookup (definitions, name));

		row->predefined = g_strv_contains ((const char *const *) names, name);
		g_ptr_array_add (rows, row);
		g_hash_table_add (present, name);
	}

	for (gsize i = 0; names[i] != NULL; i++) {
		const TsEntry *definition = g_hash_table_lookup (definitions, names[i]);

		if (definition != NULL && !g_hash_table_contains (present, names[i]))
			g_ptr_array_add (rows, row_new_absent (names[i], definition));
	}

	g_ptr_array_sort (rows, compare_rows);

	return g_steal_pointer (&rows);
}

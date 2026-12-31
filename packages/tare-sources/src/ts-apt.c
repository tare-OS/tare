/* SPDX-License-Identifier: MIT */

#include <errno.h>
#include <string.h>

#include <gio/gio.h>
#include <glib/gstdio.h>

#include "ts-apt.h"
#include "ts-error.h"
#include "ts-run.h"

/* How long apt can take: to read its files, to try one source, and to update every list. */
#define MAX_READ_SECONDS 60
#define MAX_TRY_SECONDS 120
#define MAX_UPDATE_SECONDS (30 * 60)

/* The most that is read of what apt says. */
#define MAX_OUTPUT (1024 * 1024)

/* The most of it that is shown. */
#define MAX_LINE_LENGTH 500
#define MAX_LINES 10

#define NO_REASON "apt failed without saying why"

/* How apt starts the line that says that another program is at work. */
#define LOCKED "E: Could not get lock"

/* Computers have steps that follow each update, such as telling the store that there is news.
 * They are only for the real lists, and only a file can take them away. */
#define NO_HOOKS \
	"#clear APT::Update::Pre-Invoke;\n" \
	"#clear APT::Update::Post-Invoke;\n" \
	"#clear APT::Update::Post-Invoke-Success;\n"

static gboolean
is_real_root (const TsPaths *paths)
{
	return g_str_equal (paths->root, "/");
}

static void
add_option (GPtrArray *argv, const char *name, const char *value)
{
	g_ptr_array_add (argv, g_strdup ("-o"));
	g_ptr_array_add (argv, g_strconcat (name, "=", value, NULL));
}

/* The start of a command, which reads the files under the root. */
static GPtrArray *
start_command (const TsPaths *paths, const char *command)
{
	GPtrArray *argv = g_ptr_array_new_with_free_func (g_free);

	g_ptr_array_add (argv, g_strdup (paths->apt_get));
	g_ptr_array_add (argv, g_strdup (command));
	if (!is_real_root (paths)) {
		g_autofree char *folder = g_strconcat (paths->root, "/", NULL);

		add_option (argv, "Dir", folder);
	}

	return argv;
}

static char *
run (GPtrArray *argv, TsRunRead read, guint max_seconds, gboolean *succeeded, GError **error)
{
	g_ptr_array_add (argv, NULL);

	return ts_run ((const char *const *) argv->pdata, read, max_seconds, MAX_OUTPUT, succeeded, error);
}

/* A server chooses part of what apt says. */
static char *
clean_line (const char *line)
{
	g_autofree char *valid = g_utf8_make_valid (line, -1);
	g_autoptr(GString) clean = g_string_new (NULL);
	guint length = 0;

	for (const char *c = valid; *c != '\0'; c = g_utf8_next_char (c)) {
		gunichar character = g_utf8_get_char (c);

		if (length++ == MAX_LINE_LENGTH) {
			g_string_append (clean, "…");
			break;
		}
		g_string_append_unichar (clean, g_unichar_isprint (character) ? character : '?');
	}

	return g_string_free (g_steal_pointer (&clean), FALSE);
}

/* The first line in which apt says why it failed. */
static char *
find_reason (const char *output)
{
	g_auto(GStrv) lines = g_strsplit (output, "\n", -1);

	for (guint i = 0; lines[i] != NULL; i++) {
		g_autofree char *both = NULL;

		if (g_str_has_prefix (lines[i], "E:"))
			return clean_line (lines[i]);
		if (!g_str_has_prefix (lines[i], "Err:"))
			continue;

		/* It has the address, and the next line, which is indented, what was wrong with it. */
		if (lines[i + 1] == NULL || !g_str_has_prefix (lines[i + 1], "  "))
			return clean_line (lines[i]);
		both = g_strconcat (lines[i], ": ", lines[i + 1] + strlen ("  "), NULL);

		return clean_line (both);
	}

	return g_strdup (NO_REASON);
}

/* Every "E:" line. */
static char *
find_errors (const char *output)
{
	g_auto(GStrv) lines = g_strsplit (output, "\n", -1);
	g_autoptr(GString) errors = g_string_new (NULL);
	guint n_found = 0;

	for (guint i = 0; lines[i] != NULL && n_found < MAX_LINES; i++) {
		g_autofree char *line = NULL;

		if (!g_str_has_prefix (lines[i], "E:"))
			continue;
		line = clean_line (lines[i]);
		if (n_found++ > 0)
			g_string_append_c (errors, '\n');
		g_string_append (errors, line);
	}

	return n_found > 0 ? g_string_free (g_steal_pointer (&errors), FALSE) : g_strdup (NO_REASON);
}

/* As root, apt downloads as the user _apt, who has to get through the folder. */
static char *
make_folder (GError **error)
{
	g_autoptr(GError) local_error = NULL;
	g_autofree char *folder = g_dir_make_tmp ("ts-apt-XXXXXX", &local_error);

	if (folder == NULL) {
		g_set_error (error, TS_ERROR, TS_ERROR_FAILED, "A temporary folder could not be made: %s",
			     local_error->message);
		return NULL;
	}
	if (g_chmod (folder, 0755) != 0) {
		g_set_error (error, TS_ERROR, TS_ERROR_FAILED, "%s could not be opened to apt: %s", folder,
			     g_strerror (errno));
		g_rmdir (folder);
		return NULL;
	}

	return g_steal_pointer (&folder);
}

/* With rm, which is safe from links that the user _apt could have put in its part of the folder. */
static void
remove_folder (const char *folder)
{
	const char *const argv[] = { "/usr/bin/rm", "-r", "-f", "--", folder, NULL };
	g_autofree char *output = NULL;
	g_autoptr(GError) error = NULL;
	gboolean succeeded = FALSE;

	output = ts_run (argv, TS_RUN_READ_ERRORS, MAX_READ_SECONDS, MAX_OUTPUT, &succeeded, &error);
	if (!succeeded)
		g_warning ("%s could not be deleted: %s", folder, output != NULL ? output : error->message);
}

/* Writes a file in a temporary folder, and gives its path. */
static char *
write_temporary (const char *folder, const char *name, const char *content, GError **error)
{
	g_autofree char *path = g_build_filename (folder, name, NULL);
	g_autoptr(GError) local_error = NULL;

	if (!g_file_set_contents_full (path, content, -1, G_FILE_SET_CONTENTS_NONE, 0644, &local_error)) {
		g_set_error (error, TS_ERROR, TS_ERROR_FAILED, "A temporary file could not be written: %s",
			     local_error->message);
		return NULL;
	}

	return g_steal_pointer (&path);
}

static gboolean
add_no_hooks (GPtrArray *argv, const char *folder, GError **error)
{
	char *path = write_temporary (folder, "no-hooks.conf", NO_HOOKS, error);

	if (path == NULL)
		return FALSE;
	g_ptr_array_add (argv, g_strdup ("-c"));
	g_ptr_array_add (argv, path);

	return TRUE;
}

gboolean
ts_apt_can_read (const TsPaths *paths, char **reason)
{
	g_autoptr(GPtrArray) argv = start_command (paths, "indextargets");
	g_autofree char *complaints = NULL;
	g_autoptr(GError) error = NULL;
	gboolean succeeded = FALSE;

	complaints = run (argv, TS_RUN_READ_ERRORS, MAX_READ_SECONDS, &succeeded, &error);
	if (succeeded)
		return TRUE;

	if (reason != NULL)
		*reason = complaints != NULL ? find_reason (complaints) : g_strdup (error->message);

	return FALSE;
}

/* Whether the list of files that a source has signed names data about apps. FALSE with an error when there is no
 * such list. */
static gboolean
read_release (const char *lists, gboolean *describes_apps, GError **error)
{
	g_autoptr(GDir) dir = g_dir_open (lists, 0, NULL);
	const char *name;

	while (dir != NULL && (name = g_dir_read_name (dir)) != NULL) {
		g_autofree char *path = NULL;
		g_autofree char *text = NULL;

		if (!g_str_has_suffix (name, "_InRelease") && !g_str_has_suffix (name, "_Release"))
			continue;

		path = g_build_filename (lists, name, NULL);
		if (!g_file_get_contents (path, &text, NULL, NULL))
			continue;
		*describes_apps = strstr (text, "dep11/") != NULL;

		return TRUE;
	}

	g_set_error_literal (error, TS_ERROR, TS_ERROR_DOWNLOAD, "apt found nothing at this address");

	return FALSE;
}

/* The options that make apt use the folder in place of this computer's own files. */
static gboolean
add_trial (GPtrArray *argv, const char *folder, const TsEntry *entry, GError **error)
{
	const struct {
		const char	*option;
		const char	*name;
	} folders[] = {
		{ "Dir::Etc::sourceparts", "parts" },
		{ "Dir::Etc::preferencesparts", "preferences.d" },
		{ "Dir::State::lists", "lists" },
		{ NULL, "lists/partial" },
		{ "Dir::Cache", "cache" },
	};
	TsEntry enabled = *entry;
	g_autofree char *text = NULL;
	g_autofree char *source = NULL;
	g_autofree char *preferences = g_build_filename (folder, "preferences", NULL);

	for (guint i = 0; i < G_N_ELEMENTS (folders); i++) {
		g_autofree char *path = g_build_filename (folder, folders[i].name, NULL);

		if (g_mkdir (path, 0755) != 0) {
			g_set_error (error, TS_ERROR, TS_ERROR_FAILED, "A temporary folder could not be made: %s",
				     g_strerror (errno));
			return FALSE;
		}
		if (folders[i].option != NULL)
			add_option (argv, folders[i].option, path);
	}

	/* apt does not look at a source that is off, and is content with it. */
	enabled.enabled = TRUE;
	text = ts_entry_to_text (&enabled);
	source = write_temporary (folder, "trial.sources", text, error);
	if (source == NULL)
		return FALSE;
	add_option (argv, "Dir::Etc::sourcelist", source);
	/* There is no such file. */
	add_option (argv, "Dir::Etc::preferences", preferences);

	add_option (argv, "APT::Update::Error-Mode", "any");
	add_option (argv, "Acquire::AllowInsecureRepositories", "false");
	add_option (argv, "Acquire::Retries", "0");
	add_option (argv, "Acquire::http::Timeout", "20");
	add_option (argv, "Acquire::https::Timeout", "20");
	add_option (argv, "Acquire::Languages", "none");

	return add_no_hooks (argv, folder, error);
}

static gboolean
try_in (const char *folder, const TsPaths *paths, const TsEntry *entry, gboolean *describes_apps, GError **error)
{
	g_autoptr(GPtrArray) argv = g_ptr_array_new_with_free_func (g_free);
	g_autofree char *lists = g_build_filename (folder, "lists", NULL);
	g_autofree char *output = NULL;
	g_autoptr(GError) local_error = NULL;
	gboolean succeeded = FALSE;

	g_ptr_array_add (argv, g_strdup (paths->apt_get));
	g_ptr_array_add (argv, g_strdup ("update"));
	if (!add_trial (argv, folder, entry, error))
		return FALSE;

	output = run (argv, TS_RUN_READ_BOTH, MAX_TRY_SECONDS, &succeeded, &local_error);
	if (g_error_matches (local_error, G_IO_ERROR, G_IO_ERROR_TIMED_OUT)) {
		g_set_error_literal (error, TS_ERROR, TS_ERROR_DOWNLOAD, "The download takes too long");
		return FALSE;
	}
	if (g_error_matches (local_error, G_IO_ERROR, G_IO_ERROR_MESSAGE_TOO_LARGE)) {
		g_set_error_literal (error, TS_ERROR, TS_ERROR_DOWNLOAD, local_error->message);
		return FALSE;
	}
	if (output == NULL) {
		g_propagate_error (error, g_steal_pointer (&local_error));
		return FALSE;
	}
	if (!succeeded) {
		g_autofree char *reason = find_reason (output);

		g_set_error_literal (error, TS_ERROR, TS_ERROR_DOWNLOAD, reason);
		return FALSE;
	}

	return read_release (lists, describes_apps, error);
}

gboolean
ts_apt_try (const TsPaths *paths, const TsEntry *entry, gboolean *describes_apps, GError **error)
{
	g_autofree char *folder = make_folder (error);
	gboolean result;

	if (folder == NULL)
		return FALSE;

	result = try_in (folder, paths, entry, describes_apps, error);
	remove_folder (folder);

	return result;
}

static gboolean
update (const TsPaths *paths, GPtrArray *argv, GError **error)
{
	g_ptr_array_add (argv, NULL);

	for (guint n_runs = 1; ; n_runs++) {
		g_autofree char *output = NULL;
		g_autofree char *reason = NULL;
		g_autoptr(GError) local_error = NULL;
		gboolean succeeded = FALSE;

		output = ts_run ((const char *const *) argv->pdata, TS_RUN_READ_BOTH, MAX_UPDATE_SECONDS, MAX_OUTPUT,
				 &succeeded, &local_error);
		if (succeeded)
			return TRUE;

		reason = output != NULL ? find_errors (output) : g_strdup (local_error->message);
		/* Only at the start of a line: the rest of one can be a server's words. */
		if (!g_str_has_prefix (reason, LOCKED) && strstr (reason, "\n" LOCKED) == NULL) {
			g_set_error_literal (error, TS_ERROR, TS_ERROR_FAILED, reason);
			return FALSE;
		}
		if (n_runs >= paths->retries) {
			g_set_error_literal (error, TS_ERROR, TS_ERROR_BUSY, reason);
			return FALSE;
		}

		g_usleep (paths->retry_seconds * G_USEC_PER_SEC);
	}
}

gboolean
ts_apt_update (const TsPaths *paths, GError **error)
{
	g_autoptr(GPtrArray) argv = start_command (paths, "update");
	g_autofree char *folder = NULL;
	gboolean result = FALSE;

	if (is_real_root (paths))
		return update (paths, argv, error);

	folder = make_folder (error);
	if (folder == NULL)
		return FALSE;
	if (add_no_hooks (argv, folder, error))
		result = update (paths, argv, error);
	remove_folder (folder);

	return result;
}

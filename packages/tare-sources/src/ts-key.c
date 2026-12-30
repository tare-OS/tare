/* SPDX-License-Identifier: MIT */

#include <errno.h>
#include <string.h>

#include <gio/gio.h>
#include <glib/gstdio.h>

#include "ts-check.h"
#include "ts-error.h"
#include "ts-key.h"
#include "ts-run.h"

#define GPG "/usr/bin/gpg"
#define GPGCONF "/usr/bin/gpgconf"

/* For each run of a program. gpg needs far less than a second. */
#define MAX_SECONDS 30

#define NOT_A_KEY "This is not a signing key"

/* What a line of gpg's list has between its colons. */
#define FIELD_TYPE 0
#define FIELD_VALIDITY 1
#define FIELD_VALUE 9	/* the name of a uid, the fingerprint of an fpr */

static void
ts_key_free (TsKey *key)
{
	g_free (key->owner);
	g_free (key->fingerprint);
	g_free (key);
}

/* Always gives FALSE, for a caller to return. */
static gboolean
refuse (GError **error, const char *reason)
{
	g_set_error_literal (error, TS_ERROR, TS_ERROR_BAD_KEY, reason);

	return FALSE;
}

/* As ts_run(), but a key that gpg does not get through is a bad key. */
static char *
run (const char *const *argv, gboolean *succeeded, GError **error)
{
	g_autoptr(GError) local_error = NULL;
	char *output;

	output = ts_run (argv, TS_RUN_READ_OUTPUT, MAX_SECONDS, TS_MAX_INPUT, succeeded, &local_error);
	if (output != NULL)
		return output;

	if (g_error_matches (local_error, G_IO_ERROR, G_IO_ERROR_TIMED_OUT))
		refuse (error, "The key takes too long to read");
	else if (g_error_matches (local_error, G_IO_ERROR, G_IO_ERROR_MESSAGE_TOO_LARGE))
		refuse (error, "The key is too long");
	else
		g_propagate_error (error, g_steal_pointer (&local_error));

	return NULL;
}

/* The operands are files or fingerprints, or NULL for none.
 * With succeeded NULL, a key that gpg is not content with is refused. */
static char *
run_gpg (const char *folder, const char *command, const char *const *operands, gboolean *succeeded, GError **error)
{
	const char *const options[] = {
		GPG, "--homedir", folder, "--no-options", "--batch", "--no-autostart", "--quiet",
		/* A computer's own settings for gpg must not add to the text of a key. */
		"--with-colons", "--armor", "--no-comments", "--no-emit-version", command, NULL
	};
	g_autoptr(GStrvBuilder) builder = g_strv_builder_new ();
	g_auto(GStrv) argv = NULL;
	g_autofree char *output = NULL;
	gboolean was_content;

	g_strv_builder_addv (builder, (const char **) options);
	if (operands != NULL)
		g_strv_builder_addv (builder, (const char **) operands);
	argv = g_strv_builder_end (builder);

	output = run ((const char *const *) argv, &was_content, error);
	if (output == NULL)
		return NULL;

	if (succeeded != NULL) {
		*succeeded = was_content;
	} else if (!was_content) {
		refuse (error, NOT_A_KEY);
		return NULL;
	}

	return g_steal_pointer (&output);
}

/* gpg writes "\x3a" for a colon, and "\n" and the like for other characters that would break its list. */
static char *
read_name (const char *field)
{
	g_autoptr(GString) bytes = g_string_new (NULL);
	g_autoptr(GString) name = g_string_new (NULL);
	g_autofree char *valid = NULL;

	for (const char *c = field; *c != '\0'; c++) {
		char byte = *c;

		if (*c == '\\') {
			byte = '\0';
			if (c[1] == 'x' && g_ascii_isxdigit (c[2]) && g_ascii_isxdigit (c[3])) {
				byte = (char) (g_ascii_xdigit_value (c[2]) << 4 | g_ascii_xdigit_value (c[3]));
				c += 3;
			} else if (c[1] != '\0') {
				c++;
			}
		}
		g_string_append_c (bytes, byte != '\0' ? byte : '?');
	}

	valid = g_utf8_make_valid (bytes->str, (gssize) bytes->len);
	for (const char *c = valid; *c != '\0'; c = g_utf8_next_char (c)) {
		gunichar character = g_utf8_get_char (c);

		g_string_append_unichar (name, g_unichar_isprint (character) ? character : '?');
	}

	return g_string_free (g_steal_pointer (&name), FALSE);
}

static gboolean
has_private_key (const char *list)
{
	g_auto(GStrv) lines = g_strsplit (list, "\n", -1);

	for (guint i = 0; lines[i] != NULL; i++) {
		if (g_str_has_prefix (lines[i], "sec:") || g_str_has_prefix (lines[i], "ssb:"))
			return TRUE;
	}

	return FALSE;
}

/* Why a key cannot be used, or NULL. */
static const char *
get_problem (const char *validity)
{
	switch (*validity) {
	case 'e':
		return "The key has expired";
	case 'r':
		return "The key was revoked: its maker says not to trust it";
	case 'i':
		return "The key is not valid";
	default:
		return NULL;
	}
}

/* Reads gpg's list: a "pub" line for each primary key, then its "fpr" and "uid" lines, then its subkeys,
 * which have "fpr" lines too. Gives the good keys, and in n_dropped how many others there are.
 * When none is good, it fails with the reason of the first. */
static GPtrArray *
read_list (const char *list, guint *n_dropped, GError **error)
{
	g_autoptr(GPtrArray) keys = g_ptr_array_new_with_free_func ((GDestroyNotify) ts_key_free);
	g_autoptr(GPtrArray) problems = g_ptr_array_new ();
	g_auto(GStrv) lines = g_strsplit (list, "\n", -1);
	const char *first_problem = NULL;
	TsKey *key = NULL;
	guint i = 0;

	for (guint line = 0; lines[line] != NULL; line++) {
		g_auto(GStrv) fields = g_strsplit (lines[line], ":", -1);

		if (g_strv_length (fields) <= FIELD_VALUE)
			continue;

		if (g_str_equal (fields[FIELD_TYPE], "pub")) {
			key = g_new0 (TsKey, 1);
			g_ptr_array_add (keys, key);
			g_ptr_array_add (problems, (gpointer) get_problem (fields[FIELD_VALIDITY]));
		} else if (key == NULL) {
			continue;
		} else if (g_str_equal (fields[FIELD_TYPE], "fpr") && key->fingerprint == NULL) {
			key->fingerprint = g_strdup (fields[FIELD_VALUE]);
		} else if (g_str_equal (fields[FIELD_TYPE], "uid") && key->owner == NULL &&
			   *fields[FIELD_VALIDITY] != 'r' && *fields[FIELD_VALUE] != '\0') {
			key->owner = read_name (fields[FIELD_VALUE]);
		}
	}

	*n_dropped = 0;
	while (i < keys->len) {
		const char *problem = g_ptr_array_index (problems, i);

		key = g_ptr_array_index (keys, i);
		if (problem == NULL && (key->owner == NULL || key->fingerprint == NULL))
			problem = "The key does not say who it belongs to";
		if (problem == NULL) {
			i++;
			continue;
		}

		if (first_problem == NULL)
			first_problem = problem;
		g_ptr_array_remove_index (keys, i);
		g_ptr_array_remove_index (problems, i);
		(*n_dropped)++;
	}

	if (keys->len == 0) {
		refuse (error, first_problem != NULL ? first_problem : NOT_A_KEY);
		return NULL;
	}

	return g_steal_pointer (&keys);
}

static gboolean
write_file (const char *path, const char *content, gsize length, GError **error)
{
	g_autoptr(GError) local_error = NULL;

	if (g_file_set_contents_full (path, content, (gssize) length, G_FILE_SET_CONTENTS_NONE, 0600, &local_error))
		return TRUE;

	g_set_error (error, TS_ERROR, TS_ERROR_FAILED, "The key could not be written to a temporary folder: %s",
		     local_error->message);

	return FALSE;
}

/* Puts every key of the file in the keyring in the folder. */
static gboolean
import (const char *folder, GBytes *bytes, GError **error)
{
	g_autofree char *path = g_build_filename (folder, "given", NULL);
	const char *const files[] = { path, NULL };
	g_autofree char *list = NULL;
	g_autofree char *output = NULL;
	gboolean succeeded;

	if (!write_file (path, g_bytes_get_data (bytes, NULL), g_bytes_get_size (bytes), error))
		return FALSE;

	list = run_gpg (folder, "--show-keys", files, &succeeded, error);
	if (list == NULL)
		return FALSE;
	if (has_private_key (list))
		return refuse (error, "This is a private key, which only its maker should have");
	if (!succeeded)
		return refuse (error, NOT_A_KEY);

	output = run_gpg (folder, "--import", files, NULL, error);

	return output != NULL;
}

/* Gives the good keys of the keyring in the folder, and the text with those alone. */
static GPtrArray *
export_good (const char *folder, char **armored, GError **error)
{
	g_autofree char *path = g_build_filename (folder, "exported", NULL);
	const char *const files[] = { path, NULL };
	g_autofree char *list = NULL;
	g_autofree char *exported_list = NULL;
	g_autofree char *text = NULL;
	g_autoptr(GPtrArray) good = NULL;
	g_autoptr(GPtrArray) exported = NULL;
	g_autoptr(GPtrArray) fingerprints = g_ptr_array_new ();
	guint n_dropped;

	list = run_gpg (folder, "--list-keys", NULL, NULL, error);
	if (list == NULL)
		return NULL;
	good = read_list (list, &n_dropped, error);
	if (good == NULL)
		return NULL;

	/* Never without a fingerprint: gpg would export every key. */
	for (guint i = 0; i < good->len; i++)
		g_ptr_array_add (fingerprints, ((TsKey *) g_ptr_array_index (good, i))->fingerprint);
	g_ptr_array_add (fingerprints, NULL);

	text = run_gpg (folder, "--export", (const char *const *) fingerprints->pdata, NULL, error);
	if (text == NULL)
		return NULL;

	/* gpg also finds a key by the fingerprint of a subkey, and anyone can add another's key to their own as
	 * one. So what is given back is read from the text itself, which has to have the good keys and no other. */
	if (!write_file (path, text, strlen (text), error))
		return NULL;
	exported_list = run_gpg (folder, "--show-keys", files, NULL, error);
	if (exported_list == NULL)
		return NULL;
	exported = read_list (exported_list, &n_dropped, error);
	if (exported == NULL)
		return NULL;
	if (n_dropped > 0 || exported->len != good->len) {
		refuse (error, "The keys in the file cannot be told apart");
		return NULL;
	}

	*armored = g_steal_pointer (&text);

	return g_steal_pointer (&exported);
}

/* gpg puts only files in its folder. It also makes an empty folder in /run/user for the socket of an agent,
 * even though none is started. */
static void
remove_folder (const char *folder)
{
	const char *const argv[] = { GPGCONF, "--homedir", folder, "--remove-socketdir", NULL };
	g_autofree char *output = NULL;
	g_autoptr(GDir) dir = NULL;
	const char *name;
	gboolean succeeded;

	/* It fails when there is no such folder, which is as good. */
	output = run (argv, &succeeded, NULL);

	dir = g_dir_open (folder, 0, NULL);
	while (dir != NULL && (name = g_dir_read_name (dir)) != NULL) {
		g_autofree char *path = g_build_filename (folder, name, NULL);

		g_unlink (path);
	}

	if (g_rmdir (folder) != 0)
		g_warning ("%s could not be deleted: %s", folder, g_strerror (errno));
}

GPtrArray *
ts_key_read (GBytes *bytes, char **armored, GError **error)
{
	g_autofree char *folder = NULL;
	g_autoptr(GError) local_error = NULL;
	GPtrArray *keys = NULL;

	if (g_bytes_get_size (bytes) == 0) {
		refuse (error, "The key is empty");
		return NULL;
	}
	if (g_bytes_get_size (bytes) > TS_MAX_INPUT) {
		refuse (error, "The key is longer than 256 KiB");
		return NULL;
	}

	/* Only its owner can open it: g_dir_make_tmp() makes it with mode 0700. */
	folder = g_dir_make_tmp ("ts-key-XXXXXX", &local_error);
	if (folder == NULL) {
		g_set_error (error, TS_ERROR, TS_ERROR_FAILED, "A temporary folder could not be made: %s",
			     local_error->message);
		return NULL;
	}

	if (import (folder, bytes, error))
		keys = export_good (folder, armored, error);
	remove_folder (folder);

	return keys;
}

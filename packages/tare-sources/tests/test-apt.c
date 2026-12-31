/* SPDX-License-Identifier: MIT */

#include <string.h>

#include <glib/gstdio.h>

#include "ts-apt.h"
#include "ts-error.h"
#include "ts-test.h"

#define PARTS "/etc/apt/sources.list.d/"

/* A temporary root, and in it a stand-in for apt-get where a test needs one. */
typedef struct {
	TsPaths	*paths;
	char	*folder;
} Root;

static void
write_file (Root *root, const char *path, const char *content, int mode)
{
	g_autofree char *full_path = ts_paths_resolve (root->paths, path);
	g_autofree char *parent = g_path_get_dirname (full_path);
	g_autoptr(GError) error = NULL;

	g_assert_cmpint (g_mkdir_with_parents (parent, 0755), ==, 0);
	g_file_set_contents_full (full_path, content, -1, G_FILE_SET_CONTENTS_NONE, mode, &error);
	g_assert_no_error (error);
}

static Root *
root_new (void)
{
	Root *root = g_new0 (Root, 1);
	g_autofree char *lib = NULL;
	g_autoptr(GError) error = NULL;

	root->folder = g_dir_make_tmp ("ts-root-XXXXXX", &error);
	g_assert_no_error (error);
	/* As root, apt downloads as another user. */
	g_assert_cmpint (g_chmod (root->folder, 0755), ==, 0);
	root->paths = ts_paths_new (root->folder);

	lib = ts_paths_resolve (root->paths, "/var/lib/apt/lists/partial");
	g_assert_cmpint (g_mkdir_with_parents (lib, 0755), ==, 0);

	return root;
}

static void
root_free (Root *root)
{
	const char *argv[] = { "/usr/bin/rm", "-r", "--", root->folder, NULL };
	g_autoptr(GError) error = NULL;
	int status;

	g_spawn_sync (NULL, (char **) argv, NULL, G_SPAWN_DEFAULT, NULL, NULL, NULL, NULL, &status, &error);
	g_assert_no_error (error);
	g_assert_cmpint (status, ==, 0);

	ts_paths_free (root->paths);
	g_free (root->folder);
	g_free (root);
}

G_DEFINE_AUTOPTR_CLEANUP_FUNC (Root, root_free)

/* Puts a script in the place of apt-get. Its $ROOT is the folder of the root. */
static void
stand_in (Root *root, const char *script)
{
	g_autofree char *content = g_strdup_printf ("#!/bin/sh\nROOT='%s'\n%s\n", root->folder, script);

	write_file (root, "/apt-get", content, 0755);
	g_free (root->paths->apt_get);
	root->paths->apt_get = ts_paths_resolve (root->paths, "/apt-get");
}

static gboolean
exists (Root *root, const char *path)
{
	g_autofree char *full_path = ts_paths_resolve (root->paths, path);

	return g_file_test (full_path, G_FILE_TEST_EXISTS);
}

static TsEntry *
make_entry (const char *address, GBytes *key)
{
	TsEntry *entry = g_new0 (TsEntry, 1);

	entry->types = g_strsplit ("deb", " ", -1);
	entry->uris = g_strsplit (address, " ", -1);
	entry->suites = g_strsplit ("stable", " ", -1);
	entry->components = g_strsplit ("main", " ", -1);
	entry->architectures = g_strsplit ("amd64", " ", -1);
	entry->other_fields = g_new0 (char *, 1);
	entry->enabled = TRUE;
	if (key != NULL) {
		entry->signed_by = g_strndup (g_bytes_get_data (key, NULL), g_bytes_get_size (key));
		g_strchomp (entry->signed_by);
	}

	return entry;
}

static void
write_source (Root *root, const char *name, const char *signed_by)
{
	g_autoptr(TsEntry) entry = make_entry ("https://apt.example.com/debian", NULL);
	g_autofree char *path = g_strconcat (PARTS, name, NULL);
	g_autofree char *text = NULL;

	entry->signed_by = g_strdup (signed_by);
	text = ts_entry_to_text (entry);
	write_file (root, path, text, 0644);
}

static void
test_paths (void)
{
	g_autoptr(TsPaths) real = ts_paths_new ("/");
	g_autoptr(TsPaths) other = ts_paths_new ("/tmp/other/");
	g_autofree char *in_real = ts_paths_resolve (real, "/etc/apt/sources.list");
	g_autofree char *in_other = ts_paths_resolve (other, "/etc/apt/sources.list");

	g_assert_cmpstr (in_real, ==, "/etc/apt/sources.list");
	g_assert_cmpstr (in_other, ==, "/tmp/other/etc/apt/sources.list");
	g_assert_cmpstr (other->definitions, ==, "/usr/share/tare/sources");
	g_assert_cmpstr (other->state, ==, "/var/lib/tare-sources");
	g_assert_cmpstr (other->apt_get, ==, "/usr/bin/apt-get");
	g_assert_cmpstr (other->debconf, ==, "/usr/bin/debconf-set-selections");
	g_assert_cmpuint (real->retry_seconds, ==, 5);
	g_assert_cmpuint (real->retries, ==, 60);
	g_assert_cmpuint (other->retry_seconds, ==, 0);
	g_assert_cmpuint (other->retries, ==, 3);
}

static void
test_can_read (void)
{
	g_autoptr(Root) root = root_new ();
	g_autofree char *reason = NULL;

	/* Without any source, and with one whose key is not there: it is apt's own answer that counts. */
	g_assert_true (ts_apt_can_read (root->paths, &reason));
	write_source (root, "one.sources", "/usr/share/keyrings/one.gpg");
	g_assert_true (ts_apt_can_read (root->paths, &reason));
	g_assert_null (reason);
}

static void
assert_conflict (Root *root)
{
	g_autofree char *reason = NULL;

	g_assert_false (ts_apt_can_read (root->paths, &reason));
	g_assert_true (g_str_has_prefix (reason, "E: Conflicting values set for option Signed-By"));
	g_assert_null (strchr (reason, '\n'));
	g_assert_false (ts_apt_can_read (root->paths, NULL));
}

static void
test_two_keys (void)
{
	g_autoptr(Root) root = root_new ();

	write_source (root, "one.sources", "/usr/share/keyrings/one.gpg");
	write_source (root, "two.sources", "/usr/share/keyrings/two.gpg");
	assert_conflict (root);
}

static void
test_same_key_twice (void)
{
	g_autoptr(TsTestMaker) maker = ts_test_maker_new ("Maker", NULL);
	g_autoptr(GBytes) key = ts_test_maker_key (maker, TRUE);
	g_autofree char *text = g_strndup (g_bytes_get_data (key, NULL), g_bytes_get_size (key));
	g_autoptr(Root) root = root_new ();
	g_autofree char *path = ts_paths_resolve (root->paths, "/maker.asc");

	write_file (root, "/maker.asc", text, 0644);
	g_strchomp (text);
	write_source (root, "path.sources", path);
	write_source (root, "text.sources", text);
	assert_conflict (root);
}

static void
test_no_apt (void)
{
	g_autoptr(Root) root = root_new ();
	g_autofree char *reason = NULL;

	g_free (root->paths->apt_get);
	root->paths->apt_get = g_strdup ("/nonexistent/apt-get");
	g_assert_false (ts_apt_can_read (root->paths, &reason));
	g_assert_nonnull (strstr (reason, "/nonexistent/apt-get"));
}

/* With the real root, apt is started as anyone would. Here it is a stand-in, and nothing else is used of "/". */
static void
test_real_root (void)
{
	g_autoptr(Root) root = root_new ();
	g_autoptr(TsPaths) real = ts_paths_new ("/");
	g_autofree char *path = ts_paths_resolve (root->paths, "/arguments");
	g_autofree char *arguments = NULL;
	g_autoptr(GError) error = NULL;

	stand_in (root, "echo \"$@\" >> $ROOT/arguments");
	g_free (real->apt_get);
	real->apt_get = g_strdup (root->paths->apt_get);

	g_assert_true (ts_apt_can_read (real, NULL));
	g_assert_true (ts_apt_update (real, &error));
	g_assert_no_error (error);
	g_file_get_contents (path, &arguments, NULL, &error);
	g_assert_no_error (error);
	g_assert_cmpstr (arguments, ==, "indextargets\nupdate\n");
}

static void
assert_not_tried (Root *root, const TsEntry *entry, const char *message)
{
	g_autoptr(GError) error = NULL;
	gboolean describes_apps;

	g_assert_false (ts_apt_try (root->paths, entry, &describes_apps, &error));
	g_assert_error (error, TS_ERROR, TS_ERROR_DOWNLOAD);
	if (strstr (error->message, message) == NULL)
		g_error ("\"%s\" has no \"%s\"", error->message, message);
	g_assert_null (strchr (error->message, '\n'));
}

static void
test_try (void)
{
	g_autoptr(TsTestMaker) maker = ts_test_maker_new ("Maker", NULL);
	g_autoptr(TsTestMaker) other = ts_test_maker_new ("Another", NULL);
	g_autoptr(GBytes) key = ts_test_maker_key (maker, TRUE);
	g_autoptr(GBytes) other_key = ts_test_maker_key (other, TRUE);
	g_autoptr(Root) root = root_new ();

	/* What a computer has as a step after each update must not run after a trial. */
	stand_in (root, "exec /usr/bin/apt-get -o APT::Update::Pre-Invoke::=\"touch $ROOT/hook\""
			" -o APT::Update::Post-Invoke::=\"touch $ROOT/hook\""
			" -o APT::Update::Post-Invoke-Success::=\"touch $ROOT/hook\" \"$@\"");

	for (int expected = 0; expected <= 1; expected++) {
		g_autofree char *address = ts_test_maker_repository (maker, expected);
		g_autofree char *missing = NULL;
		g_autoptr(TsEntry) entry = NULL;
		g_autoptr(TsEntry) wrong_key = NULL;
		g_autoptr(TsEntry) not_there = NULL;
		g_autoptr(TsEntry) unreachable = NULL;
		g_autoptr(GError) error = NULL;
		gboolean describes_apps = !expected;

		if (address == NULL) {
			g_test_skip ("apt-ftparchive is not installed");
			return;
		}

		entry = make_entry (address, key);
		g_assert_true (ts_apt_try (root->paths, entry, &describes_apps, &error));
		g_assert_no_error (error);
		g_assert_cmpint (describes_apps, ==, expected);

		wrong_key = make_entry (address, other_key);
		assert_not_tried (root, wrong_key, "Err:1 file:");
		/* An entry that is off is tried as if it were on: apt is content with one that it does not read. */
		wrong_key->enabled = FALSE;
		assert_not_tried (root, wrong_key, "Err:1 file:");

		missing = g_strconcat (address, "/missing", NULL);
		not_there = make_entry (missing, key);
		assert_not_tried (root, not_there, "File not found");

		/* Nothing listens there. By itself apt takes that as a success. */
		unreachable = make_entry ("http://127.0.0.1:9/debian", key);
		assert_not_tried (root, unreachable, "Err:1 http://127.0.0.1:9/debian");
	}

	g_assert_false (exists (root, "/hook"));
}

static void
test_message (void)
{
	g_autoptr(Root) root = root_new ();
	g_autoptr(TsEntry) entry = make_entry ("https://apt.example.com/debian", NULL);
	g_autoptr(GError) error = NULL;
	gboolean describes_apps;

	/* A server chooses part of what apt says. */
	stand_in (root, "printf 'Get:1 x\\nE: a \\033[31mred\\r\\302\\233 \\377word\\nE: second\\n' >&2; exit 100");
	g_assert_false (ts_apt_try (root->paths, entry, &describes_apps, &error));
	g_assert_error (error, TS_ERROR, TS_ERROR_DOWNLOAD);
	g_assert_cmpstr (error->message, ==, "E: a ?[31mred?? \357\277\275word");
	g_clear_error (&error);

	stand_in (root, "printf 'E: %05000d\\n' 0; exit 100");
	g_assert_false (ts_apt_try (root->paths, entry, &describes_apps, &error));
	g_assert_cmpint (g_utf8_strlen (error->message, -1), <=, 600);
	g_clear_error (&error);

	stand_in (root, "printf 'Err:1 https://x stable InRelease\\n  Connection refused\\n'; exit 100");
	assert_not_tried (root, entry, "Err:1 https://x stable InRelease: Connection refused");

	stand_in (root, "exit 100");
	assert_not_tried (root, entry, "without saying why");

	/* Content, but with nothing to show for it. */
	stand_in (root, "exit 0");
	assert_not_tried (root, entry, "found nothing");

	stand_in (root, "exec yes");
	assert_not_tried (root, entry, "wrote too much");
}

static guint
count_runs (Root *root)
{
	g_autofree char *path = ts_paths_resolve (root->paths, "/runs");
	g_autofree char *runs = NULL;
	g_autoptr(GError) error = NULL;

	g_file_get_contents (path, &runs, NULL, &error);
	g_assert_no_error (error);

	return (guint) strlen (runs);
}

#define LOCKED "echo 'E: Could not get lock /var/lib/apt/lists/lock. It is held by process 1 (x)' >&2; exit 100"

static void
test_update_lock (void)
{
	g_autoptr(Root) root = root_new ();
	g_autoptr(GError) error = NULL;

	stand_in (root, "printf x >> $ROOT/runs; [ $(wc -c < $ROOT/runs) -ge 3 ] || { " LOCKED "; }");
	g_assert_true (ts_apt_update (root->paths, &error));
	g_assert_no_error (error);
	g_assert_cmpuint (count_runs (root), ==, 3);

	write_file (root, "/runs", "", 0644);
	stand_in (root, "printf x >> $ROOT/runs; " LOCKED);
	g_assert_false (ts_apt_update (root->paths, &error));
	g_assert_error (error, TS_ERROR, TS_ERROR_BUSY);
	g_assert_cmpuint (count_runs (root), ==, root->paths->retries);
}

static void
test_update_fails (void)
{
	g_autoptr(Root) root = root_new ();
	g_autoptr(GError) error = NULL;

	stand_in (root, "printf x >> $ROOT/runs; echo 'W: careful'; echo 'E: one' >&2; echo 'E: two' >&2; exit 100");
	g_assert_false (ts_apt_update (root->paths, &error));
	g_assert_error (error, TS_ERROR, TS_ERROR_FAILED);
	g_assert_cmpstr (error->message, ==, "E: one\nE: two");
	g_assert_cmpuint (count_runs (root), ==, 1);
	g_clear_error (&error);

	/* The server chose the label, and nothing is locked. */
	write_file (root, "/runs", "", 0644);
	stand_in (root, "printf x >> $ROOT/runs; "
			"echo \"E: Repository 'x' changed its 'Label' value from 'a' to 'E: Could not get lock'\" >&2; exit 100");
	g_assert_false (ts_apt_update (root->paths, &error));
	g_assert_error (error, TS_ERROR, TS_ERROR_FAILED);
	g_assert_cmpuint (count_runs (root), ==, 1);
}

/* With the real apt-get, in a root of its own. */
static void
test_update (void)
{
	g_autoptr(TsTestMaker) maker = ts_test_maker_new ("Maker", NULL);
	g_autoptr(GBytes) key = ts_test_maker_key (maker, TRUE);
	g_autofree char *address = ts_test_maker_repository (maker, FALSE);
	g_autoptr(Root) root = root_new ();
	g_autoptr(TsEntry) entry = NULL;
	g_autoptr(TsEntry) unreachable = NULL;
	g_autofree char *text = NULL;
	g_autofree char *unreachable_text = NULL;
	g_autofree char *lists = NULL;
	g_autofree char *list = NULL;
	g_autoptr(GError) error = NULL;

	if (address == NULL) {
		g_test_skip ("apt-ftparchive is not installed");
		return;
	}

	entry = make_entry (address, key);
	text = ts_entry_to_text (entry);
	write_file (root, PARTS "good.sources", text, 0644);
	/* Nothing listens there. It must not make the update fail. */
	unreachable = make_entry ("http://127.0.0.1:9/debian", key);
	unreachable_text = ts_entry_to_text (unreachable);
	write_file (root, PARTS "unreachable.sources", unreachable_text, 0644);

	/* The steps after an update are for the real root alone. */
	stand_in (root, "exec /usr/bin/apt-get -o Acquire::Retries=0"
			" -o APT::Update::Post-Invoke-Success::=\"touch $ROOT/hook\" \"$@\"");
	g_assert_true (ts_apt_update (root->paths, &error));
	g_assert_no_error (error);
	g_assert_false (exists (root, "/hook"));

	lists = g_strdelimit (g_strdup (address + strlen ("file:")), "/", '_');
	list = g_strconcat ("/var/lib/apt/lists/", lists, "_dists_stable_InRelease", NULL);
	g_assert_true (exists (root, list));
}

int
main (int argc, char **argv)
{
	/* A temporary folder of its own, to see that nothing is left in it. */
	g_autofree char *folder = g_strdup ("/tmp/ts-XXXXXX");
	int result;

	g_assert_nonnull (g_mkdtemp (folder));
	g_assert_cmpint (g_chmod (folder, 0755), ==, 0);
	g_setenv ("TMPDIR", folder, TRUE);

	g_test_init (&argc, &argv, NULL);

	g_test_add_func ("/apt/paths", test_paths);
	g_test_add_func ("/apt/can-read", test_can_read);
	g_test_add_func ("/apt/two-keys", test_two_keys);
	g_test_add_func ("/apt/same-key-twice", test_same_key_twice);
	g_test_add_func ("/apt/no-apt", test_no_apt);
	g_test_add_func ("/apt/real-root", test_real_root);
	g_test_add_func ("/apt/try", test_try);
	g_test_add_func ("/apt/message", test_message);
	g_test_add_func ("/apt/update-lock", test_update_lock);
	g_test_add_func ("/apt/update-fails", test_update_fails);
	g_test_add_func ("/apt/update", test_update);

	result = g_test_run ();

	/* This fails when a test, or what it tests, left anything. */
	g_assert_cmpint (g_rmdir (folder), ==, 0);

	return result;
}

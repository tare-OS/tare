/* SPDX-License-Identifier: MIT */

#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include <glib/gstdio.h>

#include "ts-error.h"
#include "ts-system.h"

#define PARTS "/etc/apt/sources.list.d/"

/* What apt reads without a complaint, and what it does not read. */
#define SOURCE(host) "Types: deb\nURIs: https://" host ".example.com/\nSuites: stable\nComponents: main\n"
#define SIGNED(host, key) SOURCE (host) "Signed-By: " key "\n"
#define BROKEN "Types: deb\nSuites: stable\n"

static TsPaths *
make_root (void)
{
	g_autofree char *folder = NULL;
	g_autofree char *parts = NULL;
	g_autoptr(GError) error = NULL;
	TsPaths *paths;

	folder = g_dir_make_tmp ("ts-root-XXXXXX", &error);
	g_assert_no_error (error);
	paths = ts_paths_new (folder);
	parts = ts_paths_resolve (paths, PARTS);
	g_assert_cmpint (g_mkdir_with_parents (parts, 0755), ==, 0);

	return paths;
}

static void
delete_root (TsPaths *paths)
{
	const char *argv[] = { "/usr/bin/rm", "-r", "--", paths->root, NULL };
	g_autoptr(GError) error = NULL;
	int status;

	g_spawn_sync (NULL, (char **) argv, NULL, G_SPAWN_DEFAULT, NULL, NULL, NULL, NULL, &status, &error);
	g_assert_no_error (error);
	g_assert_cmpint (status, ==, 0);
	ts_paths_free (paths);
}

static void
put (const TsPaths *paths, const char *path, const char *content, int mode)
{
	g_autofree char *full_path = ts_paths_resolve (paths, path);
	g_autoptr(GError) error = NULL;

	g_file_set_contents (full_path, content, -1, &error);
	g_assert_no_error (error);
	g_assert_cmpint (g_chmod (full_path, mode), ==, 0);
}

static void
assert_file (const TsPaths *paths, const char *path, const char *content, int mode)
{
	g_autofree char *full_path = ts_paths_resolve (paths, path);
	g_autofree char *found = NULL;
	g_autoptr(GError) error = NULL;
	GStatBuf status;

	g_file_get_contents (full_path, &found, NULL, &error);
	g_assert_no_error (error);
	g_assert_cmpstr (found, ==, content);
	g_assert_cmpint (g_lstat (full_path, &status), ==, 0);
	g_assert_true (S_ISREG (status.st_mode));
	g_assert_cmpint (status.st_mode & 07777, ==, mode);
}

static void
assert_no_file (const TsPaths *paths, const char *path)
{
	g_autofree char *full_path = ts_paths_resolve (paths, path);
	GStatBuf status;

	g_assert_cmpint (g_lstat (full_path, &status), !=, 0);
}

/* Also that a write left no half file beside the others. */
static void
assert_count (const TsPaths *paths, guint expected)
{
	g_autofree char *full_path = ts_paths_resolve (paths, PARTS);
	g_autoptr(GError) error = NULL;
	g_autoptr(GDir) dir = g_dir_open (full_path, 0, &error);
	guint count = 0;

	g_assert_no_error (error);
	while (g_dir_read_name (dir) != NULL)
		count++;
	g_assert_cmpuint (count, ==, expected);
}

static void
change_write (TsChange *change, const char *path, const char *content)
{
	g_autoptr(GBytes) bytes = g_bytes_new (content, strlen (content));

	ts_change_write (change, path, bytes);
}

static void
test_apply (void)
{
	TsPaths *paths = make_root ();
	g_autoptr(TsChange) change = ts_change_new (paths);
	g_autoptr(GError) error = NULL;
	g_autofree char *folder = ts_paths_resolve (paths, "/var/lib/tare-sources/off");
	g_autofree char *still_broken = NULL;
	GStatBuf status;
	mode_t mask;

	put (paths, PARTS "old.sources", SOURCE ("old"), 0600);
	put (paths, PARTS "gone.sources", SOURCE ("gone"), 0644);

	change_write (change, PARTS "old.sources", SOURCE ("changed"));
	change_write (change, "/var/lib/tare-sources/off/new.before", "new");
	ts_change_delete (change, PARTS "gone.sources");
	ts_change_delete (change, PARTS "never-there.sources");
	ts_change_delete (change, "/no/such/folder/file");

	/* The modes do not depend on who starts the program. */
	mask = umask (077);
	g_assert_true (ts_change_apply (change, &still_broken, &error));
	g_assert_cmpint (umask (mask), ==, 077);
	g_assert_no_error (error);
	g_assert_null (still_broken);

	assert_file (paths, PARTS "old.sources", SOURCE ("changed"), 0600);
	assert_file (paths, "/var/lib/tare-sources/off/new.before", "new", 0644);
	assert_no_file (paths, PARTS "gone.sources");
	assert_no_file (paths, "/no");
	assert_count (paths, 1);
	g_assert_cmpint (g_stat (folder, &status), ==, 0);
	g_assert_cmpint (status.st_mode & 07777, ==, 0755);

	/* Once only. */
	g_assert_false (ts_change_apply (change, NULL, &error));
	g_assert_error (error, TS_ERROR, TS_ERROR_FAILED);

	delete_root (paths);
}

/* An address can have a password in it. */
static void
test_modes (void)
{
	TsPaths *paths = make_root ();
	g_autoptr(TsChange) change = ts_change_new (paths);
	g_autoptr(TsChange) no_source = ts_change_new (paths);
	g_autoptr(GBytes) content = g_bytes_new_static ("copy", 4);
	g_autoptr(GError) error = NULL;
	g_autofree char *link = ts_paths_resolve (paths, PARTS "link.sources");

	put (paths, PARTS "secret.sources", SOURCE ("secret"), 0600);
	put (paths, PARTS "group.sources", SOURCE ("group"), 0640);
	put (paths, "/etc/apt/linked", SOURCE ("linked"), 0600);
	put (paths, "/etc/apt/open.after", "from before", 0644);
	g_assert_cmpint (symlink ("../linked", link), ==, 0);

	/* The second write is as the first, and a copy does not depend on what comes before it. */
	change_write (change, PARTS "secret.sources", SOURCE ("changed"));
	change_write (change, PARTS "secret.sources", SOURCE ("changed-again"));
	change_write (change, PARTS "group.sources", SOURCE ("group-changed"));
	change_write (change, PARTS "link.sources", SOURCE ("not-linked"));
	ts_change_write_copy (change, "/etc/apt/secret.before", content, PARTS "secret.sources");
	ts_change_write_copy (change, "/etc/apt/open.after", content, PARTS "secret.sources");
	ts_change_write_copy (change, "/etc/apt/group.before", content, PARTS "group.sources");
	ts_change_write_copy (change, "/etc/apt/link.before", content, PARTS "link.sources");
	g_assert_true (ts_change_apply (change, NULL, &error));
	g_assert_no_error (error);

	assert_file (paths, PARTS "secret.sources", SOURCE ("changed-again"), 0600);
	assert_file (paths, PARTS "group.sources", SOURCE ("group-changed"), 0640);
	/* The mode is that of the file the link led to, which could be read through it. */
	assert_file (paths, PARTS "link.sources", SOURCE ("not-linked"), 0600);
	assert_file (paths, "/etc/apt/linked", SOURCE ("linked"), 0600);
	assert_file (paths, "/etc/apt/secret.before", "copy", 0600);
	assert_file (paths, "/etc/apt/open.after", "copy", 0600);
	assert_file (paths, "/etc/apt/group.before", "copy", 0640);
	assert_file (paths, "/etc/apt/link.before", "copy", 0600);

	/* Who may read a copy of nothing is not known. */
	ts_change_write_copy (no_source, "/etc/apt/other.before", content, PARTS "missing.sources");
	g_assert_false (ts_change_apply (no_source, NULL, &error));
	g_assert_error (error, TS_ERROR, TS_ERROR_FAILED);
	assert_no_file (paths, "/etc/apt/other.before");

	delete_root (paths);
}

static void
test_modes_undo (void)
{
	TsPaths *paths = make_root ();
	g_autoptr(TsChange) change = ts_change_new (paths);
	g_autoptr(GBytes) content = g_bytes_new_static ("copy", 4);
	g_autoptr(GError) error = NULL;

	put (paths, PARTS "kept.sources", SIGNED ("a", "/one.gpg"), 0644);
	put (paths, PARTS "secret.sources", SOURCE ("secret"), 0600);
	put (paths, "/etc/apt/open.after", "from before", 0644);

	change_write (change, PARTS "secret.sources", SIGNED ("a", "/two.gpg"));
	ts_change_write_copy (change, "/etc/apt/open.after", content, PARTS "secret.sources");
	g_assert_false (ts_change_apply (change, NULL, &error));
	g_assert_error (error, TS_ERROR, TS_ERROR_APT_UNREADABLE);

	assert_file (paths, PARTS "secret.sources", SOURCE ("secret"), 0600);
	assert_file (paths, "/etc/apt/open.after", "from before", 0644);

	delete_root (paths);
}

static void
test_owner (void)
{
	TsPaths *paths;
	g_autofree char *path = NULL;
	g_autoptr(TsChange) change = NULL;
	g_autoptr(GError) error = NULL;
	GStatBuf status;

	if (geteuid () != 0) {
		g_test_skip ("only root can give a file to another user");
		return;
	}

	paths = make_root ();
	path = ts_paths_resolve (paths, PARTS "secret.sources");
	put (paths, PARTS "secret.sources", SOURCE ("secret"), 0640);
	g_assert_cmpint (chown (path, 1, 2), ==, 0);

	change = ts_change_new (paths);
	change_write (change, PARTS "secret.sources", SOURCE ("changed"));
	g_assert_true (ts_change_apply (change, NULL, &error));
	g_assert_no_error (error);
	assert_file (paths, PARTS "secret.sources", SOURCE ("changed"), 0640);
	g_assert_cmpint (g_stat (path, &status), ==, 0);
	g_assert_cmpuint (status.st_uid, ==, 1);
	g_assert_cmpuint (status.st_gid, ==, 2);

	delete_root (paths);
}

static void
test_undo (void)
{
	TsPaths *paths = make_root ();
	g_autoptr(TsChange) change = ts_change_new (paths);
	g_autofree char *link = ts_paths_resolve (paths, PARTS "link.sources");
	g_autofree char *target = NULL;
	g_autofree char *still_broken = NULL;
	g_autoptr(GError) error = NULL;

	put (paths, PARTS "kept.sources", SIGNED ("a", "/one.gpg"), 0644);
	put (paths, PARTS "old.sources", SOURCE ("old"), 0640);
	put (paths, PARTS "gone.sources", SOURCE ("gone"), 0604);
	put (paths, "/etc/apt/linked", SOURCE ("linked"), 0644);
	g_assert_cmpint (symlink ("../linked", link), ==, 0);

	change_write (change, PARTS "old.sources", SOURCE ("changed"));
	change_write (change, PARTS "old.sources", SOURCE ("changed-again"));
	ts_change_delete (change, PARTS "gone.sources");
	change_write (change, PARTS "link.sources", SOURCE ("not-linked"));
	/* The same place as the one that is kept, with another key. */
	change_write (change, PARTS "new.sources", SIGNED ("a", "/two.gpg"));
	change_write (change, "/etc/apt/other/new", "new");

	g_assert_false (ts_change_apply (change, &still_broken, &error));
	g_assert_error (error, TS_ERROR, TS_ERROR_APT_UNREADABLE);
	g_assert_true (g_str_has_prefix (error->message, "E: Conflicting values set for option Signed-By"));
	g_assert_null (strchr (error->message, '\n'));
	g_assert_null (still_broken);
	g_clear_error (&error);

	assert_file (paths, PARTS "kept.sources", SIGNED ("a", "/one.gpg"), 0644);
	assert_file (paths, PARTS "old.sources", SOURCE ("old"), 0640);
	assert_file (paths, PARTS "gone.sources", SOURCE ("gone"), 0604);
	assert_no_file (paths, PARTS "new.sources");
	assert_no_file (paths, "/etc/apt/other/new");
	target = g_file_read_link (link, &error);
	g_assert_no_error (error);
	g_assert_cmpstr (target, ==, "../linked");
	assert_file (paths, "/etc/apt/linked", SOURCE ("linked"), 0644);
	assert_count (paths, 4);

	delete_root (paths);
}

static void
test_still_broken (void)
{
	TsPaths *paths = make_root ();
	g_autoptr(TsChange) first = ts_change_new (paths);
	g_autoptr(TsChange) second = ts_change_new (paths);
	g_autofree char *still_broken = NULL;
	g_autoptr(GError) error = NULL;

	put (paths, PARTS "one.sources", BROKEN, 0644);
	put (paths, PARTS "two.sources", BROKEN, 0644);

	change_write (first, PARTS "one.sources", SOURCE ("one"));
	g_assert_true (ts_change_apply (first, &still_broken, &error));
	g_assert_no_error (error);
	g_assert_true (g_str_has_prefix (still_broken, "E: Malformed entry"));
	g_assert_nonnull (strstr (still_broken, "two.sources"));
	assert_file (paths, PARTS "one.sources", SOURCE ("one"), 0644);
	assert_file (paths, PARTS "two.sources", BROKEN, 0644);
	g_clear_pointer (&still_broken, g_free);

	/* The last fault. */
	ts_change_delete (second, PARTS "two.sources");
	g_assert_true (ts_change_apply (second, &still_broken, &error));
	g_assert_no_error (error);
	g_assert_null (still_broken);
	assert_no_file (paths, PARTS "two.sources");

	delete_root (paths);
}

static void
test_write_fails (void)
{
	TsPaths *paths;
	g_autofree char *parts = NULL;
	g_autoptr(TsChange) write = NULL;
	g_autoptr(TsChange) delete = NULL;
	g_autoptr(GError) error = NULL;

	if (geteuid () == 0) {
		g_test_skip ("root can write in any folder");
		return;
	}

	paths = make_root ();
	parts = ts_paths_resolve (paths, PARTS);
	put (paths, "/etc/apt/first", "before", 0640);
	put (paths, PARTS "second.sources", SOURCE ("second"), 0644);
	g_assert_cmpint (g_chmod (parts, 0555), ==, 0);

	write = ts_change_new (paths);
	change_write (write, "/etc/apt/first", "after");
	change_write (write, "/etc/apt/new", "new");
	change_write (write, PARTS "second.sources", SOURCE ("changed"));
	g_assert_false (ts_change_apply (write, NULL, &error));
	g_assert_error (error, TS_ERROR, TS_ERROR_FAILED);
	/* What was not done needs no putting back. */
	g_assert_null (strstr (error->message, "put back"));
	g_clear_error (&error);
	assert_file (paths, "/etc/apt/first", "before", 0640);
	assert_no_file (paths, "/etc/apt/new");
	assert_file (paths, PARTS "second.sources", SOURCE ("second"), 0644);

	delete = ts_change_new (paths);
	ts_change_delete (delete, "/etc/apt/first");
	ts_change_delete (delete, PARTS "second.sources");
	g_assert_false (ts_change_apply (delete, NULL, &error));
	g_assert_error (error, TS_ERROR, TS_ERROR_FAILED);
	assert_file (paths, "/etc/apt/first", "before", 0640);
	assert_file (paths, PARTS "second.sources", SOURCE ("second"), 0644);

	g_assert_cmpint (g_chmod (parts, 0755), ==, 0);
	delete_root (paths);
}

/* What cannot be put back is refused before anything is written. */
static void
test_not_a_file (void)
{
	TsPaths *paths = make_root ();
	g_autoptr(TsChange) change = ts_change_new (paths);
	g_autoptr(GError) error = NULL;

	change_write (change, "/etc/apt/first", "new");
	change_write (change, "/etc/apt/sources.list.d", "a folder has this name");
	g_assert_false (ts_change_apply (change, NULL, &error));
	g_assert_error (error, TS_ERROR, TS_ERROR_FAILED);
	assert_no_file (paths, "/etc/apt/first");

	delete_root (paths);
}

/* A path that would leave the root, or that is not a system path, is refused together with the whole change. */
static void
test_outside (void)
{
	const char *const refused[] = {
		"/../outside", "/etc/apt/../../outside", "etc/apt/x",
		/* These stay in the root, but would be another file than the one that is named. */
		"/etc/apt/sources.list.d/../x", "/etc/apt/..", "",
	};

	for (guint i = 0; i < G_N_ELEMENTS (refused); i++) {
		for (int delete = 0; delete <= 1; delete++) {
			/* The root is a folder in another, to see what is beside it. */
			TsPaths *around = make_root ();
			g_autofree char *root = ts_paths_resolve (around, "/root");
			g_autofree char *parts = g_strconcat (root, PARTS, NULL);
			g_autoptr(TsPaths) paths = ts_paths_new (root);
			g_autoptr(TsChange) change = ts_change_new (paths);
			g_autoptr(GError) error = NULL;

			g_assert_cmpint (g_mkdir_with_parents (parts, 0755), ==, 0);
			put (around, "/outside", "beside the root", 0644);
			put (paths, "/outside", "in the root", 0644);
			put (paths, "/etc/apt/x", "x", 0644);
			put (paths, PARTS "gone.sources", SOURCE ("gone"), 0644);

			g_assert_null (ts_paths_resolve (paths, refused[i]));

			change_write (change, PARTS "good.sources", SOURCE ("good"));
			if (delete)
				ts_change_delete (change, refused[i]);
			else
				change_write (change, refused[i], "changed");
			ts_change_delete (change, PARTS "gone.sources");

			g_assert_false (ts_change_apply (change, NULL, &error));
			g_assert_error (error, TS_ERROR, TS_ERROR_FAILED);
			g_assert_nonnull (strstr (error->message, refused[i]));

			assert_file (around, "/outside", "beside the root", 0644);
			assert_file (paths, "/outside", "in the root", 0644);
			assert_file (paths, "/etc/apt/x", "x", 0644);
			assert_file (paths, PARTS "gone.sources", SOURCE ("gone"), 0644);
			assert_no_file (paths, PARTS "good.sources");
			assert_count (paths, 1);
			/* Not under the folder that the program was started in either. */
			g_assert_false (g_file_test ("etc/apt/x", G_FILE_TEST_EXISTS));

			delete_root (around);
		}
	}
}

/* Dots that are only part of a name are no way out. */
static void
test_dots_in_name (void)
{
	TsPaths *paths = make_root ();
	g_autoptr(TsChange) change = ts_change_new (paths);
	g_autoptr(GError) error = NULL;

	change_write (change, "/etc/apt/..a", "a");
	change_write (change, "/etc/apt/b..", "b");
	g_assert_true (ts_change_apply (change, NULL, &error));
	g_assert_no_error (error);
	assert_file (paths, "/etc/apt/..a", "a", 0644);
	assert_file (paths, "/etc/apt/b..", "b", 0644);

	delete_root (paths);
}

int
main (int argc, char **argv)
{
	g_test_init (&argc, &argv, NULL);

	g_test_add_func ("/change/apply", test_apply);
	g_test_add_func ("/change/modes", test_modes);
	g_test_add_func ("/change/modes-undo", test_modes_undo);
	g_test_add_func ("/change/owner", test_owner);
	g_test_add_func ("/change/undo", test_undo);
	g_test_add_func ("/change/still-broken", test_still_broken);
	g_test_add_func ("/change/write-fails", test_write_fails);
	g_test_add_func ("/change/not-a-file", test_not_a_file);
	g_test_add_func ("/change/outside", test_outside);
	g_test_add_func ("/change/dots-in-name", test_dots_in_name);

	return g_test_run ();
}

/* SPDX-License-Identifier: MIT */

#include <string.h>

#include <gio/gio.h>
#include <glib/gstdio.h>

#include "ts-test.h"

#define APT_FTPARCHIVE "/usr/bin/apt-ftparchive"

#define APPS \
	"---\n" \
	"File: DEP-11\n" \
	"Version: '0.16'\n" \
	"Origin: ts-test\n" \
	"---\n" \
	"Type: desktop-application\n" \
	"ID: com.example.App\n" \
	"Package: example\n" \
	"Name:\n" \
	"  C: Example\n" \
	"Summary:\n" \
	"  C: An example\n"

/* The folder it runs in may be NULL. */
static GBytes *
run (const char *folder, const char *const *argv)
{
	char *const environment[] = { "PATH=/usr/bin:/bin", "LC_ALL=C", NULL };
	g_autoptr(GSubprocessLauncher) launcher = NULL;
	g_autoptr(GSubprocess) process = NULL;
	g_autoptr(GBytes) output = NULL;
	g_autoptr(GBytes) complaints = NULL;
	g_autoptr(GError) error = NULL;

	launcher = g_subprocess_launcher_new (G_SUBPROCESS_FLAGS_STDOUT_PIPE | G_SUBPROCESS_FLAGS_STDERR_PIPE);
	g_subprocess_launcher_set_environ (launcher, (char **) environment);
	if (folder != NULL)
		g_subprocess_launcher_set_cwd (launcher, folder);

	process = g_subprocess_launcher_spawnv (launcher, argv, &error);
	g_assert_no_error (error);
	g_subprocess_communicate (process, NULL, NULL, &output, &complaints, &error);
	g_assert_no_error (error);

	if (!g_subprocess_get_successful (process)) {
		gsize length;
		const char *text = g_bytes_get_data (complaints, &length);

		g_error ("%s failed: %.*s", argv[0], (int) length, text != NULL ? text : "");
	}

	return g_steal_pointer (&output);
}

static void
delete_folder (const char *folder)
{
	const char *const argv[] = { "/usr/bin/rm", "-r", "--", folder, NULL };
	g_autoptr(GBytes) output = run (NULL, argv);
}

GBytes *
ts_test_maker_gpg (TsTestMaker *maker, const char *argument, ...)
{
	g_autoptr(GPtrArray) argv = g_ptr_array_new ();
	va_list arguments;

	g_ptr_array_add (argv, (gpointer) "/usr/bin/gpg");
	g_ptr_array_add (argv, (gpointer) "--homedir");
	g_ptr_array_add (argv, maker->dir);
	g_ptr_array_add (argv, (gpointer) "--no-options");
	/* A setting of this computer would make the key differ from what ts_key_read() gives. */
	g_ptr_array_add (argv, (gpointer) "--no-comments");
	g_ptr_array_add (argv, (gpointer) "--no-emit-version");
	g_ptr_array_add (argv, (gpointer) "--batch");
	g_ptr_array_add (argv, (gpointer) "--quiet");
	g_ptr_array_add (argv, (gpointer) "--utf8-strings");
	g_ptr_array_add (argv, (gpointer) "--pinentry-mode=loopback");
	g_ptr_array_add (argv, (gpointer) "--passphrase=");

	va_start (arguments, argument);
	for (const char *next = argument; next != NULL; next = va_arg (arguments, const char *))
		g_ptr_array_add (argv, (gpointer) next);
	va_end (arguments);
	g_ptr_array_add (argv, NULL);

	return run (NULL, (const char *const *) argv->pdata);
}

TsTestMaker *
ts_test_maker_new (const char *owner, const char *expire)
{
	TsTestMaker *maker = g_new0 (TsTestMaker, 1);
	g_autoptr(GBytes) output = NULL;
	g_autoptr(GError) error = NULL;

	/* A short path: that of the agent's socket has a limit. */
	maker->dir = g_dir_make_tmp ("ts-XXXXXX", &error);
	g_assert_no_error (error);
	maker->repositories = g_ptr_array_new_with_free_func (g_free);

	if (expire == NULL)
		output = ts_test_maker_gpg (maker, "--quick-gen-key", owner, "ed25519", "sign", "never", NULL);
	else
		output = ts_test_maker_gpg (maker, "--faked-system-time", "20200101T000000",
					    "--quick-gen-key", owner, "ed25519", "sign", expire, NULL);

	return maker;
}

void
ts_test_maker_free (TsTestMaker *maker)
{
	const char *const stop[] = { "/usr/bin/gpgconf", "--homedir", maker->dir, "--kill", "all", NULL };
	const char *const forget[] = { "/usr/bin/gpgconf", "--homedir", maker->dir, "--remove-socketdir", NULL };
	g_autoptr(GBytes) stopped = run (NULL, stop);
	g_autoptr(GSubprocess) forgetting = NULL;

	/* The folder of the agent's socket, in /run/user. It fails where there is none, which is as good. */
	forgetting = g_subprocess_newv (forget, G_SUBPROCESS_FLAGS_STDERR_SILENCE, NULL);
	g_assert_nonnull (forgetting);
	g_subprocess_wait (forgetting, NULL, NULL);

	for (guint i = 0; i < maker->repositories->len; i++)
		delete_folder (g_ptr_array_index (maker->repositories, i));
	delete_folder (maker->dir);

	g_ptr_array_unref (maker->repositories);
	g_free (maker->dir);
	g_free (maker);
}

GBytes *
ts_test_maker_key (TsTestMaker *maker, gboolean armored)
{
	return ts_test_maker_gpg (maker, "--export", armored ? "--armor" : NULL, NULL);
}

static void
write_file (const char *folder, const char *path, const char *content, gssize length)
{
	g_autofree char *full_path = g_build_filename (folder, path, NULL);
	g_autofree char *parent = g_path_get_dirname (full_path);
	g_autoptr(GError) error = NULL;

	g_assert_cmpint (g_mkdir_with_parents (parent, 0755), ==, 0);
	g_file_set_contents (full_path, content, length, &error);
	g_assert_no_error (error);
}

char *
ts_test_maker_repository (TsTestMaker *maker, gboolean describes_apps)
{
	const char *const list[] = {
		APT_FTPARCHIVE,
		"-o", "APT::FTPArchive::Release::Suite=stable",
		"-o", "APT::FTPArchive::Release::Codename=stable",
		"-o", "APT::FTPArchive::Release::Architectures=amd64",
		"-o", "APT::FTPArchive::Release::Components=main",
		"release", "dists/stable", NULL
	};
	char *folder;
	g_autofree char *release = NULL;
	g_autofree char *signed_release = NULL;
	g_autoptr(GBytes) release_text = NULL;
	g_autoptr(GBytes) output = NULL;
	g_autoptr(GError) error = NULL;

	if (!g_file_test (APT_FTPARCHIVE, G_FILE_TEST_IS_EXECUTABLE))
		return NULL;

	folder = g_dir_make_tmp ("ts-XXXXXX", &error);
	g_assert_no_error (error);
	g_ptr_array_add (maker->repositories, folder);
	/* When root runs apt, apt reads the repository as another user. */
	g_assert_cmpint (g_chmod (folder, 0755), ==, 0);

	write_file (folder, "dists/stable/main/binary-amd64/Packages", "", 0);
	if (describes_apps)
		write_file (folder, "dists/stable/main/dep11/Components-amd64.yml", APPS, -1);

	release_text = run (folder, list);
	write_file (folder, "dists/stable/Release", g_bytes_get_data (release_text, NULL),
		    (gssize) g_bytes_get_size (release_text));

	release = g_build_filename (folder, "dists/stable/Release", NULL);
	signed_release = g_build_filename (folder, "dists/stable/InRelease", NULL);
	output = ts_test_maker_gpg (maker, "--output", signed_release, "--clearsign", release, NULL);

	return g_strconcat ("file:", folder, NULL);
}

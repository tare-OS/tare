/* SPDX-License-Identifier: MIT */

#include <errno.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/stat.h>
#include <unistd.h>

#include <glib/gstdio.h>

#include "ts-apt.h"
#include "ts-commands.h"
#include "ts-error.h"

#define PARTS "/etc/apt/sources.list.d/"
#define PREFERENCES "/etc/apt/preferences.d/"
#define KEYS "/etc/apt/keyrings/"
#define STATE "/var/lib/tare-sources/"
#define OFF STATE "off/"
#define CATALOG "/usr/share/swcatalog/"
#define NVIDIA_XML "xml/tare-nvidia-driver.xml"
#define NVIDIA_ICON "icons/tare/128x128/dev.tareos.NvidiaDriver.png"
#define DEFINITIONS "/usr/share/tare/sources/"
#define CLAUDE_DEFAULT "/etc/default/claude-desktop"

#define CLAUDE_LINE "CLAUDE_DESKTOP_ADD_REPO=\"false\"\n"
#define OFF_LINE "Enabled: no\n"

#define NAMES(...) ((const char *[]) { __VA_ARGS__, NULL })

/* As install.sh and debian-late.sh wrote them. */
#define LEGACY(address, suite, components, key) \
	"Types: deb\n" \
	"URIs: " address "\n" \
	"Suites: " suite "\n" \
	components \
	"Architectures: amd64\n" \
	"Signed-By: " KEYS key "\n"

#define LEGACY_DOCKER_WITH(suite) \
	LEGACY ("https://download.docker.com/linux/debian", suite, "Components: stable\n", "docker.gpg")
#define LEGACY_DOCKER LEGACY_DOCKER_WITH ("trixie")
#define LEGACY_CLAUDE \
	LEGACY ("https://downloads.claude.ai/claude-desktop/apt/stable", "stable", "Components: main\n", \
		"downloads.claude.ai.asc")

static const struct {
	const char	*name;
	const char	*key;
	const char	*text;
} legacy[] = {
	{ "github-cli", KEYS "github-cli.gpg",
	  LEGACY ("https://cli.github.com/packages", "stable", "Components: main\n", "github-cli.gpg") },
	{ "mozilla", KEYS "mozilla.gpg",
	  LEGACY ("https://packages.mozilla.org/apt", "mozilla", "Components: main\n", "mozilla.gpg") },
	{ "nvidia", KEYS "nvidia.gpg",
	  LEGACY ("https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/", "/", "", "nvidia.gpg") },
	{ "docker", KEYS "docker.gpg", LEGACY_DOCKER },
	{ "vscode", KEYS "packages.microsoft.asc",
	  LEGACY ("https://packages.microsoft.com/repos/code", "stable", "Components: main\n",
		  "packages.microsoft.asc") },
	{ "claude-desktop", KEYS "downloads.claude.ai.asc", LEGACY_CLAUDE },
};

/* As PackageKit leaves the installer's file after it was turned off and on. */
#define PACKAGEKIT_DOCKER \
	"Architectures: amd64\n" \
	"Components: stable\n" \
	"Signed-By: " KEYS "docker.gpg\n" \
	"Suites: trixie\n" \
	"Types: deb\n" \
	"URIs: https://download.docker.com/linux/debian\n"

/* Another file with Mozilla's source, as people make it from Mozilla's own page. */
#define MOZILLA_LINE \
	"deb [signed-by=" KEYS "mozilla.gpg] https://packages.mozilla.org/apt mozilla main\n"

/* Claude's package's own. */
#define CLAUDE_LIST \
	"deb [arch=amd64,arm64 signed-by=/usr/share/keyrings/claude-desktop-archive-keyring.asc] " \
	"https://downloads.claude.ai/claude-desktop/apt/stable stable main\n"

typedef struct {
	TsPaths		*paths;
	GError		*error;
} Fixture;

/* What was written on standard error. */
static GString *warnings;

static void
keep_warning (const char *text)
{
	g_string_append (warnings, text);
}

static void
run (const char *const *argv)
{
	g_autoptr(GError) error = NULL;
	int status = -1;

	g_spawn_sync (NULL, (char **) argv, NULL, G_SPAWN_DEFAULT, NULL, NULL, NULL, NULL, &status, &error);
	g_assert_no_error (error);
	g_assert_cmpint (status, ==, 0);
}

static void
put_mode (Fixture *fixture, const char *path, const char *content, int mode)
{
	g_autofree char *full_path = ts_paths_resolve (fixture->paths, path);
	g_autofree char *parent = g_path_get_dirname (full_path);
	g_autoptr(GError) error = NULL;

	g_assert_cmpint (g_mkdir_with_parents (parent, 0755), ==, 0);
	g_file_set_contents_full (full_path, content, -1, G_FILE_SET_CONTENTS_NONE, mode, &error);
	g_assert_no_error (error);
}

static void
put (Fixture *fixture, const char *path, const char *content)
{
	put_mode (fixture, path, content, 0644);
}

static void
delete_file (Fixture *fixture, const char *path)
{
	g_autofree char *full_path = ts_paths_resolve (fixture->paths, path);

	g_assert_cmpint (g_unlink (full_path), ==, 0);
}

static gboolean
exists (Fixture *fixture, const char *path)
{
	g_autofree char *full_path = ts_paths_resolve (fixture->paths, path);
	GStatBuf status;

	return g_lstat (full_path, &status) == 0;
}

static char *
get_text (Fixture *fixture, const char *path)
{
	g_autofree char *full_path = ts_paths_resolve (fixture->paths, path);
	g_autoptr(GError) error = NULL;
	char *text = NULL;

	g_file_get_contents (full_path, &text, NULL, &error);
	g_assert_no_error (error);

	return text != NULL ? text : g_strdup ("");
}

static void
assert_text (Fixture *fixture, const char *path, const char *expected)
{
	g_autofree char *text = get_text (fixture, path);

	g_assert_cmpstr (text, ==, expected);
}

/* That a file is one of the files in the folder of definitions, byte for byte. */
static void
assert_defined (Fixture *fixture, const char *path, const char *definition)
{
	g_autofree char *definition_path = g_strconcat (DEFINITIONS, definition, NULL);
	g_autofree char *full_path = ts_paths_resolve (fixture->paths, path);
	g_autofree char *full_definition = ts_paths_resolve (fixture->paths, definition_path);
	g_autofree char *content = NULL;
	g_autofree char *expected = NULL;
	gsize length = 0;
	gsize expected_length = 0;

	g_assert_true (g_file_get_contents (full_path, &content, &length, NULL));
	g_assert_true (g_file_get_contents (full_definition, &expected, &expected_length, NULL));
	g_assert_cmpuint (expected_length, >, 0);
	g_assert_cmpmem (content, length, expected, expected_length);
}

/* That a source and its copy are the definition, on or off. */
static void
assert_replaced (Fixture *fixture, const char *name, gboolean enabled)
{
	g_autofree char *definition = g_strconcat (name, ".sources", NULL);
	g_autofree char *path = g_strconcat (PARTS, definition, NULL);
	g_autofree char *copy = g_strconcat (STATE, definition, NULL);

	assert_defined (fixture, copy, definition);
	if (enabled) {
		assert_defined (fixture, path, definition);
	} else {
		g_autofree char *definition_path = g_strconcat (DEFINITIONS, definition, NULL);
		g_autofree char *text = get_text (fixture, definition_path);
		g_auto(GStrv) parts = g_strsplit (text, "Types: deb\n", 2);
		g_autofree char *expected = g_strjoinv ("Types: deb\n" OFF_LINE, parts);

		g_assert_cmpuint (g_strv_length (parts), ==, 2);
		assert_text (fixture, path, expected);
	}
}

static void
assert_apt_can_read (Fixture *fixture)
{
	g_autofree char *reason = NULL;

	g_assert_true (ts_apt_can_read (fixture->paths, &reason));
	g_assert_cmpstr (reason, ==, NULL);
}

static void
assert_refreshed (Fixture *fixture)
{
	gboolean result = ts_refresh (fixture->paths, &fixture->error);

	g_assert_no_error (fixture->error);
	g_assert_true (result);
	g_clear_error (&fixture->error);
}

static void
assert_failed (Fixture *fixture, TsError code, const char *message)
{
	g_assert_false (ts_refresh (fixture->paths, &fixture->error));
	g_assert_error (fixture->error, TS_ERROR, (int) code);
	if (fixture->error != NULL && strstr (fixture->error->message, message) == NULL)
		g_test_fail_printf ("\"%s\" has no \"%s\"", fixture->error->message, message);
	g_clear_error (&fixture->error);
}

static void
put_legacy (Fixture *fixture)
{
	for (gsize i = 0; i < G_N_ELEMENTS (legacy); i++) {
		g_autofree char *path = g_strconcat (PARTS, legacy[i].name, ".sources", NULL);

		put (fixture, path, legacy[i].text);
		put (fixture, legacy[i].key, "key");
	}
}

static void
put_legacy_docker (Fixture *fixture)
{
	put (fixture, PARTS "docker.sources", LEGACY_DOCKER);
	put (fixture, KEYS "docker.gpg", "key");
}

static void
enable (Fixture *fixture, const char *const *names)
{
	g_auto(TsOutcome) outcome = { 0 };

	ts_enable (fixture->paths, names, FALSE, &outcome, &fixture->error);
	g_assert_no_error (fixture->error);
	g_clear_error (&fixture->error);
}

static void
disable (Fixture *fixture, const char *const *names)
{
	g_auto(TsOutcome) outcome = { 0 };

	ts_disable (fixture->paths, names, &outcome, &fixture->error);
	g_assert_no_error (fixture->error);
	g_clear_error (&fixture->error);
}

/* Changes one of the definitions, as a newer package does. The test gets a folder of definitions of its own. */
static void
change_definition (Fixture *fixture, const char *name, const char *from, const char *to)
{
	g_autofree char *folder = ts_paths_resolve (fixture->paths, fixture->paths->definitions);
	g_autofree char *path = g_strconcat (DEFINITIONS, name, NULL);
	g_autofree char *before = NULL;
	g_auto(GStrv) parts = NULL;
	g_autofree char *after = NULL;

	if (g_file_test (folder, G_FILE_TEST_IS_SYMLINK)) {
		const char *const copy[] = { "/usr/bin/cp", "-r", "--", g_getenv ("TS_DEFINITIONS"), folder, NULL };

		g_assert_cmpint (g_unlink (folder), ==, 0);
		run (copy);
	}

	before = get_text (fixture, path);
	parts = g_strsplit (before, from, 2);
	g_assert_cmpuint (g_strv_length (parts), ==, 2);
	after = g_strjoinv (to, parts);
	put (fixture, path, after);
}

/* Puts a script in the place of apt-get. Its $ROOT is the folder of the root. */
static void
replace_apt (Fixture *fixture, const char *script)
{
	g_autofree char *content = g_strdup_printf ("#!/bin/sh\nROOT='%s'\n%s\n", fixture->paths->root, script);

	put_mode (fixture, "/apt-get", content, 0755);
	g_free (fixture->paths->apt_get);
	fixture->paths->apt_get = ts_paths_resolve (fixture->paths, "/apt-get");
}

/* Every file in the folder, with what changes when it is written again, also with the same bytes. */
static void
describe_files (const char *folder, GPtrArray *lines)
{
	g_autoptr(GDir) dir = g_dir_open (folder, 0, NULL);
	const char *name;

	g_assert_nonnull (dir);
	while (dir != NULL && (name = g_dir_read_name (dir)) != NULL) {
		g_autofree char *path = g_build_filename (folder, name, NULL);
		struct stat status;

		g_assert_cmpint (lstat (path, &status), ==, 0);
		if (S_ISDIR (status.st_mode))
			describe_files (path, lines);
		else
			g_ptr_array_add (lines, g_strdup_printf ("%s %lu %ld.%09ld", path, (gulong) status.st_ino,
								 (long) status.st_ctim.tv_sec, status.st_ctim.tv_nsec));
	}
}

static char *
describe_root (Fixture *fixture)
{
	g_autoptr(GPtrArray) lines = g_ptr_array_new_with_free_func (g_free);

	describe_files (fixture->paths->root, lines);
	g_ptr_array_sort_values (lines, (GCompareFunc) strcmp);
	g_ptr_array_add (lines, NULL);

	return g_strjoinv ("\n", (char **) lines->pdata);
}

/* That another run finds nothing to do. */
static void
assert_settled (Fixture *fixture)
{
	g_autofree char *before = describe_root (fixture);
	g_autofree char *after = NULL;

	assert_refreshed (fixture);
	after = describe_root (fixture);
	g_assert_cmpstr (after, ==, before);
}

static void
set_up (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *definitions = g_getenv ("TS_DEFINITIONS");
	const char *const folders[] = { "/usr/share/tare", PARTS, "/var/lib/apt/lists/partial" };
	g_autofree char *folder = NULL;
	g_autofree char *link = NULL;
	g_autoptr(GError) error = NULL;

	g_assert_nonnull (definitions);
	folder = g_dir_make_tmp ("ts-root-XXXXXX", &error);
	g_assert_no_error (error);
	g_assert_cmpint (g_chmod (folder, 0755), ==, 0);
	fixture->paths = ts_paths_new (folder);

	for (gsize i = 0; i < G_N_ELEMENTS (folders); i++) {
		g_autofree char *path = ts_paths_resolve (fixture->paths, folders[i]);

		g_assert_cmpint (g_mkdir_with_parents (path, 0755), ==, 0);
	}
	link = ts_paths_resolve (fixture->paths, fixture->paths->definitions);
	g_assert_cmpint (symlink (definitions, link), ==, 0);

	/* It leaves a file when it is called. */
	put_mode (fixture, "/debconf", "#!/bin/sh\ncat > \"$0.called\"\n", 0755);
	g_free (fixture->paths->debconf);
	fixture->paths->debconf = ts_paths_resolve (fixture->paths, "/debconf");

	warnings = g_string_new (NULL);
	g_set_printerr_handler (keep_warning);
}

static void
tear_down (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *const argv[] = { "/usr/bin/rm", "-r", "--", fixture->paths->root, NULL };

	g_set_printerr_handler (NULL);
	g_string_free (warnings, TRUE);
	g_clear_error (&fixture->error);
	run (argv);
	ts_paths_free (fixture->paths);
}

/* A computer that the installers set up, with one source turned off since. */
static void
test_legacy (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	g_autofree char *nvidia = NULL;

	put_legacy (fixture);
	nvidia = g_strconcat (legacy[2].text, OFF_LINE, NULL);
	put (fixture, PARTS "nvidia.sources", nvidia);
	put (fixture, KEYS "unrelated.gpg", "key");
	assert_apt_can_read (fixture);

	assert_refreshed (fixture);

	for (gsize i = 0; i < G_N_ELEMENTS (legacy); i++) {
		assert_replaced (fixture, legacy[i].name, !g_str_equal (legacy[i].name, "nvidia"));
		g_assert_false (exists (fixture, legacy[i].key));
	}
	assert_text (fixture, KEYS "unrelated.gpg", "key");
	assert_defined (fixture, PREFERENCES "docker.pref", "docker.pref");
	assert_defined (fixture, PREFERENCES "mozilla.pref", "mozilla.pref");
	assert_defined (fixture, PREFERENCES "nvidia.pref", "nvidia.pref");
	assert_defined (fixture, CATALOG "xml/packages.mozilla.org.xml", "mozilla.catalog/xml/packages.mozilla.org.xml");
	assert_defined (fixture, CATALOG NVIDIA_XML, "nvidia.catalog/" NVIDIA_XML);
	assert_defined (fixture, CATALOG NVIDIA_ICON, "nvidia.catalog/" NVIDIA_ICON);
	assert_text (fixture, CLAUDE_DEFAULT, CLAUDE_LINE);
	/* Its database is locked while dpkg runs. */
	g_assert_false (exists (fixture, "/debconf.called"));
	g_assert_cmpstr (warnings->str, ==, "");
	assert_apt_can_read (fixture);

	assert_settled (fixture);
	g_assert_cmpstr (warnings->str, ==, "");
}

/* A handle to watch folders with, or -1 when the system gives none, and the test is then skipped: a desktop can have
 * all that a user may have in use. */
static int
open_watch (void)
{
	int watch = inotify_init1 (IN_NONBLOCK | IN_CLOEXEC);
	int reason = errno;

	if (watch < 0) {
		g_autofree char *message = g_strdup_printf ("The system gives no inotify handle: %s%s", g_strerror (reason),
							    reason == EMFILE ? " (this user's limit of inotify "
									       "instances is reached)" : "");

		g_test_skip (message);
	}

	return watch;
}

/* Starts to note what is done to the files in a folder. */
static void
watch_folder (Fixture *fixture, int watch, const char *path)
{
	g_autofree char *full_path = ts_paths_resolve (fixture->paths, path);

	g_assert_cmpint (inotify_add_watch (watch, full_path, IN_CREATE | IN_MOVE | IN_MODIFY | IN_DELETE), >=, 0);
}

/* How often a file with this name was put there, changed or taken away since then, or since the last count. A file
 * that is written whole is put there once, under another name first. */
static guint
count_changes (int watch, const char *name)
{
	_Alignas (struct inotify_event) char events[16384];
	gssize length;
	guint count = 0;

	while ((length = read (watch, events, sizeof (events))) > 0) {
		for (const char *next = events; next < events + length;) {
			const struct inotify_event *event = (const struct inotify_event *) next;

			g_assert_cmpuint (event->mask & IN_Q_OVERFLOW, ==, 0);
			count += event->len > 0 && g_str_equal (event->name, name);
			next += sizeof (*event) + event->len;
		}
	}

	return count;
}

/* apt can run at any moment of the change, and the change can end at any. So a source that is off is written once,
 * as what it is at the end. */
static void
test_never_on (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	/* Before anything else, so that a test that is skipped has checked nothing. */
	int watch = open_watch ();

	if (watch < 0)
		return;

	/* As the installers wrote it. */
	put (fixture, PARTS "docker.sources", LEGACY_DOCKER OFF_LINE);
	put (fixture, KEYS "docker.gpg", "key");
	watch_folder (fixture, watch, PARTS);
	assert_refreshed (fixture);
	g_assert_cmpuint (count_changes (watch, "docker.sources"), ==, 1);
	assert_replaced (fixture, "docker", FALSE);

	/* For a newer definition. */
	change_definition (fixture, "docker.sources", "trixie", "forky");
	assert_refreshed (fixture);
	g_assert_cmpuint (count_changes (watch, "docker.sources"), ==, 1);
	assert_replaced (fixture, "docker", FALSE);

	/* When only what is beside it is out of date. */
	delete_file (fixture, STATE "docker.sources");
	assert_refreshed (fixture);
	g_assert_cmpuint (count_changes (watch, "docker.sources"), ==, 0);
	assert_replaced (fixture, "docker", FALSE);
	g_assert_cmpint (close (watch), ==, 0);
}

/* Turned off with this program, which keeps what the file was. */
static void
test_turned_off (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	put_legacy_docker (fixture);
	disable (fixture, NAMES ("docker"));
	g_assert_true (exists (fixture, OFF "docker.sources.before"));

	assert_refreshed (fixture);
	assert_replaced (fixture, "docker", FALSE);
	g_assert_false (exists (fixture, KEYS "docker.gpg"));
	g_assert_false (exists (fixture, OFF "docker.sources.before"));
	g_assert_false (exists (fixture, OFF "docker.sources.after"));

	enable (fixture, NAMES ("docker"));
	assert_replaced (fixture, "docker", TRUE);

	/* What is kept of one that is up to date stays. */
	disable (fixture, NAMES ("docker"));
	assert_settled (fixture);
	g_assert_true (exists (fixture, OFF "docker.sources.before"));
}

static void
test_changed (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *const texts[] = {
		LEGACY_DOCKER_WITH ("forky"),
		LEGACY_DOCKER "Trusted: yes\n",
		/* With a source of the person's beside it. */
		LEGACY_DOCKER "\nTypes: deb\nURIs: https://apt.example.com/\nSuites: stable\nComponents: main\n",
		"Nothing that can be read\n",
	};

	put (fixture, KEYS "docker.gpg", "key");
	for (gsize i = 0; i < G_N_ELEMENTS (texts); i++) {
		put (fixture, PARTS "docker.sources", texts[i]);
		assert_settled (fixture);
		assert_text (fixture, PARTS "docker.sources", texts[i]);
		assert_text (fixture, KEYS "docker.gpg", "key");
		g_assert_false (exists (fixture, STATE "docker.sources"));
		g_assert_false (exists (fixture, PREFERENCES "docker.pref"));
	}
}

static void
test_packagekit (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	put (fixture, PARTS "docker.sources", PACKAGEKIT_DOCKER);
	put (fixture, KEYS "docker.gpg", "key");

	assert_refreshed (fixture);
	assert_replaced (fixture, "docker", TRUE);
	g_assert_false (exists (fixture, KEYS "docker.gpg"));
}

static void
test_newer_definition (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	enable (fixture, NAMES ("docker", "github-cli", "nvidia"));
	disable (fixture, NAMES ("github-cli"));
	change_definition (fixture, "docker.sources", "trixie", "forky");
	change_definition (fixture, "github-cli.sources", "Suites: stable", "Suites: newer");

	assert_refreshed (fixture);
	assert_replaced (fixture, "docker", TRUE);
	assert_replaced (fixture, "github-cli", FALSE);
	g_assert_false (exists (fixture, OFF "github-cli.sources.before"));
	assert_replaced (fixture, "nvidia", TRUE);
	assert_apt_can_read (fixture);
	assert_settled (fixture);

	/* The setup, run again. */
	put_legacy_docker (fixture);
	assert_refreshed (fixture);
	assert_replaced (fixture, "docker", TRUE);
	g_assert_false (exists (fixture, KEYS "docker.gpg"));
	g_assert_cmpstr (warnings->str, ==, "");
}

/* A source that is neither its copy nor what the installers wrote. */
static void
test_changed_since (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	g_autofree char *copy = NULL;
	g_autofree char *changed = NULL;
	g_auto(GStrv) parts = NULL;

	enable (fixture, NAMES ("docker"));
	copy = get_text (fixture, STATE "docker.sources");
	parts = g_strsplit (copy, "Components: stable", 2);
	changed = g_strjoinv ("Components: stable test", parts);
	g_assert_cmpstr (changed, !=, copy);
	put (fixture, PARTS "docker.sources", changed);
	change_definition (fixture, "docker.sources", "trixie", "forky");

	assert_settled (fixture);
	assert_text (fixture, PARTS "docker.sources", changed);
	assert_text (fixture, STATE "docker.sources", copy);
}

/* The package was purged, which deletes the copies, and installed again. */
static void
test_no_copy (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	enable (fixture, NAMES ("docker"));
	delete_file (fixture, STATE "docker.sources");
	assert_refreshed (fixture);
	assert_replaced (fixture, "docker", TRUE);

	/* One that is not a source is as good as none. */
	put (fixture, STATE "docker.sources", "Nothing that can be read\n");
	assert_refreshed (fixture);
	assert_replaced (fixture, "docker", TRUE);

	/* Nothing tells whose this one is. */
	delete_file (fixture, STATE "docker.sources");
	change_definition (fixture, "docker.sources", "trixie", "forky");
	assert_settled (fixture);
	g_assert_false (exists (fixture, STATE "docker.sources"));
}

static void
test_not_added (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	assert_settled (fixture);

	put_legacy_docker (fixture);
	assert_refreshed (fixture);
	for (gsize i = 0; i < G_N_ELEMENTS (legacy); i++) {
		g_autofree char *path = g_strconcat (PARTS, legacy[i].name, ".sources", NULL);

		g_assert_cmpint (exists (fixture, path), ==, g_str_equal (legacy[i].name, "docker"));
	}
	g_assert_false (exists (fixture, CLAUDE_DEFAULT));
	g_assert_false (exists (fixture, CATALOG));
}

static void
assert_all_but_mozilla (Fixture *fixture)
{
	for (gsize i = 0; i < G_N_ELEMENTS (legacy); i++) {
		if (g_str_equal (legacy[i].name, "mozilla"))
			continue;
		assert_replaced (fixture, legacy[i].name, TRUE);
		g_assert_false (exists (fixture, legacy[i].key));
	}
	assert_text (fixture, PARTS "mozilla.sources", legacy[1].text);
	assert_text (fixture, KEYS "mozilla.gpg", "key");
	assert_text (fixture, PARTS "firefox.list", MOZILLA_LINE);
	g_assert_false (exists (fixture, STATE "mozilla.sources"));
	g_assert_false (exists (fixture, PREFERENCES "mozilla.pref"));
}

/* apt does not take one source with two keys. */
static void
test_other_file (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	put_legacy (fixture);
	put (fixture, PARTS "firefox.list", MOZILLA_LINE);
	assert_apt_can_read (fixture);

	assert_failed (fixture, TS_ERROR_EXISTS, PARTS "firefox.list");
	assert_all_but_mozilla (fixture);
	assert_apt_can_read (fixture);

	/* One that is off is no trouble, but still names the key file. */
	put (fixture, PARTS "firefox.list", "# " MOZILLA_LINE);
	assert_refreshed (fixture);
	assert_replaced (fixture, "mozilla", TRUE);
	assert_text (fixture, KEYS "mozilla.gpg", "key");
	assert_apt_can_read (fixture);
}

/* What apt says cannot tell then whether a change made it worse. */
static void
test_other_file_unreadable (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	put_legacy (fixture);
	put (fixture, PARTS "firefox.list", MOZILLA_LINE);
	put (fixture, PARTS "broken.list", "deb [\n");
	g_assert_false (ts_apt_can_read (fixture->paths, NULL));

	g_assert_false (ts_refresh (fixture->paths, &fixture->error));
	g_assert_error (fixture->error, TS_ERROR, TS_ERROR_EXISTS);
	assert_text (fixture, PARTS "mozilla.sources", legacy[1].text);
	assert_replaced (fixture, "docker", TRUE);
	/* The broken file can name any of the key files. */
	assert_text (fixture, KEYS "docker.gpg", "key");
	g_assert_nonnull (strstr (warnings->str, "apt cannot read"));

	delete_file (fixture, PARTS "broken.list");
	assert_apt_can_read (fixture);
}

/* apt takes a source without a key beside the same one with a key. */
static void
test_other_file_without_key (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	/* apt reads one before docker.sources, and the other after it. */
	const char *const paths[] = { PARTS "docker.list", PARTS "zdocker.list" };
	const char *const line = "deb [arch=amd64] https://download.docker.com/linux/debian trixie stable\n";

	for (gsize i = 0; i < G_N_ELEMENTS (paths); i++) {
		put_legacy_docker (fixture);
		put (fixture, paths[i], line);
		assert_apt_can_read (fixture);

		assert_refreshed (fixture);
		assert_replaced (fixture, "docker", TRUE);
		g_assert_false (exists (fixture, KEYS "docker.gpg"));
		assert_text (fixture, paths[i], line);
		assert_apt_can_read (fixture);
		delete_file (fixture, paths[i]);
	}
}

static void
test_shared_key (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	put_legacy_docker (fixture);
	put (fixture, PARTS "other.list", "deb [signed-by=" KEYS "docker.gpg] https://apt.example.com/ stable main\n");

	assert_refreshed (fixture);
	assert_replaced (fixture, "docker", TRUE);
	assert_text (fixture, KEYS "docker.gpg", "key");
}

static void
test_claude (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *const changed = LEGACY ("https://downloads.claude.ai/claude-desktop/apt/stable", "beta",
					    "Components: main\n", "downloads.claude.ai.asc");

	/* The package's own file is not Tare's. */
	put (fixture, PARTS "claude-desktop.list", CLAUDE_LIST);
	assert_settled (fixture);
	g_assert_false (exists (fixture, CLAUDE_DEFAULT));
	delete_file (fixture, PARTS "claude-desktop.list");

	put (fixture, PARTS "claude-desktop.sources", LEGACY_CLAUDE);
	assert_refreshed (fixture);
	assert_replaced (fixture, "claude-desktop", TRUE);
	assert_text (fixture, CLAUDE_DEFAULT, CLAUDE_LINE);
	assert_settled (fixture);

	/* Also for a source that is up to date, or a person's own. */
	put (fixture, CLAUDE_DEFAULT, "# Mine\n");
	assert_refreshed (fixture);
	assert_text (fixture, CLAUDE_DEFAULT, "# Mine\n" CLAUDE_LINE);
	delete_file (fixture, CLAUDE_DEFAULT);
	put (fixture, PARTS "claude-desktop.sources", changed);
	assert_refreshed (fixture);
	assert_text (fixture, PARTS "claude-desktop.sources", changed);
	assert_text (fixture, CLAUDE_DEFAULT, CLAUDE_LINE);

	/* What a person has set stays. */
	put (fixture, CLAUDE_DEFAULT, "CLAUDE_DESKTOP_ADD_REPO=\"true\"\n");
	assert_settled (fixture);
}

/* The files beside a source are brought up to date too, when the source itself did not change. */
static void
test_files_beside (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *const changed = "Package: *\nPin: origin download.docker.com\nPin-Priority: 1\n";
	const char *const xml = "xml/packages.mozilla.org.xml";
	g_autofree char *installed = g_strconcat (CATALOG, xml, NULL);
	g_autofree char *defined = g_strconcat ("mozilla.catalog/", xml, NULL);

	enable (fixture, NAMES ("docker", "mozilla"));
	change_definition (fixture, defined, "</components>", "<!-- newer --></components>");
	assert_refreshed (fixture);
	assert_defined (fixture, installed, defined);
	assert_replaced (fixture, "mozilla", TRUE);

	delete_file (fixture, PREFERENCES "mozilla.pref");
	assert_refreshed (fixture);
	assert_defined (fixture, PREFERENCES "mozilla.pref", "mozilla.pref");
	assert_replaced (fixture, "mozilla", TRUE);
	g_assert_cmpstr (warnings->str, ==, "");

	/* Priorities that a person changed are left, and named when the source is replaced. */
	put (fixture, PREFERENCES "docker.pref", changed);
	assert_settled (fixture);
	g_assert_cmpstr (warnings->str, ==, "");
	put_legacy_docker (fixture);
	assert_refreshed (fixture);
	assert_replaced (fixture, "docker", TRUE);
	assert_text (fixture, PREFERENCES "docker.pref", changed);
	g_assert_nonnull (strstr (warnings->str, PREFERENCES "docker.pref"));
}

/* A source that is the definition already keeps its file, and what a person wrote in it. */
static void
test_comment (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *const xml = "xml/packages.mozilla.org.xml";
	g_autofree char *installed = g_strconcat (CATALOG, xml, NULL);
	g_autofree char *defined = g_strconcat ("mozilla.catalog/", xml, NULL);
	g_autofree char *path = ts_paths_resolve (fixture->paths, PARTS "mozilla.sources");
	g_autofree char *text = NULL;
	g_autofree char *commented = NULL;
	g_autofree char *off = NULL;
	GStatBuf before;
	GStatBuf after;

	enable (fixture, NAMES ("mozilla"));
	text = get_text (fixture, PARTS "mozilla.sources");
	commented = g_strconcat ("# My browser\n", text, NULL);
	put (fixture, PARTS "mozilla.sources", commented);
	g_assert_cmpint (g_stat (path, &before), ==, 0);
	change_definition (fixture, defined, "</components>", "<!-- newer --></components>");

	assert_refreshed (fixture);
	assert_defined (fixture, installed, defined);
	assert_text (fixture, PARTS "mozilla.sources", commented);
	g_assert_cmpint (g_stat (path, &after), ==, 0);
	g_assert_cmpuint (after.st_ino, ==, before.st_ino);
	assert_settled (fixture);

	/* Nor is what was kept of it when it was turned off forgotten. */
	disable (fixture, NAMES ("mozilla"));
	off = get_text (fixture, PARTS "mozilla.sources");
	change_definition (fixture, defined, "<!-- newer -->", "<!-- newest -->");
	assert_refreshed (fixture);
	assert_defined (fixture, installed, defined);
	assert_text (fixture, PARTS "mozilla.sources", off);
	enable (fixture, NAMES ("mozilla"));
	assert_text (fixture, PARTS "mozilla.sources", commented);
}

static void
test_mode (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	g_autofree char *path = ts_paths_resolve (fixture->paths, PARTS "docker.sources");
	GStatBuf status;

	put_mode (fixture, PARTS "docker.sources", LEGACY_DOCKER, 0600);
	assert_refreshed (fixture);
	assert_replaced (fixture, "docker", TRUE);
	g_assert_cmpint (g_stat (path, &status), ==, 0);
	g_assert_cmpint (status.st_mode & 07777, ==, 0600);
}

static void
test_one_fails (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	put_legacy (fixture);
	change_definition (fixture, "nvidia.sources", "Types: deb", "Types: none");
	replace_apt (fixture, "if grep -q 'BEGIN PGP' \"$ROOT" PARTS "docker.sources\"; then\n"
		     "	echo 'E: No Docker today' >&2\n"
		     "	exit 100\n"
		     "fi");

	g_assert_false (ts_refresh (fixture->paths, &fixture->error));
	g_assert_nonnull (fixture->error);
	/* Both are named. */
	g_assert_nonnull (strstr (fixture->error->message, "docker: "));
	g_assert_nonnull (strstr (fixture->error->message, "No Docker today"));
	g_assert_nonnull (strstr (fixture->error->message, "nvidia: "));

	for (gsize i = 0; i < G_N_ELEMENTS (legacy); i++) {
		g_autofree char *path = g_strconcat (PARTS, legacy[i].name, ".sources", NULL);

		if (g_str_equal (legacy[i].name, "docker") || g_str_equal (legacy[i].name, "nvidia")) {
			assert_text (fixture, path, legacy[i].text);
			assert_text (fixture, legacy[i].key, "key");
		} else {
			assert_replaced (fixture, legacy[i].name, TRUE);
			g_assert_false (exists (fixture, legacy[i].key));
		}
	}
	g_assert_false (exists (fixture, STATE "docker.sources"));
	g_assert_false (exists (fixture, PREFERENCES "docker.pref"));
}

static void
add_test (const char *path, void (*test) (Fixture *, gconstpointer))
{
	g_test_add (path, Fixture, NULL, set_up, test, tear_down);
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
	/* So that a test that fails still deletes its root. */
	g_test_set_nonfatal_assertions ();

	add_test ("/refresh/legacy", test_legacy);
	add_test ("/refresh/never-on", test_never_on);
	add_test ("/refresh/turned-off", test_turned_off);
	add_test ("/refresh/changed", test_changed);
	add_test ("/refresh/packagekit", test_packagekit);
	add_test ("/refresh/newer-definition", test_newer_definition);
	add_test ("/refresh/changed-since", test_changed_since);
	add_test ("/refresh/no-copy", test_no_copy);
	add_test ("/refresh/not-added", test_not_added);
	add_test ("/refresh/other-file", test_other_file);
	add_test ("/refresh/other-file-unreadable", test_other_file_unreadable);
	add_test ("/refresh/other-file-without-key", test_other_file_without_key);
	add_test ("/refresh/shared-key", test_shared_key);
	add_test ("/refresh/claude", test_claude);
	add_test ("/refresh/files-beside", test_files_beside);
	add_test ("/refresh/comment", test_comment);
	add_test ("/refresh/mode", test_mode);
	add_test ("/refresh/one-fails", test_one_fails);

	result = g_test_run ();

	/* This fails when a test, or what it tests, left anything. */
	if (g_rmdir (folder) != 0)
		g_error ("%s has files left in it", folder);

	return result;
}

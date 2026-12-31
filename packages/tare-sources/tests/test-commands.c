/* SPDX-License-Identifier: MIT */

#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include <glib/gstdio.h>

#include "ts-apt.h"
#include "ts-check.h"
#include "ts-commands.h"
#include "ts-error.h"
#include "ts-test.h"

#define PARTS "/etc/apt/sources.list.d/"
#define PREFERENCES "/etc/apt/preferences.d/"
#define KEYS "/etc/apt/keyrings/"
#define STATE "/var/lib/tare-sources/"
#define OFF STATE "off/"
#define CATALOG "/usr/share/swcatalog/"
#define CLAUDE_DEFAULT "/etc/default/claude-desktop"

#define VSCODE_XML "xml/packages.microsoft.com.xml"
#define VSCODE_ICON "icons/packages.microsoft.com/128x128/com.microsoft.VSCode.png"

#define DEBCONF_LINE "code code/add-microsoft-repo boolean false\n"
#define CLAUDE_LINE "CLAUDE_DESKTOP_ADD_REPO=\"false\"\n"

#define NAMES(...) ((const char *[]) { __VA_ARGS__, NULL })

#define SOURCE(host) "Types: deb\nURIs: https://" host ".example.com/\nSuites: stable\nComponents: main\n"
#define SIGNED(host, key) SOURCE (host) "Signed-By: " key "\n"

/* As install.sh wrote it. */
#define LEGACY_DOCKER \
	"Types: deb\n" \
	"URIs: https://download.docker.com/linux/debian\n" \
	"Suites: trixie\n" \
	"Components: stable\n" \
	"Architectures: amd64\n" \
	"Signed-By: /etc/apt/keyrings/docker.gpg\n"

#define DOCKER_LINE \
	"deb [arch=amd64 signed-by=/usr/share/keyrings/other.gpg] " \
	"https://download.docker.com/linux/debian trixie stable\n"

/* As Claude's package writes it. */
#define CLAUDE_LIST \
	"### claude-desktop: this file is managed by the package\n" \
	"### Set CLAUDE_DESKTOP_ADD_REPO=\"true\"|\"false\" in /etc/default/claude-desktop\n" \
	"### to force this entry on or off; remove this file too when opting out.\n" \
	"deb [arch=amd64,arm64 signed-by=/usr/share/keyrings/claude-desktop-archive-keyring.asc] " \
	"https://downloads.claude.ai/claude-desktop/apt/stable stable main\n"

/* With a line that a person has off, and what turning all of it off makes of it. */
#define TESTING_LIST \
	"# My source\n" \
	"deb https://apt.example.com/debian stable main\n" \
	"\n" \
	"# deb https://apt.example.com/debian testing main\n"
#define TESTING_OFF \
	"# My source\n" \
	"# deb https://apt.example.com/debian stable main\n" \
	"\n" \
	"# deb https://apt.example.com/debian testing main\n"

typedef struct {
	TsPaths		*paths;
	TsOutcome	 outcome;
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

/* Puts a script in the place of a program. Its $ROOT is the folder of the root. */
static void
stand_in (Fixture *fixture, char **program, const char *name, const char *script)
{
	g_autofree char *content = g_strdup_printf ("#!/bin/sh\nROOT='%s'\n%s\n", fixture->paths->root, script);

	put_mode (fixture, name, content, 0755);
	g_free (*program);
	*program = ts_paths_resolve (fixture->paths, name);
}

static gboolean
exists (Fixture *fixture, const char *path)
{
	g_autofree char *full_path = ts_paths_resolve (fixture->paths, path);
	GStatBuf status;

	return g_lstat (full_path, &status) == 0;
}

static GBytes *
get_bytes (Fixture *fixture, const char *path)
{
	g_autofree char *full_path = ts_paths_resolve (fixture->paths, path);
	g_autoptr(GError) error = NULL;
	char *content = NULL;
	gsize length = 0;

	g_file_get_contents (full_path, &content, &length, &error);
	g_assert_no_error (error);

	return g_bytes_new_take (content, length);
}

static char *
get_text (Fixture *fixture, const char *path)
{
	g_autoptr(GBytes) bytes = get_bytes (fixture, path);
	gsize length;
	const char *text = g_bytes_get_data (bytes, &length);

	return g_strndup (text != NULL ? text : "", length);
}

static void
assert_text (Fixture *fixture, const char *path, const char *expected)
{
	g_autofree char *text = get_text (fixture, path);

	g_assert_cmpstr (text, ==, expected);
}

/* That a file is, byte for byte, one of the files in the folder of definitions. */
static void
assert_defined (Fixture *fixture, const char *path, const char *definition)
{
	g_autofree char *definition_path = g_build_filename (fixture->paths->definitions, definition, NULL);
	g_autoptr(GBytes) content = get_bytes (fixture, path);
	g_autoptr(GBytes) expected = get_bytes (fixture, definition_path);

	g_assert_cmpuint (g_bytes_get_size (expected), >, 0);
	g_assert_true (g_bytes_equal (content, expected));
}

/* The files whose names end so. */
static guint
count_files (Fixture *fixture, const char *path, const char *ending)
{
	g_autofree char *full_path = ts_paths_resolve (fixture->paths, path);
	g_autoptr(GDir) dir = g_dir_open (full_path, 0, NULL);
	const char *name;
	guint count = 0;

	while (dir != NULL && (name = g_dir_read_name (dir)) != NULL)
		count += g_str_has_suffix (name, ending);

	return count;
}

static void
assert_apt_can_read (Fixture *fixture)
{
	g_autofree char *reason = NULL;

	g_assert_true (ts_apt_can_read (fixture->paths, &reason));
	g_assert_cmpstr (reason, ==, NULL);
}

static void
clear_results (Fixture *fixture)
{
	ts_outcome_clear (&fixture->outcome);
	g_clear_error (&fixture->error);
}

/* That a command did what it was asked, with nothing worth saying. */
static void
assert_done (Fixture *fixture, gboolean result)
{
	g_assert_no_error (fixture->error);
	g_assert_true (result);
	g_assert_cmpstr (fixture->outcome.still_broken, ==, NULL);
	g_assert_cmpstr (fixture->outcome.update_failed, ==, NULL);
	clear_results (fixture);
}

static void
assert_refused (Fixture *fixture, gboolean result, TsError code, const char *message)
{
	g_assert_false (result);
	g_assert_error (fixture->error, TS_ERROR, (int) code);
	if (fixture->error != NULL && strstr (fixture->error->message, message) == NULL)
		g_test_fail_printf ("\"%s\" has no \"%s\"", fixture->error->message, message);
	g_assert_cmpstr (fixture->outcome.still_broken, ==, NULL);
	g_assert_cmpstr (fixture->outcome.update_failed, ==, NULL);
	clear_results (fixture);
}

static gboolean
enable (Fixture *fixture, const char *const *names)
{
	return ts_enable (fixture->paths, names, FALSE, &fixture->outcome, &fixture->error);
}

static gboolean
disable (Fixture *fixture, const char *const *names)
{
	return ts_disable (fixture->paths, names, &fixture->outcome, &fixture->error);
}

static gboolean
remove_source (Fixture *fixture, const char *name)
{
	return ts_remove (fixture->paths, name, &fixture->outcome, &fixture->error);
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
	/* As root, apt downloads as another user. */
	g_assert_cmpint (g_chmod (folder, 0755), ==, 0);
	fixture->paths = ts_paths_new (folder);

	for (gsize i = 0; i < G_N_ELEMENTS (folders); i++) {
		g_autofree char *path = ts_paths_resolve (fixture->paths, folders[i]);

		g_assert_cmpint (g_mkdir_with_parents (path, 0755), ==, 0);
	}
	link = ts_paths_resolve (fixture->paths, fixture->paths->definitions);
	g_assert_cmpint (symlink (definitions, link), ==, 0);
	stand_in (fixture, &fixture->paths->debconf, "/debconf", "cat >> \"$ROOT/answers\"");

	warnings = g_string_new (NULL);
	g_set_printerr_handler (keep_warning);
}

static void
tear_down (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *argv[] = { "/usr/bin/rm", "-r", "--", fixture->paths->root, NULL };
	g_autoptr(GError) error = NULL;
	int status;

	g_set_printerr_handler (NULL);
	g_string_free (warnings, TRUE);
	clear_results (fixture);
	g_spawn_sync (NULL, (char **) argv, NULL, G_SPAWN_DEFAULT, NULL, NULL, NULL, NULL, &status, &error);
	g_assert_no_error (error);
	g_assert_cmpint (status, ==, 0);
	ts_paths_free (fixture->paths);
}

static void
test_enable_new (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	assert_done (fixture, enable (fixture, NAMES ("docker")));

	assert_defined (fixture, PARTS "docker.sources", "docker.sources");
	assert_defined (fixture, PREFERENCES "docker.pref", "docker.pref");
	assert_defined (fixture, STATE "docker.sources", "docker.sources");
	g_assert_cmpuint (count_files (fixture, PARTS, ""), ==, 1);
	g_assert_false (exists (fixture, CATALOG));
	g_assert_false (exists (fixture, CLAUDE_DEFAULT));
	g_assert_false (exists (fixture, "/answers"));
	g_assert_cmpstr (warnings->str, ==, "");
	assert_apt_can_read (fixture);

	/* A second time it is on already. */
	assert_done (fixture, enable (fixture, NAMES ("docker")));
	assert_defined (fixture, PARTS "docker.sources", "docker.sources");
}

static void
test_enable_vscode (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	assert_done (fixture, enable (fixture, NAMES ("vscode")));

	assert_defined (fixture, PARTS "vscode.sources", "vscode.sources");
	assert_defined (fixture, STATE "vscode.sources", "vscode.sources");
	assert_defined (fixture, CATALOG VSCODE_XML, "vscode.catalog/" VSCODE_XML);
	assert_defined (fixture, CATALOG VSCODE_ICON, "vscode.catalog/" VSCODE_ICON);
	g_assert_false (exists (fixture, PREFERENCES "vscode.pref"));
	assert_text (fixture, "/answers", DEBCONF_LINE);

	/* Also when it is on already. */
	assert_done (fixture, enable (fixture, NAMES ("vscode")));
	assert_text (fixture, "/answers", DEBCONF_LINE DEBCONF_LINE);
	g_assert_cmpstr (warnings->str, ==, "");
}

/* All that Tare has, in one change. */
static void
test_enable_all (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	g_auto(GStrv) names = ts_definition_names (fixture->paths);

	g_assert_cmpuint (g_strv_length (names), ==, 6);
	assert_done (fixture, enable (fixture, (const char *const *) names));
	g_assert_cmpuint (count_files (fixture, PARTS, ".sources"), ==, 6);
	assert_apt_can_read (fixture);
}

static void
test_claude_default (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const struct {
		const char	*before;
		const char	*after;		/* NULL for one that is not touched */
	} cases[] = {
		{ "OTHER=1\n", "OTHER=1\n" CLAUDE_LINE },
		{ "OTHER=1", "OTHER=1\n" CLAUDE_LINE },
		{ "", CLAUDE_LINE },
		{ "# CLAUDE_DESKTOP_ADD_REPO=true\n", "# CLAUDE_DESKTOP_ADD_REPO=true\n" CLAUDE_LINE },
		{ "MY_CLAUDE_DESKTOP_ADD_REPO=true\n", "MY_CLAUDE_DESKTOP_ADD_REPO=true\n" CLAUDE_LINE },
		{ "exportCLAUDE_DESKTOP_ADD_REPO=true\n", "exportCLAUDE_DESKTOP_ADD_REPO=true\n" CLAUDE_LINE },
		{ "CLAUDE_DESKTOP_ADD_REPO=true\n", NULL },
		{ "OTHER=1\nexport CLAUDE_DESKTOP_ADD_REPO=true\nLAST=1\n", NULL },
		{ " \texport  CLAUDE_DESKTOP_ADD_REPO=", NULL },
	};

	/* It is made when it is missing, and then has the line only once. */
	assert_done (fixture, enable (fixture, NAMES ("claude-desktop")));
	assert_text (fixture, CLAUDE_DEFAULT, CLAUDE_LINE);
	assert_done (fixture, enable (fixture, NAMES ("claude-desktop")));
	assert_text (fixture, CLAUDE_DEFAULT, CLAUDE_LINE);

	for (gsize i = 0; i < G_N_ELEMENTS (cases); i++) {
		put (fixture, CLAUDE_DEFAULT, cases[i].before);
		assert_done (fixture, enable (fixture, NAMES ("claude-desktop")));
		assert_text (fixture, CLAUDE_DEFAULT, cases[i].after != NULL ? cases[i].after : cases[i].before);
	}
}

/* Claude's package writes its own file, alone or beside Tare's, which it does while Tare's is off. */
static void
test_second_copy (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	put (fixture, PARTS "claude-desktop.list", CLAUDE_LIST);
	assert_done (fixture, enable (fixture, NAMES ("claude-desktop")));
	g_assert_false (exists (fixture, PARTS "claude-desktop.list"));
	assert_defined (fixture, PARTS "claude-desktop.sources", "claude-desktop.sources");
	assert_defined (fixture, STATE "claude-desktop.sources", "claude-desktop.sources");
	assert_apt_can_read (fixture);

	assert_done (fixture, disable (fixture, NAMES ("claude-desktop")));
	put (fixture, PARTS "claude-desktop.list", CLAUDE_LIST);
	assert_done (fixture, enable (fixture, NAMES ("claude-desktop")));
	g_assert_false (exists (fixture, PARTS "claude-desktop.list"));
	assert_defined (fixture, PARTS "claude-desktop.sources", "claude-desktop.sources");
	assert_apt_can_read (fixture);

	/* Beside one that is on, with which apt can read nothing, and when the copy is named too. */
	put (fixture, PARTS "claude-desktop.list", CLAUDE_LIST);
	g_assert_false (ts_apt_can_read (fixture->paths, NULL));
	assert_done (fixture, enable (fixture, NAMES ("claude-desktop.list", "claude-desktop")));
	g_assert_false (exists (fixture, PARTS "claude-desktop.list"));
	assert_apt_can_read (fixture);
}

static void
test_second_copy_inside (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	/* Two of Tare's in one file, on and off, between lines of the user's. */
	put (fixture, PARTS "mine.list",
	     "deb https://one.example.com/ stable main\n"
	     DOCKER_LINE
	     "# deb [arch=amd64] https://packages.microsoft.com/repos/code/ stable main\n"
	     "deb https://two.example.com/ stable main\n");
	put (fixture, PARTS "other.sources", SOURCE ("other"));
	put (fixture, "/etc/apt/sources.list", DOCKER_LINE);

	assert_done (fixture, enable (fixture, NAMES ("docker", "vscode")));
	assert_text (fixture, PARTS "mine.list",
		     "deb https://one.example.com/ stable main\n"
		     "deb https://two.example.com/ stable main\n");
	assert_text (fixture, PARTS "other.sources", SOURCE ("other"));
	/* This one is never deleted. */
	assert_text (fixture, "/etc/apt/sources.list", "");
	assert_defined (fixture, PARTS "docker.sources", "docker.sources");
	assert_defined (fixture, PARTS "vscode.sources", "vscode.sources");
	assert_apt_can_read (fixture);
}

/* What was kept of a file that is off no longer fits it once a copy is taken out. */
static void
test_second_copy_off (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	put (fixture, PARTS "mine.list", "deb https://one.example.com/ stable main\n" DOCKER_LINE);
	assert_done (fixture, disable (fixture, NAMES ("mine")));
	g_assert_cmpuint (count_files (fixture, OFF, ""), ==, 2);

	assert_done (fixture, enable (fixture, NAMES ("docker")));
	assert_text (fixture, PARTS "mine.list", "# deb https://one.example.com/ stable main\n");
	g_assert_cmpuint (count_files (fixture, OFF, ""), ==, 0);

	assert_done (fixture, enable (fixture, NAMES ("mine")));
	assert_text (fixture, PARTS "mine.list", "deb https://one.example.com/ stable main\n");
	assert_apt_can_read (fixture);
}

/* What was kept of a file goes by its name, which another file in another folder can have. */
static void
test_second_copy_same_name (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	put (fixture, PARTS "sources.list", TESTING_LIST);
	assert_done (fixture, disable (fixture, NAMES ("sources")));
	g_assert_cmpuint (count_files (fixture, OFF, ""), ==, 2);

	put (fixture, "/etc/apt/sources.list", DOCKER_LINE);
	assert_done (fixture, enable (fixture, NAMES ("docker")));
	assert_text (fixture, "/etc/apt/sources.list", "");
	g_assert_cmpuint (count_files (fixture, OFF, ""), ==, 2);

	/* The line that was off before is off again. */
	delete_file (fixture, "/etc/apt/sources.list");
	assert_done (fixture, enable (fixture, NAMES ("sources")));
	assert_text (fixture, PARTS "sources.list", TESTING_LIST);
}

/* A copy with something of the user's in it stops the command, or stays when it is off. */
static void
test_copy_with_more (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
#define DOCKER "https://download.docker.com/linux/debian"
#define COPY(types, enabled, addresses, suites, components) \
	"Types: " types "\n" enabled "URIs: " addresses "\nSuites: " suites "\nComponents: " components "\n"
	const struct {
		const char	*on;
		const char	*off;
	} more[] = {
#define BOTH(types, addresses, suites, components) \
	{ COPY (types, "", addresses, suites, components), COPY (types, "Enabled: no\n", addresses, suites, components) }
		BOTH ("deb", DOCKER, "trixie bookworm", "stable"),
		BOTH ("deb", DOCKER, "trixie", "stable test"),
		BOTH ("deb", DOCKER " https://mirror.example.com/docker", "trixie", "stable"),
		BOTH ("deb deb-src", DOCKER, "trixie", "stable"),
	};

	for (gsize i = 0; i < G_N_ELEMENTS (more); i++) {
		put (fixture, PARTS "mine.sources", more[i].on);
		assert_refused (fixture, enable (fixture, NAMES ("vscode", "docker")), TS_ERROR_EXISTS, PARTS "mine.sources");
		assert_text (fixture, PARTS "mine.sources", more[i].on);
		g_assert_cmpuint (count_files (fixture, PARTS, ""), ==, 1);
		g_assert_false (exists (fixture, STATE));
		g_assert_false (exists (fixture, "/answers"));
	}

	for (gsize i = 0; i < G_N_ELEMENTS (more); i++) {
		put (fixture, PARTS "mine.sources", more[i].off);
		assert_done (fixture, enable (fixture, NAMES ("docker")));
		assert_text (fixture, PARTS "mine.sources", more[i].off);
		assert_defined (fixture, PARTS "docker.sources", "docker.sources");
		g_assert_cmpstr (warnings->str, ==, "");
		assert_done (fixture, remove_source (fixture, "docker"));
	}

	/* Another key, architecture, title or way to write the address is no more, and what is off is passed over. */
	put (fixture, PARTS "mine.list",
	     "# deb " DOCKER " trixie stable test\n"
	     "deb [arch=arm64 signed-by=/other.gpg] HTTPS://Download.Docker.com/linux/debian/ trixie stable\n"
	     "deb https://one.example.com/ stable main\n");
	put (fixture, PARTS "mine.sources", "X-Tare-Name: Mine\n" COPY ("deb", "", DOCKER, "trixie", "stable"));
	assert_done (fixture, enable (fixture, NAMES ("docker")));
	assert_text (fixture, PARTS "mine.list",
		     "# deb " DOCKER " trixie stable test\n"
		     "deb https://one.example.com/ stable main\n");
	g_assert_false (exists (fixture, PARTS "mine.sources"));
	assert_apt_can_read (fixture);
#undef BOTH
#undef COPY
#undef DOCKER
}

/* A docker.list that holds more, with no docker.sources, is the user's own docker and no copy of one. */
static void
test_own_list_with_more (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *const own = "deb https://download.docker.com/linux/debian trixie stable test\n";

	put (fixture, PARTS "docker.list", own);
	assert_done (fixture, enable (fixture, NAMES ("docker")));
	assert_text (fixture, PARTS "docker.list", own);
	assert_done (fixture, disable (fixture, NAMES ("docker")));
	assert_done (fixture, enable (fixture, NAMES ("docker")));
	assert_text (fixture, PARTS "docker.list", own);
	g_assert_cmpuint (count_files (fixture, PARTS, ""), ==, 1);
}

/* What is off in Claude's own file does not make it the user's. */
static void
test_list_with_more_off (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *const off = "# deb-src https://downloads.claude.ai/claude-desktop/apt/stable stable main\n";
	g_autofree char *list = g_strconcat ("deb https://downloads.claude.ai/claude-desktop/apt/stable stable main\n", off, NULL);

	put (fixture, PARTS "claude-desktop.list", list);
	assert_done (fixture, enable (fixture, NAMES ("claude-desktop")));
	assert_text (fixture, PARTS "claude-desktop.list", off);
	assert_defined (fixture, PARTS "claude-desktop.sources", "claude-desktop.sources");
	assert_defined (fixture, STATE "claude-desktop.sources", "claude-desktop.sources");
	assert_apt_can_read (fixture);
}

/* What the store shows comes back with a source that is there. The copy in STATE is that of the source's file. */
static void
test_enable_catalog (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	assert_done (fixture, enable (fixture, NAMES ("vscode")));
	put (fixture, STATE "vscode.sources", "an older copy");
	assert_done (fixture, disable (fixture, NAMES ("vscode")));
	delete_file (fixture, CATALOG VSCODE_XML);

	assert_done (fixture, enable (fixture, NAMES ("vscode")));
	assert_defined (fixture, PARTS "vscode.sources", "vscode.sources");
	assert_defined (fixture, CATALOG VSCODE_XML, "vscode.catalog/" VSCODE_XML);
	assert_defined (fixture, CATALOG VSCODE_ICON, "vscode.catalog/" VSCODE_ICON);
	assert_text (fixture, STATE "vscode.sources", "an older copy");
}

/* Priorities that a person changed are not written over. What the store shows is Tare's own, and is. */
static void
test_enable_changed_files (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	put (fixture, PREFERENCES "docker.pref", "Package: *\nPin: origin download.docker.com\nPin-Priority: 1\n");
	put (fixture, CATALOG VSCODE_XML, "<mine/>\n");
	assert_done (fixture, enable (fixture, NAMES ("docker", "vscode")));

	assert_text (fixture, PREFERENCES "docker.pref",
		     "Package: *\nPin: origin download.docker.com\nPin-Priority: 1\n");
	assert_defined (fixture, CATALOG VSCODE_XML, "vscode.catalog/" VSCODE_XML);
	g_assert_cmpstr (warnings->str, ==, "tare-sources: " PREFERENCES "docker.pref was changed, so it stays\n");
	/* The rest is there all the same. */
	assert_defined (fixture, PARTS "docker.sources", "docker.sources");
	assert_defined (fixture, PARTS "vscode.sources", "vscode.sources");
	assert_defined (fixture, CATALOG VSCODE_ICON, "vscode.catalog/" VSCODE_ICON);

	/* The same bytes are no change. */
	g_string_truncate (warnings, 0);
	assert_done (fixture, enable (fixture, NAMES ("mozilla")));
	delete_file (fixture, PARTS "mozilla.sources");
	assert_done (fixture, enable (fixture, NAMES ("mozilla")));
	assert_defined (fixture, PREFERENCES "mozilla.pref", "mozilla.pref");
	g_assert_cmpstr (warnings->str, ==, "");
}

static void
assert_mode (Fixture *fixture, const char *path, guint expected)
{
	g_autofree char *full_path = ts_paths_resolve (fixture->paths, path);
	GStatBuf status = { 0 };

	g_assert_cmpint (g_lstat (full_path, &status), ==, 0);
	g_assert_cmpuint (status.st_mode & 07777, ==, expected);
}

/* A source with a password in its address. */
static void
test_private_file (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
#define SECRET "deb [signed-by=/one.gpg] https://user:secret@a.example.com/ stable main\n"
	put_mode (fixture, PARTS "secret.list", SECRET, 0600);

	assert_done (fixture, disable (fixture, NAMES ("secret")));
	assert_text (fixture, PARTS "secret.list", "# " SECRET);
	assert_mode (fixture, PARTS "secret.list", 0600);
	assert_mode (fixture, OFF "secret.list.before", 0600);
	assert_mode (fixture, OFF "secret.list.after", 0600);

	/* Undone, as another file has the same place with another key. */
	put (fixture, PARTS "other.list", "deb [signed-by=/two.gpg] https://user:secret@a.example.com/ stable main\n");
	assert_refused (fixture, enable (fixture, NAMES ("secret")), TS_ERROR_APT_UNREADABLE, "Signed-By");
	assert_text (fixture, PARTS "secret.list", "# " SECRET);
	assert_mode (fixture, PARTS "secret.list", 0600);
	assert_mode (fixture, OFF "secret.list.before", 0600);
	assert_mode (fixture, OFF "secret.list.after", 0600);
	assert_done (fixture, remove_source (fixture, "other"));

	assert_done (fixture, enable (fixture, NAMES ("secret")));
	assert_text (fixture, PARTS "secret.list", SECRET);
	assert_mode (fixture, PARTS "secret.list", 0600);

	/* Without what was kept. */
	put_mode (fixture, PARTS "secret.list", "# " SECRET, 0600);
	assert_done (fixture, enable (fixture, NAMES ("secret")));
	assert_text (fixture, PARTS "secret.list", SECRET);
	assert_mode (fixture, PARTS "secret.list", 0600);
#undef SECRET
}

/* A source with one of Tare's names that the user made into another. */
static void
test_enable_own_version (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *const place = "URIs: https://download.docker.com/linux/debian\nSuites: bookworm\nComponents: stable\n";
	g_autofree char *off = g_strconcat ("Types: deb\nEnabled: no\n", place, NULL);
	g_autofree char *on = g_strconcat ("Types: deb\n", place, NULL);

	put (fixture, PARTS "docker.sources", off);
	put (fixture, PARTS "mine.list", DOCKER_LINE);

	assert_done (fixture, enable (fixture, NAMES ("docker")));
	assert_text (fixture, PARTS "docker.sources", on);
	/* This is no copy of what docker.sources has. */
	assert_text (fixture, PARTS "mine.list", DOCKER_LINE);
	g_assert_false (exists (fixture, STATE "docker.sources"));
	g_assert_false (exists (fixture, PREFERENCES "docker.pref"));
}

static void
test_enable_in_place (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *const half = "deb https://a.example.com/ stable main\n# deb https://b.example.com/ stable main\n";

	put (fixture, PARTS "mine.sources",
	     "# Mine\nTypes: deb\nEnabled: no\nURIs: https://mine.example.com/\nSuites: stable\nComponents: main\n");
	put (fixture, PARTS "half.list", half);

	assert_done (fixture, enable (fixture, NAMES ("mine", "half", "mine")));
	assert_text (fixture, PARTS "mine.sources", "# Mine\n" SOURCE ("mine"));
	/* One that is on keeps what is off inside it. */
	assert_text (fixture, PARTS "half.list", half);
	g_assert_cmpuint (count_files (fixture, PARTS, ""), ==, 2);
}

static void
test_enable_empty (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	put (fixture, PARTS "docker.sources", "# Nothing\n");
	put (fixture, PARTS "nvidia.list", "# Nothing\n");
	assert_done (fixture, enable (fixture, NAMES ("docker", "nvidia")));
	assert_defined (fixture, PARTS "docker.sources", "docker.sources");
	assert_defined (fixture, PREFERENCES "docker.pref", "docker.pref");
	assert_defined (fixture, PARTS "nvidia.sources", "nvidia.sources");
	g_assert_false (exists (fixture, PARTS "nvidia.list"));

	put (fixture, PARTS "mine.sources", "# Nothing\n");
	assert_refused (fixture, enable (fixture, NAMES ("vscode", "mine")), TS_ERROR_INVALID, "mine.sources");
	put (fixture, PARTS "mine.list", "# deb-src https://mine.example.com/ stable main\n");
	assert_refused (fixture, enable (fixture, NAMES ("vscode", "mine.list")), TS_ERROR_INVALID, "mine.list");
	g_assert_false (exists (fixture, PARTS "vscode.sources"));
}

static void
test_unknown_name (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	put (fixture, PARTS "mine.sources", SOURCE ("mine"));

	assert_refused (fixture, enable (fixture, NAMES ("nothing")), TS_ERROR_UNKNOWN_NAME, "nothing");
	assert_refused (fixture, enable (fixture, NAMES ("vscode", "claude-desktop", "../mine")), TS_ERROR_UNKNOWN_NAME,
			"../mine");
	assert_refused (fixture, disable (fixture, NAMES ("mine", "nothing")), TS_ERROR_UNKNOWN_NAME, "nothing");
	assert_refused (fixture, remove_source (fixture, "nothing"), TS_ERROR_UNKNOWN_NAME, "nothing");
	/* One of Tare's that is not on this computer. */
	assert_refused (fixture, remove_source (fixture, "docker"), TS_ERROR_UNKNOWN_NAME, "docker");

	assert_text (fixture, PARTS "mine.sources", SOURCE ("mine"));
	g_assert_cmpuint (count_files (fixture, PARTS, ""), ==, 1);
	g_assert_false (exists (fixture, STATE));
	g_assert_false (exists (fixture, CLAUDE_DEFAULT));
	g_assert_false (exists (fixture, "/answers"));
}

/* Two files that the list gives one name. */
static void
test_name_twice (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *const main_list = "deb https://main.example.com/ stable main\n";
	const char *const other_list = "deb https://other.example.com/ stable main\n";

	put (fixture, "/etc/apt/sources.list", main_list);
	put (fixture, PARTS "sources.list", other_list);
	put (fixture, PARTS "sources.sources", SOURCE ("third"));

	assert_refused (fixture, enable (fixture, NAMES ("docker", "sources.list")), TS_ERROR_INVALID,
			"More than one source has the name “sources.list”");
	assert_refused (fixture, disable (fixture, NAMES ("sources", "sources.list")), TS_ERROR_INVALID,
			"More than one source has the name “sources.list”");
	assert_refused (fixture, remove_source (fixture, "sources.list"), TS_ERROR_INVALID,
			"More than one source has the name “sources.list”");

	assert_text (fixture, "/etc/apt/sources.list", main_list);
	assert_text (fixture, PARTS "sources.list", other_list);
	assert_text (fixture, PARTS "sources.sources", SOURCE ("third"));
	g_assert_cmpuint (count_files (fixture, PARTS, ""), ==, 2);
}

static void
test_unreadable (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	put (fixture, PARTS "broken.list", "this is not a source\n");
	put (fixture, PARTS "docker.sources", "nor is this\n");

	assert_refused (fixture, enable (fixture, NAMES ("vscode", "broken")), TS_ERROR_INVALID, "Delete");
	assert_refused (fixture, enable (fixture, NAMES ("docker")), TS_ERROR_INVALID, "docker.sources");
	assert_refused (fixture, disable (fixture, NAMES ("broken")), TS_ERROR_INVALID, "Delete");
	assert_text (fixture, PARTS "broken.list", "this is not a source\n");
	g_assert_false (exists (fixture, PARTS "vscode.sources"));

	/* apt could not read them before, so the change stays. */
	g_assert_true (remove_source (fixture, "broken"));
	g_assert_no_error (fixture->error);
	g_assert_nonnull (fixture->outcome.still_broken);
	clear_results (fixture);
	assert_done (fixture, remove_source (fixture, "docker"));
	g_assert_cmpuint (count_files (fixture, PARTS, ""), ==, 0);
}

/* A change that would stop apt from reading its sources is undone, and debconf is told nothing. */
static void
test_conflict (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *const two = "# deb [signed-by=/two.gpg] https://a.example.com/ stable main\n";

	put (fixture, PARTS "one.sources", SIGNED ("a", "/one.gpg"));
	put (fixture, PARTS "two.list", two);

	assert_refused (fixture, enable (fixture, NAMES ("vscode", "two")), TS_ERROR_APT_UNREADABLE, "Signed-By");
	assert_text (fixture, PARTS "two.list", two);
	g_assert_cmpuint (count_files (fixture, PARTS, ""), ==, 2);
	g_assert_false (exists (fixture, "/answers"));
}

/* Turning off and removing are undone too: here apt reads the sources before the change, and not after it. */
static void
test_undo (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *const script = "echo x >> \"$ROOT/runs\"; [ $(wc -l < \"$ROOT/runs\") -lt 2 ] ||"
				   " { echo 'E: no good' >&2; exit 100; }";
	g_autofree char *pref = get_text (fixture, "/usr/share/tare/sources/docker.pref");

	put (fixture, PARTS "docker.sources", LEGACY_DOCKER);
	put (fixture, PREFERENCES "docker.pref", pref);
	put (fixture, STATE "docker.sources", "a copy");
	put (fixture, KEYS "docker.gpg", "key");
	stand_in (fixture, &fixture->paths->apt_get, "/apt-get", script);

	assert_refused (fixture, disable (fixture, NAMES ("docker")), TS_ERROR_APT_UNREADABLE, "no good");
	assert_text (fixture, "/runs", "x\nx\n");
	assert_text (fixture, PARTS "docker.sources", LEGACY_DOCKER);
	g_assert_cmpuint (count_files (fixture, OFF, ""), ==, 0);

	delete_file (fixture, "/runs");
	assert_refused (fixture, remove_source (fixture, "docker"), TS_ERROR_APT_UNREADABLE, "no good");
	assert_text (fixture, "/runs", "x\nx\n");
	assert_text (fixture, PARTS "docker.sources", LEGACY_DOCKER);
	assert_text (fixture, PREFERENCES "docker.pref", pref);
	assert_text (fixture, STATE "docker.sources", "a copy");
	assert_text (fixture, KEYS "docker.gpg", "key");
}

static void
test_update (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	stand_in (fixture, &fixture->paths->apt_get, "/apt-get",
		  "case \"$*\" in *update*) echo x >> \"$ROOT/updates\";; esac");
	assert_done (fixture, enable (fixture, NAMES ("docker")));
	g_assert_false (exists (fixture, "/updates"));
	assert_done (fixture, ts_enable (fixture->paths, NAMES ("docker"), TRUE, &fixture->outcome, &fixture->error));
	assert_text (fixture, "/updates", "x\n");

	stand_in (fixture, &fixture->paths->apt_get, "/apt-get",
		  "case \"$*\" in *update*) echo 'E: no luck' >&2; exit 100;; esac");
	g_assert_true (ts_enable (fixture->paths, NAMES ("mozilla"), TRUE, &fixture->outcome, &fixture->error));
	g_assert_no_error (fixture->error);
	g_assert_cmpstr (fixture->outcome.update_failed, ==, "E: no luck");
	g_assert_cmpstr (fixture->outcome.still_broken, ==, NULL);
	assert_defined (fixture, PARTS "mozilla.sources", "mozilla.sources");
}

static void
test_debconf_fails (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	/* It does not even read its input. */
	stand_in (fixture, &fixture->paths->debconf, "/debconf", "exit 1");
	assert_done (fixture, enable (fixture, NAMES ("vscode")));
	g_assert_nonnull (strstr (warnings->str, "debconf"));
	assert_defined (fixture, PARTS "vscode.sources", "vscode.sources");

	g_string_truncate (warnings, 0);
	g_free (fixture->paths->debconf);
	fixture->paths->debconf = g_strdup ("/nonexistent/debconf-set-selections");
	assert_done (fixture, enable (fixture, NAMES ("vscode")));
	g_assert_nonnull (strstr (warnings->str, "debconf"));
}

static void
test_disable (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *const files[] = {
		PARTS "docker.sources", PARTS "vscode.sources", PARTS "debian.sources", PARTS "tare.sources",
	};
	const char *const main_list = "deb https://main.example.com/ stable main\n";

	put (fixture, PARTS "debian.sources", SOURCE ("deb"));
	put (fixture, PARTS "tare.sources", SOURCE ("tare"));
	put (fixture, "/etc/apt/sources.list", main_list);
	assert_done (fixture, enable (fixture, NAMES ("docker", "vscode")));

	assert_done (fixture, disable (fixture, NAMES ("docker", "debian", "tare", "vscode", "docker")));
	for (gsize i = 0; i < G_N_ELEMENTS (files); i++) {
		g_autofree char *text = get_text (fixture, files[i]);

		g_assert_nonnull (strstr (text, "\nEnabled: no\n"));
	}
	/* All that came with them stays. */
	assert_defined (fixture, PREFERENCES "docker.pref", "docker.pref");
	assert_defined (fixture, STATE "docker.sources", "docker.sources");
	assert_defined (fixture, CATALOG VSCODE_XML, "vscode.catalog/" VSCODE_XML);
	assert_defined (fixture, CATALOG VSCODE_ICON, "vscode.catalog/" VSCODE_ICON);

	/* One of Tare's that is not there is off already. */
	assert_done (fixture, disable (fixture, NAMES ("nvidia")));
	g_assert_false (exists (fixture, PARTS "nvidia.sources"));

	assert_done (fixture, enable (fixture, NAMES ("debian", "tare", "docker")));
	assert_text (fixture, PARTS "debian.sources", SOURCE ("deb"));
	assert_text (fixture, PARTS "tare.sources", SOURCE ("tare"));
	assert_defined (fixture, PARTS "docker.sources", "docker.sources");

	assert_refused (fixture, disable (fixture, NAMES ("docker", "sources.list")), TS_ERROR_PROTECTED, "sources.list");
	assert_refused (fixture, enable (fixture, NAMES ("nvidia", "sources.list")), TS_ERROR_PROTECTED, "sources.list");
	assert_text (fixture, "/etc/apt/sources.list", main_list);
	assert_defined (fixture, PARTS "docker.sources", "docker.sources");
	g_assert_false (exists (fixture, PARTS "nvidia.sources"));
}

static void
test_off_and_on (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	put (fixture, PARTS "mine.list", TESTING_LIST);
	assert_done (fixture, disable (fixture, NAMES ("mine")));
	assert_text (fixture, PARTS "mine.list", TESTING_OFF);
	assert_text (fixture, OFF "mine.list.before", TESTING_LIST);
	assert_text (fixture, OFF "mine.list.after", TESTING_OFF);

	/* A second time there is nothing to turn off, and nothing to forget. */
	assert_done (fixture, disable (fixture, NAMES ("mine")));
	assert_text (fixture, OFF "mine.list.before", TESTING_LIST);

	assert_done (fixture, enable (fixture, NAMES ("mine")));
	assert_text (fixture, PARTS "mine.list", TESTING_LIST);
	g_assert_cmpuint (count_files (fixture, OFF, ""), ==, 0);

	/* Turned off by hand. */
	put (fixture, PARTS "mine.list", TESTING_OFF);
	assert_done (fixture, enable (fixture, NAMES ("mine")));
	assert_text (fixture, PARTS "mine.list",
		     "# My source\n"
		     "deb https://apt.example.com/debian stable main\n"
		     "\n"
		     "deb https://apt.example.com/debian testing main\n");

	/* Changed after it was turned off. */
	put (fixture, PARTS "mine.list", TESTING_LIST);
	assert_done (fixture, disable (fixture, NAMES ("mine")));
	put (fixture, PARTS "mine.list", "# deb https://new.example.com/debian stable main\n");
	assert_done (fixture, enable (fixture, NAMES ("mine")));
	assert_text (fixture, PARTS "mine.list", "deb https://new.example.com/debian stable main\n");
	g_assert_cmpuint (count_files (fixture, OFF, ""), ==, 0);

	put (fixture, PARTS "mine.list", TESTING_LIST);
	assert_done (fixture, disable (fixture, NAMES ("mine")));
	g_assert_cmpuint (count_files (fixture, OFF, ""), ==, 2);
	assert_done (fixture, remove_source (fixture, "mine"));
	g_assert_false (exists (fixture, PARTS "mine.list"));
	g_assert_cmpuint (count_files (fixture, OFF, ""), ==, 0);
}

/* An entry as ts_check_strict() would give it, had it taken the address of a folder. */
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
	entry->title = g_strdup ("My maker");
	entry->enabled = TRUE;
	entry->signed_by = g_strndup (g_bytes_get_data (key, NULL), g_bytes_get_size (key));
	g_strchomp (entry->signed_by);

	return entry;
}

static gboolean
add_entry (Fixture *fixture, const char *name, const TsEntry *entry)
{
	return ts_add_entry (fixture->paths, name, entry, &fixture->outcome, &fixture->error);
}

/* That nothing is left of the trials is seen at the end of main(). */
static void
test_add (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	g_autoptr(TsTestMaker) maker = ts_test_maker_new ("Maker", NULL);
	g_autoptr(TsTestMaker) other = ts_test_maker_new ("Another", NULL);
	g_autoptr(GBytes) key = ts_test_maker_key (maker, TRUE);
	g_autoptr(GBytes) other_key = ts_test_maker_key (other, TRUE);
	g_autofree char *address = ts_test_maker_repository (maker, TRUE);
	g_autofree char *second_address = ts_test_maker_repository (maker, FALSE);
	g_autoptr(TsEntry) entry = NULL;
	g_autoptr(TsEntry) second = NULL;
	g_autoptr(TsEntry) wrong_key = NULL;
	g_autofree char *text = NULL;

	if (address == NULL || second_address == NULL) {
		g_test_skip ("apt-ftparchive is not installed");
		return;
	}
	entry = make_entry (address, key);
	second = make_entry (second_address, key);
	wrong_key = make_entry (second_address, other_key);
	text = ts_entry_to_text (entry);

	g_assert_true (add_entry (fixture, "my-maker", entry));
	g_assert_no_error (fixture->error);
	g_assert_cmpstr (fixture->outcome.still_broken, ==, NULL);
	g_assert_cmpstr (fixture->outcome.update_failed, ==, NULL);
	g_assert_true (fixture->outcome.describes_apps);
	clear_results (fixture);
	assert_text (fixture, PARTS "my-maker.sources", text);
	g_assert_cmpuint (count_files (fixture, PARTS, ""), ==, 1);
	g_assert_cmpuint (count_files (fixture, "/var/lib/apt/lists", "_InRelease"), ==, 1);

	/* The same address and suite, and then the same name. */
	assert_refused (fixture, add_entry (fixture, "again", entry), TS_ERROR_EXISTS, "My maker");
	assert_refused (fixture, add_entry (fixture, "my-maker", second), TS_ERROR_EXISTS, "My maker");
	assert_done (fixture, disable (fixture, NAMES ("my-maker")));
	assert_refused (fixture, add_entry (fixture, "again", entry), TS_ERROR_EXISTS, "My maker");
	/* The name of one that is not on this computer. */
	assert_refused (fixture, add_entry (fixture, "docker", second), TS_ERROR_EXISTS, "Docker");
	assert_refused (fixture, add_entry (fixture, "Not a name", second), TS_ERROR_INVALID, "name");
	assert_refused (fixture, add_entry (fixture, "tare", second), TS_ERROR_INVALID, "tare");

	assert_refused (fixture, add_entry (fixture, "wrong", wrong_key), TS_ERROR_DOWNLOAD, "Err:1 file:");
	g_assert_cmpuint (count_files (fixture, PARTS, ""), ==, 1);

	/* A failed update takes nothing back. */
	stand_in (fixture, &fixture->paths->apt_get, "/apt-get",
		  "case \"$*\" in *trial.sources*) ;; *update*) echo 'E: no luck' >&2; exit 100;; esac\n"
		  "exec /usr/bin/apt-get \"$@\"");
	g_assert_true (add_entry (fixture, "second", second));
	g_assert_no_error (fixture->error);
	g_assert_cmpstr (fixture->outcome.update_failed, ==, "E: no luck");
	g_assert_false (fixture->outcome.describes_apps);
	g_assert_true (exists (fixture, PARTS "second.sources"));
}

/* The strict check comes first: apt is not started for text that it refuses. */
static void
test_add_strict (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	g_autofree char *long_text = g_strnfill (TS_MAX_INPUT + 1, '#');
	g_autofree char *docker = get_text (fixture, "/usr/share/tare/sources/docker.sources");
	const struct {
		const char	*text;
		gssize		 length;
	} refused[] = {
		{ "Types: deb\nURIs: file:/tmp/x\nSuites: stable\nComponents: main\n", -1 },
		{ "Types: deb\0\n", 12 },
		{ long_text, -1 },
	};

	stand_in (fixture, &fixture->paths->apt_get, "/apt-get",
		  "touch \"$ROOT/started\"; echo 'E: no network' >&2; exit 100");

	for (gsize i = 0; i < G_N_ELEMENTS (refused); i++) {
		assert_refused (fixture, ts_add (fixture->paths, "mine", refused[i].text, refused[i].length,
						 &fixture->outcome, &fixture->error),
				TS_ERROR_INVALID, "");
		g_assert_false (exists (fixture, "/started"));
	}

	/* Good text goes on to the trial. */
	assert_refused (fixture, ts_add (fixture->paths, "mine", docker, -1, &fixture->outcome, &fixture->error),
			TS_ERROR_DOWNLOAD, "no network");
	g_assert_true (exists (fixture, "/started"));
	g_assert_cmpuint (count_files (fixture, PARTS, ""), ==, 0);
}

static void
test_remove_new (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	put (fixture, KEYS "unrelated.gpg", "key");
	assert_done (fixture, enable (fixture, NAMES ("docker", "vscode", "claude-desktop")));

	assert_done (fixture, remove_source (fixture, "docker"));
	g_assert_false (exists (fixture, PARTS "docker.sources"));
	g_assert_false (exists (fixture, PREFERENCES "docker.pref"));
	g_assert_false (exists (fixture, STATE "docker.sources"));

	assert_done (fixture, remove_source (fixture, "vscode"));
	g_assert_false (exists (fixture, PARTS "vscode.sources"));
	g_assert_false (exists (fixture, CATALOG VSCODE_XML));
	g_assert_false (exists (fixture, CATALOG VSCODE_ICON));
	g_assert_true (exists (fixture, CATALOG "xml/downloads.claude.ai.xml"));

	assert_done (fixture, remove_source (fixture, "claude-desktop"));
	g_assert_false (exists (fixture, CATALOG "xml/downloads.claude.ai.xml"));
	assert_text (fixture, CLAUDE_DEFAULT, CLAUDE_LINE);
	assert_text (fixture, "/answers", DEBCONF_LINE);

	/* No source named it. */
	assert_text (fixture, KEYS "unrelated.gpg", "key");
	g_assert_cmpuint (count_files (fixture, PARTS, ""), ==, 0);
	g_assert_cmpstr (warnings->str, ==, "");
}

static void
put_legacy_docker (Fixture *fixture)
{
	g_autofree char *pref = get_text (fixture, "/usr/share/tare/sources/docker.pref");

	put (fixture, PARTS "docker.sources", LEGACY_DOCKER);
	put (fixture, PREFERENCES "docker.pref", pref);
	put (fixture, STATE "docker.sources", "a copy");
	put (fixture, KEYS "docker.gpg", "key");
}

static void
test_remove_legacy (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *const changed = "Package: *\nPin: origin download.docker.com\nPin-Priority: 1\n";

	put_legacy_docker (fixture);
	assert_done (fixture, remove_source (fixture, "docker"));
	g_assert_false (exists (fixture, PARTS "docker.sources"));
	g_assert_false (exists (fixture, PREFERENCES "docker.pref"));
	g_assert_false (exists (fixture, STATE "docker.sources"));
	g_assert_false (exists (fixture, KEYS "docker.gpg"));
	g_assert_cmpstr (warnings->str, ==, "");

	put_legacy_docker (fixture);
	put (fixture, PREFERENCES "docker.pref", changed);
	assert_done (fixture, remove_source (fixture, "docker"));
	g_assert_false (exists (fixture, PARTS "docker.sources"));
	assert_text (fixture, PREFERENCES "docker.pref", changed);
	g_assert_nonnull (strstr (warnings->str, PREFERENCES "docker.pref"));
}

static void
test_remove_shared_key (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *const users[] = {
		"deb [signed-by=/etc/apt/keyrings/docker.gpg] https://a.example.com/ stable main\n",
		"# deb [signed-by=/etc/apt/keyrings/docker.gpg] https://a.example.com/ stable main\n",
		"deb https://b.example.com/ stable main\n"
		"deb [signed-by=/etc/apt//keyrings/./docker.gpg] https://a.example.com/ stable main\n",
		/* What it names cannot be known. */
		"this is not a source\n",
	};

	for (gsize i = 0; i < G_N_ELEMENTS (users); i++) {
		put_legacy_docker (fixture);
		put (fixture, PARTS "user.list", users[i]);
		g_assert_true (remove_source (fixture, "docker"));
		g_assert_no_error (fixture->error);
		clear_results (fixture);
		g_assert_false (exists (fixture, PARTS "docker.sources"));
		assert_text (fixture, KEYS "docker.gpg", "key");
	}

	/* One in which nothing is on is not in the list, but may be turned on by hand. */
	delete_file (fixture, PARTS "user.list");
	put_legacy_docker (fixture);
	put (fixture, "/etc/apt/sources.list",
	     "# deb [signed-by=/etc/apt/keyrings/docker.gpg] https://a.example.com/ stable main\n");
	assert_done (fixture, remove_source (fixture, "docker"));
	assert_text (fixture, KEYS "docker.gpg", "key");
	put (fixture, "/etc/apt/sources.list", "# Nothing\n");

	/* A file of the same name in another folder does not count. */
	put_legacy_docker (fixture);
	put (fixture, PARTS "user.list",
	     "deb [signed-by=/usr/share/keyrings/docker.gpg] https://a.example.com/ stable main\n");
	assert_done (fixture, remove_source (fixture, "docker"));
	g_assert_false (exists (fixture, KEYS "docker.gpg"));
}

static void
test_remove_other_keys (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *const files[] = {
		KEYS "mine.gpg",
		KEYS "sub/mine.gpg",
		"/etc/apt/keyrings-other/mine.gpg",
		"/etc/apt/mine.gpg",
		"/usr/share/keyrings/mine.gpg",
	};
	/* All but the first of those, and what is not a file directly in the folder. */
	const char *const named[] = {
		KEYS "sub/mine.gpg",
		"/etc/apt/keyrings-other/mine.gpg",
		"/etc/apt/mine.gpg",
		"/usr/share/keyrings/mine.gpg",
		KEYS "../mine.gpg",
		KEYS "..",
		KEYS ".",
		KEYS,
		KEYS "sub",
		KEYS "missing.gpg",
		"/etc/apt/keyrings",
		"etc/apt/keyrings/mine.gpg",
	};

	for (gsize i = 0; i < G_N_ELEMENTS (files); i++)
		put (fixture, files[i], "key");

	for (gsize i = 0; i < G_N_ELEMENTS (named); i++) {
		g_autofree char *line = g_strdup_printf ("# deb [signed-by=%s] https://a.example.com/ stable main\n",
							 named[i]);

		put (fixture, PARTS "mine.list", line);
		assert_done (fixture, remove_source (fixture, "mine"));
		g_assert_false (exists (fixture, PARTS "mine.list"));
		for (gsize j = 0; j < G_N_ELEMENTS (files); j++)
			assert_text (fixture, files[j], "key");
	}

	/* Every entry of the file counts, on or off. */
	put (fixture, KEYS "second.gpg", "key");
	put (fixture, PARTS "mine.list",
	     "deb [signed-by=/etc/apt/keyrings/mine.gpg] https://a.example.com/ stable main\n"
	     "# deb [signed-by=/etc/apt/keyrings/second.gpg] https://b.example.com/ stable main\n");
	assert_done (fixture, remove_source (fixture, "mine"));
	g_assert_false (exists (fixture, KEYS "mine.gpg"));
	g_assert_false (exists (fixture, KEYS "second.gpg"));
	g_assert_true (exists (fixture, KEYS "sub/mine.gpg"));
}

static void
test_remove_protected (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *const files[] = { PARTS "debian.sources", PARTS "tare.sources", "/etc/apt/sources.list" };
	const char *const names[] = { "debian", "tare", "sources.list" };

	put (fixture, files[0], SOURCE ("deb"));
	put (fixture, files[1], SOURCE ("tare"));
	put (fixture, files[2], "deb https://main.example.com/ stable main\n");

	for (gsize i = 0; i < G_N_ELEMENTS (names); i++) {
		assert_refused (fixture, remove_source (fixture, names[i]), TS_ERROR_PROTECTED, names[i]);
		g_assert_true (exists (fixture, files[i]));
	}
}

/* A file that only shares the name of one of Tare's is a source of its own. */
static void
test_remove_beside (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	assert_done (fixture, enable (fixture, NAMES ("docker")));
	put (fixture, PARTS "docker.list", "deb https://a.example.com/ stable main\n");

	assert_done (fixture, remove_source (fixture, "docker.list"));
	g_assert_false (exists (fixture, PARTS "docker.list"));
	assert_defined (fixture, PARTS "docker.sources", "docker.sources");
	assert_defined (fixture, PREFERENCES "docker.pref", "docker.pref");
	assert_defined (fixture, STATE "docker.sources", "docker.sources");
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

	add_test ("/commands/enable-new", test_enable_new);
	add_test ("/commands/enable-vscode", test_enable_vscode);
	add_test ("/commands/enable-all", test_enable_all);
	add_test ("/commands/claude-default", test_claude_default);
	add_test ("/commands/second-copy", test_second_copy);
	add_test ("/commands/second-copy-inside", test_second_copy_inside);
	add_test ("/commands/second-copy-off", test_second_copy_off);
	add_test ("/commands/second-copy-same-name", test_second_copy_same_name);
	add_test ("/commands/copy-with-more", test_copy_with_more);
	add_test ("/commands/own-list-with-more", test_own_list_with_more);
	add_test ("/commands/list-with-more-off", test_list_with_more_off);
	add_test ("/commands/enable-catalog", test_enable_catalog);
	add_test ("/commands/enable-changed-files", test_enable_changed_files);
	add_test ("/commands/private-file", test_private_file);
	add_test ("/commands/enable-own-version", test_enable_own_version);
	add_test ("/commands/enable-in-place", test_enable_in_place);
	add_test ("/commands/enable-empty", test_enable_empty);
	add_test ("/commands/unknown-name", test_unknown_name);
	add_test ("/commands/name-twice", test_name_twice);
	add_test ("/commands/unreadable", test_unreadable);
	add_test ("/commands/conflict", test_conflict);
	add_test ("/commands/undo", test_undo);
	add_test ("/commands/update", test_update);
	add_test ("/commands/debconf-fails", test_debconf_fails);
	add_test ("/commands/disable", test_disable);
	add_test ("/commands/off-and-on", test_off_and_on);
	add_test ("/commands/add", test_add);
	add_test ("/commands/add-strict", test_add_strict);
	add_test ("/commands/remove-new", test_remove_new);
	add_test ("/commands/remove-legacy", test_remove_legacy);
	add_test ("/commands/remove-shared-key", test_remove_shared_key);
	add_test ("/commands/remove-other-keys", test_remove_other_keys);
	add_test ("/commands/remove-protected", test_remove_protected);
	add_test ("/commands/remove-beside", test_remove_beside);

	result = g_test_run ();

	/* This fails when a test, or what it tests, left anything. */
	if (g_rmdir (folder) != 0)
		g_error ("%s has files left in it", folder);

	return result;
}

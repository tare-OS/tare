/* SPDX-License-Identifier: MIT */

#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include <glib/gstdio.h>

#include "ts-apt.h"
#include "ts-check.h"
#include "ts-error.h"
#include "ts-key.h"
#include "ts-system.h"

#define PARTS "/etc/apt/sources.list.d/"

/* What Tare predefines, in the order of the names, and the key files that its installers wrote.
 * The key file is NULL for a source that the installers never wrote, since it is newer than this package. */
static const struct {
	const char	*name;
	const char	*title;
	const char	*uri;
	const char	*host;
	const char	*suite;
	const char	*component;
	const char	*fingerprint;
	const char	*key_file;
} predefined[] = {
	{ "claude-desktop", "Claude", "https://downloads.claude.ai/claude-desktop/apt/stable", "downloads.claude.ai",
	  "stable", "main", "31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE", "/etc/apt/keyrings/downloads.claude.ai.asc" },
	{ "docker", "Docker", "https://download.docker.com/linux/debian", "download.docker.com",
	  "trixie", "stable", "9DC858229FC7DD38854AE2D88D81803C0EBFCD88", "/etc/apt/keyrings/docker.gpg" },
	{ "github-cli", "GitHub CLI", "https://cli.github.com/packages", "cli.github.com",
	  "stable", "main", "7F38BBB59D064DBCB3D84D725612B36462313325", "/etc/apt/keyrings/github-cli.gpg" },
	{ "mozilla", "Firefox", "https://packages.mozilla.org/apt", "packages.mozilla.org",
	  "mozilla", "main", "35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3", "/etc/apt/keyrings/mozilla.gpg" },
	{ "nvidia", "NVIDIA", "https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/",
	  "developer.download.nvidia.com", "/", NULL, "02182E60104FCDC26EAE1B8597A5D4CB8793F200",
	  "/etc/apt/keyrings/nvidia.gpg" },
	{ "vscode", "VS Code", "https://packages.microsoft.com/repos/code", "packages.microsoft.com",
	  "stable", "main", "BC528686B50D79E339D3721CEB3E94ADBE1229CF", "/etc/apt/keyrings/packages.microsoft.asc" },
};

#define CLAUDE_LIST \
	"deb [arch=amd64 signed-by=/usr/share/keyrings/claude.asc] " \
	"https://downloads.claude.ai/claude-desktop/apt/stable stable main\n"

#define SOURCE(uri) "Types: deb\nURIs: " uri "\nSuites: stable\nComponents: main\n"

typedef struct {
	TsPaths	*paths;
} Fixture;

/* What was written on standard error. */
static GString *warnings;

static void
keep_warning (const char *text)
{
	g_string_append (warnings, text);
}

static void
write_bytes (const TsPaths *paths, const char *path, const char *content, gssize length)
{
	g_autofree char *full_path = ts_paths_resolve (paths, path);
	g_autofree char *parent = NULL;
	g_autoptr(GError) error = NULL;

	g_assert_nonnull (full_path);
	parent = g_path_get_dirname (full_path);
	g_assert_cmpint (g_mkdir_with_parents (parent, 0755), ==, 0);
	g_file_set_contents (full_path, content, length, &error);
	g_assert_no_error (error);
}

static void
write_text (const TsPaths *paths, const char *path, const char *content)
{
	write_bytes (paths, path, content, -1);
}

static void
delete_file (const TsPaths *paths, const char *path)
{
	g_autofree char *full_path = ts_paths_resolve (paths, path);

	g_assert_nonnull (full_path);
	g_assert_cmpint (g_unlink (full_path), ==, 0);
}

/* A temporary root with nothing in it, not even Tare's definitions. */
static void
set_up_plain (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	g_autofree char *folder = NULL;
	g_autoptr(GError) error = NULL;

	folder = g_dir_make_tmp ("ts-root-XXXXXX", &error);
	g_assert_no_error (error);
	fixture->paths = ts_paths_new (folder);
	warnings = g_string_new (NULL);
	g_set_printerr_handler (keep_warning);
}

/* The same with Tare's definitions, as they are in the source tree. */
static void
set_up (Fixture *fixture, gconstpointer data)
{
	const char *definitions = g_getenv ("TS_DEFINITIONS");
	g_autofree char *link = NULL;
	g_autofree char *parent = NULL;

	g_assert_nonnull (definitions);
	set_up_plain (fixture, data);
	link = ts_paths_resolve (fixture->paths, fixture->paths->definitions);
	g_assert_nonnull (link);
	parent = g_path_get_dirname (link);
	g_assert_cmpint (g_mkdir_with_parents (parent, 0755), ==, 0);
	g_assert_cmpint (symlink (definitions, link), ==, 0);
}

static void
tear_down (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *argv[] = { "/usr/bin/rm", "-r", "--", fixture->paths->root, NULL };
	g_autoptr(GError) error = NULL;
	int status;

	g_set_printerr_handler (NULL);
	g_string_free (warnings, TRUE);
	g_spawn_sync (NULL, (char **) argv, NULL, G_SPAWN_DEFAULT, NULL, NULL, NULL, NULL, &status, &error);
	g_assert_no_error (error);
	g_assert_cmpint (status, ==, 0);
	ts_paths_free (fixture->paths);
}

/* A source as install.sh and debian-late.sh write it. NULL for one that they never wrote. */
static char *
legacy_text (guint i)
{
	if (predefined[i].key_file == NULL)
		return NULL;

	return g_strdup_printf ("Types: deb\nURIs: %s\nSuites: %s\n%s%s%sArchitectures: amd64\nSigned-By: %s\n",
				predefined[i].uri, predefined[i].suite,
				predefined[i].component != NULL ? "Components: " : "",
				predefined[i].component != NULL ? predefined[i].component : "",
				predefined[i].component != NULL ? "\n" : "",
				predefined[i].key_file);
}

/* How many sources the installers never wrote. */
static guint
count_new (void)
{
	guint count = 0;

	for (guint i = 0; i < G_N_ELEMENTS (predefined); i++)
		count += predefined[i].key_file == NULL ? 1 : 0;

	return count;
}

/* What a computer has that was installed before this package. */
static void
write_old_computer (const TsPaths *paths)
{
	write_text (paths, PARTS "debian.sources",
		    "Types: deb\nURIs: http://deb.debian.org/debian\nSuites: forky forky-updates\n"
		    "Components: main non-free-firmware\nSigned-By: /usr/share/keyrings/debian-archive-keyring.gpg\n\n"
		    "Types: deb\nURIs: http://security.debian.org/debian-security\nSuites: forky-security\n"
		    "Components: main non-free-firmware\nSigned-By: /usr/share/keyrings/debian-archive-keyring.gpg\n");
	write_text (paths, PARTS "tare.sources",
		    "Types: deb\nURIs: https://apt.tare.example\nSuites: forky\nComponents: main\nArchitectures: amd64\n"
		    "Signed-By: /usr/share/keyrings/tare-archive-keyring.gpg\nEnabled: yes\n");

	for (guint i = 0; i < G_N_ELEMENTS (predefined); i++) {
		g_autofree char *path = g_strconcat (PARTS, predefined[i].name, ".sources", NULL);
		g_autofree char *text = legacy_text (i);

		if (text != NULL)
			write_text (paths, path, text);
	}
}

static GPtrArray *
list (Fixture *fixture)
{
	g_autoptr(GError) error = NULL;
	GPtrArray *rows = ts_list (fixture->paths, &error);

	g_assert_no_error (error);
	g_assert_nonnull (rows);

	return rows;
}

static const TsRow *
row_at (GPtrArray *rows, guint i)
{
	g_assert_cmpuint (i, <, rows->len);

	return g_ptr_array_index (rows, i);
}

/* The only row with this name, or NULL. */
static const TsRow *
find_row (GPtrArray *rows, const char *name)
{
	const TsRow *found = NULL;

	for (guint i = 0; i < rows->len; i++) {
		const TsRow *row = g_ptr_array_index (rows, i);

		if (g_str_equal (row->name, name)) {
			g_assert_null (found);
			found = row;
		}
	}

	return found;
}

static guint
count_present (GPtrArray *rows)
{
	guint count = 0;

	for (guint i = 0; i < rows->len; i++)
		count += row_at (rows, i)->present ? 1 : 0;

	return count;
}

static void
assert_words (GStrv words, const char *expected)
{
	g_autofree char *joined = g_strjoinv (" ", words);

	g_assert_cmpstr (joined, ==, expected);
}

static void
test_definitions (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	g_auto(GStrv) names = ts_definition_names (fixture->paths);
	g_autofree char *reason = NULL;

	g_assert_cmpuint (g_strv_length (names), ==, G_N_ELEMENTS (predefined));

	for (guint i = 0; i < G_N_ELEMENTS (predefined); i++) {
		g_autofree char *system_path = g_strdup_printf ("/usr/share/tare/sources/%s.sources", predefined[i].name);
		g_autofree char *path = ts_paths_resolve (fixture->paths, system_path);
		g_autofree char *copy = g_strconcat (PARTS, predefined[i].name, ".sources", NULL);
		g_autofree char *text = NULL;
		g_autofree char *written = NULL;
		g_autofree char *armored = NULL;
		g_autoptr(TsEntry) entry = NULL;
		g_autoptr(TsEntry) given = NULL;
		g_autoptr(GBytes) key = NULL;
		g_autoptr(GPtrArray) keys = NULL;
		g_autoptr(GError) error = NULL;
		gsize length;

		g_test_message ("%s", predefined[i].name);
		g_assert_cmpstr (names[i], ==, predefined[i].name);

		g_file_get_contents (path, &text, &length, &error);
		g_assert_no_error (error);
		entry = ts_check_strict (text, (gssize) length, &error);
		g_assert_no_error (error);
		g_assert_cmpstr (entry->title, ==, predefined[i].title);
		assert_words (entry->types, "deb");
		assert_words (entry->uris, predefined[i].uri);
		assert_words (entry->suites, predefined[i].suite);
		assert_words (entry->components, predefined[i].component != NULL ? predefined[i].component : "");
		assert_words (entry->architectures, "amd64");

		key = g_bytes_new (entry->signed_by, strlen (entry->signed_by));
		keys = ts_key_read (key, &armored, &error);
		g_assert_no_error (error);
		g_assert_cmpuint (keys->len, ==, 1);
		g_assert_cmpstr (((TsKey *) g_ptr_array_index (keys, 0))->fingerprint, ==, predefined[i].fingerprint);
		/* That key and nothing beside it, such as one that has expired. */
		g_assert_cmpstr (g_strchomp (armored), ==, entry->signed_by);

		/* The files are in the form that the program writes. */
		written = ts_entry_to_text (entry);
		g_assert_cmpstr (text, ==, written);

		given = ts_definition_entry (fixture->paths, predefined[i].name, &error);
		g_assert_no_error (error);
		g_assert_true (ts_entry_same_fields (given, entry));

		write_text (fixture->paths, copy, text);
	}

	if (!ts_apt_can_read (fixture->paths, &reason))
		g_error ("apt cannot read the definitions: %s", reason);
}

static void
test_unknown_definition (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	/* The last two are files that are there. */
	const char *const names[] = { "", "firefox", "docker.sources", "docker.pref", "../sources/docker", "./docker" };

	for (guint i = 0; i < G_N_ELEMENTS (names); i++) {
		g_autoptr(GError) error = NULL;

		g_assert_null (ts_definition_entry (fixture->paths, names[i], &error));
		g_assert_error (error, TS_ERROR, TS_ERROR_UNKNOWN_NAME);
	}
}

static void
test_broken_definition (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	g_autoptr(GPtrArray) rows = NULL;
	g_autoptr(GError) error = NULL;

	write_text (fixture->paths, "/usr/share/tare/sources/half.sources", "Types: deb\n");
	write_text (fixture->paths, PARTS "other.sources", SOURCE ("https://apt.example.com/"));

	g_assert_null (ts_definition_entry (fixture->paths, "half", &error));
	g_assert_error (error, TS_ERROR, TS_ERROR_INVALID);
	g_assert_nonnull (strstr (error->message, "/usr/share/tare/sources/half.sources"));

	rows = list (fixture);
	g_assert_cmpuint (rows->len, ==, 1);
	g_assert_nonnull (find_row (rows, "other"));
	g_assert_nonnull (strstr (warnings->str, "/usr/share/tare/sources/half.sources"));
}

static void
test_legacy_entries (void)
{
	for (guint i = 0; i < G_N_ELEMENTS (predefined); i++) {
		g_autofree char *text = legacy_text (i);
		g_autoptr(TsFile) file = NULL;
		g_autoptr(GError) error = NULL;
		const TsEntry *entry = ts_legacy_entry (predefined[i].name);

		g_test_message ("%s", predefined[i].name);
		if (text == NULL) {
			g_assert_null (entry);
			continue;
		}

		file = ts_file_parse (TS_FORMAT_DEB822, text, &error);
		g_assert_no_error (error);
		g_assert_nonnull (entry);
		g_assert_true (ts_entry_same_fields (entry, g_ptr_array_index (file->entries, 0)));
		g_assert_true (entry->enabled);
		g_assert_true (ts_legacy_entry (predefined[i].name) == entry);
	}

	g_assert_null (ts_legacy_entry ("debian"));
	g_assert_null (ts_legacy_entry ("tare"));
	g_assert_null (ts_legacy_entry (""));
}

static void
test_old_computer (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const struct {
		const char	*title;
		const char	*name;
		const char	*address;
		gboolean	 is_ours;	/* one of the six */
	} expected[] = {
		{ "Claude", "claude-desktop", "downloads.claude.ai", TRUE },
		{ "Debian", "debian", "deb.debian.org", FALSE },
		{ "Docker", "docker", "download.docker.com", TRUE },
		{ "Firefox", "mozilla", "packages.mozilla.org", TRUE },
		{ "GitHub CLI", "github-cli", "cli.github.com", TRUE },
		{ "NVIDIA", "nvidia", "developer.download.nvidia.com", TRUE },
		{ "Tare", "tare", "apt.tare.example", FALSE },
		{ "VS Code", "vscode", "packages.microsoft.com", TRUE },
	};
	g_autoptr(GPtrArray) rows = NULL;

	write_old_computer (fixture->paths);
	rows = list (fixture);
	g_assert_cmpuint (rows->len, ==, G_N_ELEMENTS (expected) + count_new ());
	g_assert_cmpuint (count_present (rows), ==, G_N_ELEMENTS (expected));

	for (guint i = 0; i < G_N_ELEMENTS (expected); i++) {
		const TsRow *row = row_at (rows, i);
		g_autofree char *path = g_strconcat (PARTS, expected[i].name, ".sources", NULL);

		g_assert_cmpstr (row->title, ==, expected[i].title);
		g_assert_cmpstr (row->name, ==, expected[i].name);
		g_assert_cmpstr (row->address, ==, expected[i].address);
		g_assert_cmpstr (row->path, ==, path);
		g_assert_nonnull (row->file);
		g_assert_true (row->present);
		g_assert_true (row->enabled);
		g_assert_true (row->readable);
		g_assert_cmpint (row->predefined, ==, expected[i].is_ours);
		g_assert_true (row->can_switch);
		/* Debian's and Tare's own can be turned off and never deleted. */
		g_assert_cmpint (row->can_remove, ==, expected[i].is_ours);
	}

	g_assert_cmpstr (warnings->str, ==, "");
}

static void
test_absent (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	g_autoptr(GPtrArray) rows = NULL;
	const TsRow *row;
	guint claude;
	guint docker;

	write_old_computer (fixture->paths);
	delete_file (fixture->paths, PARTS "docker.sources");
	delete_file (fixture->paths, PARTS "claude-desktop.sources");
	/* Docker's address in a file with another name is a source of the user's. */
	write_text (fixture->paths, PARTS "my-docker.sources",
		    "Types: deb\nURIs: https://download.docker.com/linux/debian\nSuites: trixie\nComponents: stable\n");

	rows = list (fixture);
	g_assert_cmpuint (rows->len, ==, 9 + count_new ());
	g_assert_cmpuint (count_present (rows), ==, 7);

	/* After every one that is there. */
	g_assert_cmpstr (row_at (rows, 6)->title, ==, "VS Code");
	g_assert_true (g_ptr_array_find (rows, find_row (rows, "claude-desktop"), &claude));
	g_assert_true (g_ptr_array_find (rows, find_row (rows, "docker"), &docker));
	g_assert_cmpuint (claude, >=, 7);
	g_assert_cmpuint (docker, >, claude);
	g_assert_cmpstr (row_at (rows, claude)->title, ==, "Claude");
	row = row_at (rows, docker);
	g_assert_cmpstr (row->title, ==, "Docker");
	g_assert_cmpstr (row->name, ==, "docker");
	g_assert_cmpstr (row->address, ==, "download.docker.com");
	g_assert_cmpstr (row->path, ==, PARTS "docker.sources");
	g_assert_null (row->file);
	g_assert_false (row->present);
	g_assert_false (row->enabled);
	g_assert_true (row->readable);
	g_assert_true (row->predefined);
	g_assert_true (row->can_switch);
	g_assert_false (row->can_remove);

	row = find_row (rows, "my-docker");
	g_assert_cmpstr (row->title, ==, "download.docker.com");
	g_assert_true (row->present);
	g_assert_false (row->predefined);
	g_assert_true (row->can_switch);
	g_assert_true (row->can_remove);
}

static void
test_list_file (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	g_autoptr(GPtrArray) alone = NULL;
	g_autoptr(GPtrArray) both = NULL;
	const TsRow *row;

	write_text (fixture->paths, PARTS "claude-desktop.list", CLAUDE_LIST);
	alone = list (fixture);
	g_assert_cmpuint (count_present (alone), ==, 1);
	g_assert_cmpuint (alone->len, ==, G_N_ELEMENTS (predefined));
	row = find_row (alone, "claude-desktop");
	g_assert_cmpstr (row->title, ==, "Claude");
	g_assert_cmpstr (row->path, ==, PARTS "claude-desktop.list");
	g_assert_true (row->present);
	g_assert_true (row->predefined);
	g_assert_true (row->can_remove);

	write_text (fixture->paths, PARTS "claude-desktop.sources",
		    SOURCE ("https://downloads.claude.ai/claude-desktop/apt/stable"));
	both = list (fixture);
	g_assert_cmpuint (count_present (both), ==, 2);
	row = find_row (both, "claude-desktop");
	g_assert_cmpstr (row->path, ==, PARTS "claude-desktop.sources");
	g_assert_true (row->predefined);
	row = find_row (both, "claude-desktop.list");
	g_assert_cmpstr (row->path, ==, PARTS "claude-desktop.list");
	g_assert_cmpstr (row->title, ==, "downloads.claude.ai");
	g_assert_true (row->present);
	g_assert_false (row->predefined);
	g_assert_true (row->can_switch);
	g_assert_true (row->can_remove);
}

/* No two rows have the same name, whatever the files are called. */
static void
test_names (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	g_autoptr(GPtrArray) rows = NULL;

	write_text (fixture->paths, "/etc/apt/sources.list", "deb http://deb.debian.org/debian forky main\n");
	write_text (fixture->paths, PARTS "sources.list.sources", SOURCE ("https://a.example.com/"));
	write_text (fixture->paths, PARTS "x.sources", SOURCE ("https://b.example.com/"));
	write_text (fixture->paths, PARTS "x.list", "deb https://c.example.com/ stable main\n");
	write_text (fixture->paths, PARTS "x.list.sources", SOURCE ("https://d.example.com/"));
	write_text (fixture->paths, PARTS "y.1.list", "deb https://e.example.com/ stable main\n");

	rows = list (fixture);
	g_assert_cmpuint (rows->len, ==, 6);
	g_assert_cmpstr (find_row (rows, "sources.list")->path, ==, "/etc/apt/sources.list");
	g_assert_cmpstr (find_row (rows, "sources.list.sources")->path, ==, PARTS "sources.list.sources");
	g_assert_cmpstr (find_row (rows, "x")->path, ==, PARTS "x.sources");
	g_assert_cmpstr (find_row (rows, "x.list")->path, ==, PARTS "x.list");
	g_assert_cmpstr (find_row (rows, "x.list.sources")->path, ==, PARTS "x.list.sources");
	g_assert_cmpstr (find_row (rows, "y.1")->path, ==, PARTS "y.1.list");
}

static void
test_sources_list (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	g_autoptr(GPtrArray) rows = NULL;
	g_autoptr(GPtrArray) broken = NULL;
	const TsRow *row;

	write_text (fixture->paths, "/etc/apt/sources.list", "deb http://deb.debian.org/debian forky main\n");
	rows = list (fixture);
	g_assert_cmpuint (rows->len, ==, 1);
	row = row_at (rows, 0);
	g_assert_cmpstr (row->name, ==, "sources.list");
	g_assert_cmpstr (row->title, ==, "Debian");
	g_assert_cmpstr (row->address, ==, "deb.debian.org");
	g_assert_cmpstr (row->path, ==, "/etc/apt/sources.list");
	g_assert_true (row->present);
	g_assert_true (row->enabled);
	g_assert_false (row->predefined);
	g_assert_false (row->can_switch);
	g_assert_false (row->can_remove);

	write_text (fixture->paths, "/etc/apt/sources.list", "deb nonsense\n");
	broken = list (fixture);
	g_assert_cmpuint (broken->len, ==, 1);
	row = row_at (broken, 0);
	g_assert_false (row->readable);
	g_assert_false (row->can_switch);
	g_assert_false (row->can_remove);
}

/* A sources.list in which nothing is on does nothing, and is not listed. */
static void
test_idle_sources_list (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const struct {
		const char	*text;
		guint		 n_rows;
	} cases[] = {
		{ "", 0 },
		{ "# See /etc/apt/sources.list.d/debian.sources\n", 0 },
		{ "# deb http://deb.debian.org/debian forky main\n#deb-src http://deb.debian.org/debian forky main\n", 0 },
		{ "# deb http://a.example.com/ forky main\ndeb http://deb.debian.org/debian forky main\n", 1 },
		/* apt reads this one too. */
		{ "deb-src http://deb.debian.org/debian forky main\n", 1 },
	};

	for (guint i = 0; i < G_N_ELEMENTS (cases); i++) {
		g_autoptr(GPtrArray) rows = NULL;

		g_test_message ("%s", cases[i].text);
		write_text (fixture->paths, "/etc/apt/sources.list", cases[i].text);
		rows = list (fixture);
		g_assert_cmpuint (rows->len, ==, cases[i].n_rows);
	}

	g_assert_cmpstr (warnings->str, ==, "");
}

/* The list has the files that apt reads, and no others. */
static void
test_other_files (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *const ignored[] = {
		"docker.sources.save", "x.list.dpkg-old", "x.sources~", "x y.sources", "x+y.list", ".x.sources", "x", "x.SOURCES",
	};
	const char *const read[] = { "a.sources", "b_1-2.x.list", "c:d.sources" };
	const char *const names[] = { "a", "b_1-2.x", "c:d" };
	g_autoptr(GPtrArray) rows = NULL;
	g_autofree char *folder = ts_paths_resolve (fixture->paths, PARTS "folder.sources");
	g_autofree char *link = ts_paths_resolve (fixture->paths, PARTS "link.sources");

	for (guint i = 0; i < G_N_ELEMENTS (ignored); i++) {
		g_autofree char *path = g_strconcat (PARTS, ignored[i], NULL);

		write_text (fixture->paths, path, SOURCE ("https://ignored.example.com/"));
	}
	for (guint i = 0; i < G_N_ELEMENTS (read); i++) {
		g_autofree char *path = g_strconcat (PARTS, read[i], NULL);

		write_text (fixture->paths, path,
			    g_str_has_suffix (path, ".list") ? "deb https://read.example.com/ stable main\n"
							     : SOURCE ("https://read.example.com/"));
	}
	g_assert_cmpint (g_mkdir (folder, 0755), ==, 0);
	g_assert_cmpint (symlink ("nowhere", link), ==, 0);

	rows = list (fixture);
	g_assert_cmpuint (rows->len, ==, G_N_ELEMENTS (read));
	for (guint i = 0; i < G_N_ELEMENTS (names); i++)
		g_assert_cmpstr (row_at (rows, i)->name, ==, names[i]);
	g_assert_cmpstr (warnings->str, ==, "");
}

static void
assert_unreadable (const TsRow *row, const char *name, const char *path, gboolean can_remove)
{
	g_assert_nonnull (row);
	g_assert_cmpstr (row->title, ==, name);
	g_assert_cmpstr (row->address, ==, "");
	g_assert_cmpstr (row->path, ==, path);
	g_assert_null (row->file);
	g_assert_false (row->readable);
	g_assert_true (row->present);
	g_assert_true (row->enabled);
	g_assert_false (row->can_switch);
	g_assert_cmpint (row->can_remove, ==, can_remove);
	g_assert_nonnull (strstr (warnings->str, path));
}

static void
test_unreadable (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	static const char nul[] = SOURCE ("https://nul.example.com/") "\0# more\n";
	g_autofree char *long_text = g_strnfill (TS_MAX_INPUT + 1, '#');
	g_autoptr(GPtrArray) rows = NULL;

	write_text (fixture->paths, PARTS "good.sources", SOURCE ("https://good.example.com/"));
	write_text (fixture->paths, PARTS "x.sources", "Types: deb\nnonsense\n");
	write_text (fixture->paths, PARTS "docker.sources", "nonsense\n");
	write_text (fixture->paths, PARTS "debian.sources", "nonsense\n");
	write_text (fixture->paths, PARTS "tare.list", "nonsense\n");
	write_bytes (fixture->paths, PARTS "nul.sources", nul, sizeof nul - 1);
	write_text (fixture->paths, PARTS "long.sources", long_text);

	rows = list (fixture);
	g_assert_cmpuint (count_present (rows), ==, 7);
	g_assert_true (find_row (rows, "good")->readable);
	assert_unreadable (find_row (rows, "x"), "x", PARTS "x.sources", TRUE);
	assert_unreadable (find_row (rows, "docker"), "docker", PARTS "docker.sources", TRUE);
	g_assert_true (find_row (rows, "docker")->predefined);
	assert_unreadable (find_row (rows, "debian"), "debian", PARTS "debian.sources", FALSE);
	assert_unreadable (find_row (rows, "tare"), "tare", PARTS "tare.list", FALSE);
	assert_unreadable (find_row (rows, "nul"), "nul", PARTS "nul.sources", TRUE);
	assert_unreadable (find_row (rows, "long"), "long", PARTS "long.sources", TRUE);

	/* The reason too. */
	g_assert_nonnull (strstr (warnings->str, "Line 2: "));
}

/* A file with a password in it may be closed to others. */
static void
test_no_permission (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	g_autofree char *path = ts_paths_resolve (fixture->paths, PARTS "closed.sources");
	g_autoptr(GPtrArray) rows = NULL;

	if (geteuid () == 0) {
		g_test_skip ("root can read every file");
		return;
	}

	write_text (fixture->paths, PARTS "closed.sources", SOURCE ("https://closed.example.com/"));
	g_assert_cmpint (g_chmod (path, 0), ==, 0);
	rows = list (fixture);
	g_assert_cmpuint (rows->len, ==, 1);
	assert_unreadable (row_at (rows, 0), "closed", PARTS "closed.sources", TRUE);
}

static void
test_titles (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const struct {
		const char	*file;
		const char	*text;
		const char	*title;
		const char	*address;
	} cases[] = {
		{ "own.sources", "X-Tare-Name: My Own\n" SOURCE ("https://own.example.com/apt"), "My Own", "own.example.com" },
		/* What the file says comes before what the definition says. */
		{ "docker.sources", "X-Tare-Name: Mine\n" SOURCE ("https://a.example.com/"), "Mine", "a.example.com" },
		{ "vscode.list", "deb https://b.example.com/ stable main\n", "VS Code", "b.example.com" },
		{ "host.list", "deb https://apt.example.com/debian stable main\n", "apt.example.com", "apt.example.com" },
		/* Never a password. */
		{ "user.sources", SOURCE ("https://me:se@cret@c.example.com:8443/apt/"), "c.example.com", "c.example.com" },
		{ "six.sources", SOURCE ("http://[::1]:3142/debian"), "::1", "::1" },
		{ "disc.list", "deb cdrom:[Debian GNU/Linux 14 _Forky_ - amd64 NETINST 20261230-10:20]/ forky main\n", "disc", "" },
		{ "folder.sources", SOURCE ("file:///srv/apt"), "folder", "" },
		{ "empty.sources", "# nothing\n", "empty", "" },
		{ "no-uri.sources", "Types: deb\nSuites: stable\n", "no-uri", "" },
		{ "latin.sources", "X-Tare-Name: caf\xe9\n" SOURCE ("https://d.example.com/"), "caf\xef\xbf\xbd", "d.example.com" },
	};
	g_autoptr(GPtrArray) rows = NULL;

	for (guint i = 0; i < G_N_ELEMENTS (cases); i++) {
		g_autofree char *path = g_strconcat (PARTS, cases[i].file, NULL);

		write_text (fixture->paths, path, cases[i].text);
	}

	rows = list (fixture);
	g_assert_cmpuint (count_present (rows), ==, G_N_ELEMENTS (cases));
	for (guint i = 0; i < G_N_ELEMENTS (cases); i++) {
		g_autofree char *name = g_strndup (cases[i].file, strrchr (cases[i].file, '.') - cases[i].file);
		const TsRow *row = find_row (rows, name);

		g_test_message ("%s", cases[i].file);
		g_assert_nonnull (row);
		g_assert_cmpstr (row->title, ==, cases[i].title);
		g_assert_cmpstr (row->address, ==, cases[i].address);
	}
}

/* A file is on when at least one of its sources of type deb is. */
static void
test_enabled (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const struct {
		const char	*name;
		const char	*text;
		gboolean	 enabled;
	} cases[] = {
		{ "all", "deb https://a.example.com/ stable main\ndeb-src https://a.example.com/ stable main\n", TRUE },
		{ "first-off", "# deb https://b.example.com/ stable main\ndeb https://b.example.com/ testing main\n", TRUE },
		{ "off", "# deb https://c.example.com/ stable main\n", FALSE },
		{ "only-src", "# deb https://d.example.com/ stable main\ndeb-src https://d.example.com/ stable main\n", FALSE },
	};
	g_autoptr(GPtrArray) rows = NULL;

	for (guint i = 0; i < G_N_ELEMENTS (cases); i++) {
		g_autofree char *path = g_strconcat (PARTS, cases[i].name, ".list", NULL);

		write_text (fixture->paths, path, cases[i].text);
	}

	rows = list (fixture);
	g_assert_cmpuint (rows->len, ==, G_N_ELEMENTS (cases));
	for (guint i = 0; i < G_N_ELEMENTS (cases); i++) {
		g_test_message ("%s", cases[i].name);
		g_assert_cmpint (find_row (rows, cases[i].name)->enabled, ==, cases[i].enabled);
		g_assert_true (find_row (rows, cases[i].name)->present);
	}
}

static void
test_order (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	const char *const files[] = { "1.sources", "2.sources", "3.sources", "4.sources" };
	const char *const titles[] = { "beta", "Alpha", "BETA", "alpha 2" };
	const char *const expected[] = { "2", "4", "1", "3" };
	g_autoptr(GPtrArray) rows = NULL;

	for (guint i = 0; i < G_N_ELEMENTS (files); i++) {
		g_autofree char *path = g_strconcat (PARTS, files[i], NULL);
		g_autofree char *text = g_strdup_printf ("X-Tare-Name: %s\n" SOURCE ("https://a.example.com/"), titles[i]);

		write_text (fixture->paths, path, text);
	}

	rows = list (fixture);
	g_assert_cmpuint (rows->len, ==, G_N_ELEMENTS (files));
	for (guint i = 0; i < G_N_ELEMENTS (expected); i++)
		g_assert_cmpstr (row_at (rows, i)->name, ==, expected[i]);
}

/* Plain Debian has no definitions, and the folder of sources may not be there either. */
static void
test_nothing (Fixture *fixture, gconstpointer data G_GNUC_UNUSED)
{
	g_auto(GStrv) names = ts_definition_names (fixture->paths);
	g_autoptr(GPtrArray) rows = list (fixture);
	g_autoptr(GPtrArray) none = NULL;
	g_autoptr(GError) error = NULL;

	g_assert_nonnull (names);
	g_assert_cmpuint (g_strv_length (names), ==, 0);
	g_assert_cmpuint (rows->len, ==, 0);
	g_assert_cmpstr (warnings->str, ==, "");

	/* What cannot be looked at is a failure, and not an empty list. */
	write_text (fixture->paths, "/etc/apt/sources.list.d", "a file in its place");
	none = ts_list (fixture->paths, &error);
	g_assert_null (none);
	g_assert_error (error, TS_ERROR, TS_ERROR_FAILED);
}

int
main (int argc, char **argv)
{
	g_test_init (&argc, &argv, NULL);

#define ADD(path, set_up, test) g_test_add (path, Fixture, NULL, set_up, test, tear_down)
	ADD ("/list/definitions", set_up, test_definitions);
	ADD ("/list/unknown-definition", set_up, test_unknown_definition);
	ADD ("/list/broken-definition", set_up_plain, test_broken_definition);
	g_test_add_func ("/list/legacy-entries", test_legacy_entries);
	ADD ("/list/old-computer", set_up, test_old_computer);
	ADD ("/list/absent", set_up, test_absent);
	ADD ("/list/list-file", set_up, test_list_file);
	ADD ("/list/names", set_up_plain, test_names);
	ADD ("/list/sources-list", set_up_plain, test_sources_list);
	ADD ("/list/idle-sources-list", set_up_plain, test_idle_sources_list);
	ADD ("/list/other-files", set_up_plain, test_other_files);
	ADD ("/list/unreadable", set_up, test_unreadable);
	ADD ("/list/no-permission", set_up_plain, test_no_permission);
	ADD ("/list/titles", set_up, test_titles);
	ADD ("/list/enabled", set_up_plain, test_enabled);
	ADD ("/list/order", set_up_plain, test_order);
	ADD ("/list/nothing", set_up_plain, test_nothing);
#undef ADD

	return g_test_run ();
}

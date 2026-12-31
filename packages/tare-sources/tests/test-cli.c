/* SPDX-License-Identifier: MIT */

#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

#include <gio/gio.h>
#include <glib/gstdio.h>
#include <json-glib/json-glib.h>

#include "ts-test.h"

/* For the parts that the program itself only reaches as root. No test calls ts_main(). */
#define main ts_main
#include "../src/main.c"
#undef main

#define OWNER "Test Maker <t@example.com>"
#define DOCKER_NAME "download-docker-com"
#define DOCKER_LINE \
	"deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] " \
	"https://download.docker.com/linux/debian trixie stable\n"

#define ID "dev.tareos.sources."
#define POLKIT "org.freedesktop.policykit."

#define ARGUMENTS(...) ((const char *[]) { __VA_ARGS__, NULL })

typedef struct {
	int	 status;
	char	*output;
	char	*complaints;
} Result;

static void
result_clear (Result *result)
{
	g_free (result->output);
	g_free (result->complaints);
}

G_DEFINE_AUTO_CLEANUP_CLEAR_FUNC (Result, result_clear)

static char *
get_text (GBytes *bytes)
{
	gsize length;
	const char *data = g_bytes_get_data (bytes, &length);
	char *text = g_strndup (data != NULL ? data : "", length);

	g_assert_cmpuint (strlen (text), ==, length);

	return text;
}

/* Runs the built program. The input may be NULL, for none. */
static Result
run_bytes (GBytes *input, const char *const *arguments)
{
	g_autoptr(GPtrArray) argv = g_ptr_array_new ();
	g_autoptr(GSubprocessLauncher) launcher = NULL;
	g_autoptr(GSubprocess) process = NULL;
	g_autoptr(GBytes) nothing = g_bytes_new (NULL, 0);
	g_autoptr(GBytes) output = NULL;
	g_autoptr(GBytes) complaints = NULL;
	g_autoptr(GError) error = NULL;

	g_ptr_array_add (argv, (gpointer) g_getenv ("TS_PROGRAM"));
	g_assert_nonnull (argv->pdata[0]);
	for (gsize i = 0; arguments[i] != NULL; i++)
		g_ptr_array_add (argv, (gpointer) arguments[i]);
	g_ptr_array_add (argv, NULL);

	launcher = g_subprocess_launcher_new (G_SUBPROCESS_FLAGS_STDIN_PIPE | G_SUBPROCESS_FLAGS_STDOUT_PIPE |
					      G_SUBPROCESS_FLAGS_STDERR_PIPE);
	/* It must not use any of the caller's settings: with this one it could read no key. */
	g_subprocess_launcher_setenv (launcher, "TMPDIR", "/nonexistent", TRUE);
	process = g_subprocess_launcher_spawnv (launcher, (const char *const *) argv->pdata, &error);
	g_assert_no_error (error);
	g_subprocess_communicate (process, input != NULL ? input : nothing, NULL, &output, &complaints, &error);
	g_assert_no_error (error);
	g_assert_true (g_subprocess_get_if_exited (process));

	return (Result) { g_subprocess_get_exit_status (process), get_text (output), get_text (complaints) };
}

static Result
run_program (const char *input, const char *const *arguments)
{
	g_autoptr(GBytes) bytes = input != NULL ? g_bytes_new (input, strlen (input)) : NULL;

	return run_bytes (bytes, arguments);
}

/* The output must be one JSON value and nothing else. */
static JsonNode *
parse_output (const Result *result)
{
	g_autoptr(GError) error = NULL;
	JsonNode *root = json_from_string (result->output, &error);

	g_assert_no_error (error);
	g_assert_nonnull (root);

	return root;
}

static void
assert_one_line (const char *complaints)
{
	g_assert_true (g_str_has_prefix (complaints, "tare-sources: "));
	g_assert_true (strchr (complaints, '\n') == complaints + strlen (complaints) - 1);
}

static void
assert_failed (const Result *result, int status, const char *code)
{
	g_autoptr(JsonNode) root = parse_output (result);
	JsonObject *object = json_node_get_object (root);
	JsonObject *failure;

	g_assert_cmpuint (json_object_get_size (object), ==, 1);
	failure = json_object_get_object_member (object, "error");
	g_assert_cmpuint (json_object_get_size (failure), ==, 2);
	g_assert_cmpstr (json_object_get_string_member (failure, "code"), ==, code);
	g_assert_cmpstr (json_object_get_string_member (failure, "message"), !=, "");
	g_assert_cmpint (result->status, ==, status);
	assert_one_line (result->complaints);
}

static void
test_wrong_use (void)
{
	const char *const *const cases[] = {
		ARGUMENTS ("frobnicate"),
		ARGUMENTS ("Enable", "docker"),
		ARGUMENTS ("--json", "enable", "docker"),
		ARGUMENTS ("list", "docker"),
		ARGUMENTS ("list", "--frobnicate"),
		ARGUMENTS ("list", "--key", "x"),
		ARGUMENTS ("check", "docker"),
		ARGUMENTS ("check", "--title"),
		ARGUMENTS ("check", "--title", "\xff"),
		ARGUMENTS ("enable"),
		ARGUMENTS ("enable", "--all", "docker"),
		ARGUMENTS ("disable"),
		ARGUMENTS ("disable", "--all", "docker"),
		ARGUMENTS ("disable", "docker", "--no-update"),
		ARGUMENTS ("add"),
		ARGUMENTS ("add", "one", "two"),
		ARGUMENTS ("add", "one", "--title", "x"),
		ARGUMENTS ("remove"),
		ARGUMENTS ("remove", "one", "two"),
		ARGUMENTS ("remove", "--all"),
		ARGUMENTS ("refresh", "docker"),
		ARGUMENTS ("refresh", "--json"),
	};

	for (gsize i = 0; i < G_N_ELEMENTS (cases); i++) {
		g_auto(Result) result = run_program (NULL, cases[i]);

		if (g_strv_contains (cases[i], "--json")) {
			assert_failed (&result, 2, "usage");
			continue;
		}
		g_assert_cmpint (result.status, ==, 2);
		g_assert_cmpstr (result.output, ==, "");
		assert_one_line (result.complaints);
	}
}

/* Each command on a line of its own, as its error says it. */
static void
test_usage (void)
{
	g_auto(Result) help = run_program (NULL, ARGUMENTS ("--help"));
	g_auto(Result) none = run_program (NULL, (const char *[]) { NULL });
	const char *line = strstr (help.output, "\n");

	g_assert_cmpint (help.status, ==, 0);
	g_assert_cmpstr (help.complaints, ==, "");
	for (gsize i = 0; i < G_N_ELEMENTS (commands); i++) {
		g_autofree char *expected = g_strdup_printf ("\n  tare-sources %s\n", commands[i].usage);

		g_assert_nonnull (line);
		g_assert_true (g_str_has_prefix (line, expected));
		line = strchr (line + 1, '\n');
	}
	g_assert_cmpstr (line, ==, "\n");

	g_assert_cmpint (none.status, ==, 2);
	g_assert_cmpstr (none.output, ==, "");
	g_assert_cmpstr (none.complaints, ==, help.output);
}

/* What cannot be written is not said to be done. */
static void
test_full_output (void)
{
	const char *const *const cases[] = { ARGUMENTS ("list"), ARGUMENTS ("list", "--json"), ARGUMENTS ("--help") };

	for (gsize i = 0; i < G_N_ELEMENTS (cases); i++) {
		g_autoptr(GPtrArray) argv = g_ptr_array_new ();
		g_autoptr(GSubprocessLauncher) launcher = g_subprocess_launcher_new (G_SUBPROCESS_FLAGS_STDERR_SILENCE);
		g_autoptr(GSubprocess) process = NULL;
		g_autoptr(GError) error = NULL;

		g_ptr_array_add (argv, (gpointer) g_getenv ("TS_PROGRAM"));
		for (gsize j = 0; cases[i][j] != NULL; j++)
			g_ptr_array_add (argv, (gpointer) cases[i][j]);
		g_ptr_array_add (argv, NULL);
		g_subprocess_launcher_set_stdout_file_path (launcher, "/dev/full");
		process = g_subprocess_launcher_spawnv (launcher, (const char *const *) argv->pdata, &error);
		g_assert_no_error (error);
		g_subprocess_wait (process, NULL, &error);
		g_assert_no_error (error);
		g_assert_true (g_subprocess_get_if_exited (process));
		g_assert_cmpint (g_subprocess_get_exit_status (process), ==, 1);
	}
}

static gboolean
is_listed (const char *name)
{
	g_auto(Result) result = run_program (NULL, ARGUMENTS ("list", "--json"));
	g_autoptr(JsonNode) root = parse_output (&result);
	JsonArray *rows = json_node_get_array (root);

	for (guint i = 0; i < json_array_get_length (rows); i++) {
		if (g_str_equal (json_object_get_string_member (json_array_get_object_element (rows, i), "name"), name))
			return TRUE;
	}

	return FALSE;
}

static void
test_list (void)
{
	const char *const texts[] = { "name", "title", "address" };
	const char *const answers[] = { "present", "enabled", "predefined", "can_switch", "can_remove" };
	g_auto(Result) result = run_program (NULL, ARGUMENTS ("list", "--json"));
	g_auto(Result) plain = run_program (NULL, ARGUMENTS ("list"));
	g_autoptr(JsonNode) root = parse_output (&result);
	g_auto(GStrv) lines = g_strsplit (plain.output, "\n", -1);
	JsonArray *rows;

	g_assert_cmpint (result.status, ==, 0);
	g_assert_true (JSON_NODE_HOLDS_ARRAY (root));
	rows = json_node_get_array (root);

	for (guint i = 0; i < json_array_get_length (rows); i++) {
		JsonObject *row = json_array_get_object_element (rows, i);

		g_assert_cmpuint (json_object_get_size (row), ==, G_N_ELEMENTS (texts) + G_N_ELEMENTS (answers));
		for (gsize j = 0; j < G_N_ELEMENTS (texts); j++)
			g_assert_cmpint (json_node_get_value_type (json_object_get_member (row, texts[j])), ==, G_TYPE_STRING);
		for (gsize j = 0; j < G_N_ELEMENTS (answers); j++)
			g_assert_cmpint (json_node_get_value_type (json_object_get_member (row, answers[j])), ==, G_TYPE_BOOLEAN);
	}

	/* One line for each, and nothing after the last. */
	g_assert_cmpint (plain.status, ==, 0);
	g_assert_cmpuint (g_strv_length (lines), ==, json_array_get_length (rows) + 1);
}

/* A file with the content, in a new folder. */
static char *
write_key (GBytes *content)
{
	g_autoptr(GError) error = NULL;
	g_autofree char *folder = g_dir_make_tmp ("ts-XXXXXX", &error);
	char *path = g_build_filename (folder, "key", NULL);

	g_assert_no_error (error);
	g_file_set_contents (path, g_bytes_get_data (content, NULL), (gssize) g_bytes_get_size (content), &error);
	g_assert_no_error (error);

	return path;
}

static void
delete_key (const char *path)
{
	g_autofree char *folder = g_path_get_dirname (path);

	g_assert_cmpint (g_unlink (path), ==, 0);
	g_assert_cmpint (g_rmdir (folder), ==, 0);
}

/* What "check" said, without the warnings about source files of the computer that the test runs on. */
static char *
get_own_complaints (const Result *result)
{
	g_auto(GStrv) lines = g_strsplit (result->complaints, "\n", -1);
	GString *own = g_string_new (NULL);

	for (gsize i = 0; lines[i] != NULL; i++) {
		if (*lines[i] == '\0' ||
		    (g_str_has_prefix (lines[i], "tare-sources: /etc/apt/") && strstr (lines[i], " cannot be read: ") != NULL))
			continue;
		g_string_append_printf (own, "%s\n", lines[i]);
	}

	return g_string_free (own, FALSE);
}

/* That the program gave the source with one key, in the form that "add" takes. Gives that text. */
static char *
assert_checked (const Result *result)
{
	g_autoptr(JsonNode) root = parse_output (result);
	g_autofree char *complaints = get_own_complaints (result);
	JsonObject *object = json_node_get_object (root);
	const char *source;
	JsonArray *keys;
	JsonObject *key;
	g_autoptr(TsEntry) entry = NULL;
	g_autoptr(GError) error = NULL;

	g_assert_cmpint (result->status, ==, 0);
	g_assert_cmpstr (complaints, ==, "");
	g_assert_cmpuint (json_object_get_size (object), ==, 3);
	g_assert_true (g_str_has_prefix (json_object_get_string_member (object, "name"), DOCKER_NAME));

	source = json_object_get_string_member (object, "source");
	entry = ts_check_strict (source, -1, &error);
	g_assert_no_error (error);
	g_assert_cmpstr (entry->uris[0], ==, "https://download.docker.com/linux/debian");

	keys = json_object_get_array_member (object, "keys");
	g_assert_cmpuint (json_array_get_length (keys), ==, 1);
	key = json_array_get_object_element (keys, 0);
	g_assert_cmpuint (json_object_get_size (key), ==, 2);
	g_assert_cmpstr (json_object_get_string_member (key, "owner"), ==, OWNER);
	g_assert_cmpuint (strlen (json_object_get_string_member (key, "fingerprint")), ==, 40);

	return g_strdup (source);
}

static void
test_check (void)
{
	g_autoptr(TsTestMaker) maker = ts_test_maker_new (OWNER, NULL);
	g_autoptr(GBytes) armored = ts_test_maker_key (maker, TRUE);
	g_autoptr(GBytes) binary = ts_test_maker_key (maker, FALSE);
	g_autofree char *key = write_key (armored);
	g_autofree char *binary_key = write_key (binary);
	g_autofree char *source = NULL;
	g_autofree char *same_source = NULL;
	g_autofree char *again = NULL;
	g_autofree char *titled = NULL;

	{
		g_auto(Result) result = run_program (DOCKER_LINE, ARGUMENTS ("check", "--json", "--key", key));
		g_autoptr(JsonNode) root = parse_output (&result);
		g_autoptr(TsEntry) entry = NULL;

		source = assert_checked (&result);
		if (!is_listed (DOCKER_NAME))
			g_assert_cmpstr (json_object_get_string_member (json_node_get_object (root), "name"), ==, DOCKER_NAME);

		entry = ts_check_strict (source, -1, NULL);
		g_assert_cmpstr (entry->suites[0], ==, "trixie");
		g_assert_cmpstr (entry->components[0], ==, "stable");
		g_assert_cmpuint (g_strv_length (entry->architectures), ==, 1);
		g_assert_null (entry->title);
	}
	{
		/* Many makers publish the key in binary, which has NUL bytes in it. */
		g_auto(Result) result = run_program (DOCKER_LINE, ARGUMENTS ("check", "--json", "--key", binary_key));

		same_source = assert_checked (&result);
		g_assert_cmpstr (same_source, ==, source);
	}
	{
		/* The key that is in the text itself. */
		g_auto(Result) result = run_program (source, ARGUMENTS ("check", "--json"));

		again = assert_checked (&result);
		g_assert_cmpstr (again, ==, source);
	}
	{
		g_auto(Result) result = run_program ("https://download.docker.com/linux/debian",
						     ARGUMENTS ("check", "--json", "--key", key, "--title", "My ação",
								"--suite", "trixie", "--component", "stable",
								"--component", "test"));
		g_autoptr(TsEntry) entry = NULL;

		titled = assert_checked (&result);
		entry = ts_check_strict (titled, -1, NULL);
		g_assert_cmpstr (entry->title, ==, "My ação");
		g_assert_cmpstr (entry->suites[0], ==, "trixie");
		g_assert_cmpuint (g_strv_length (entry->components), ==, 2);
		g_assert_cmpstr (entry->components[1], ==, "test");
	}
	{
		g_auto(Result) result = run_program (DOCKER_LINE, ARGUMENTS ("check", "--key", key));
		g_autofree char *complaints = get_own_complaints (&result);

		g_assert_cmpint (result.status, ==, 0);
		g_assert_cmpstr (result.output, ==, source);
		assert_one_line (complaints);
		g_assert_nonnull (strstr (complaints, OWNER));
	}

	delete_key (key);
	delete_key (binary_key);
}

static void
test_check_refuses (void)
{
	const char *const address = "https://download.docker.com/linux/debian";
	g_autoptr(TsTestMaker) maker = ts_test_maker_new (OWNER, NULL);
	g_autoptr(GBytes) armored = ts_test_maker_key (maker, TRUE);
	g_autoptr(GBytes) text = g_bytes_new_static ("not a key\n", 10);
	g_autofree char *key = write_key (armored);
	g_autofree char *no_key = write_key (text);
	const struct {
		const char		*input;
		const char *const	*arguments;
		const char		*code;
	} cases[] = {
		{ DOCKER_LINE, ARGUMENTS ("check", "--json"), "no-key" },
		{ DOCKER_LINE, ARGUMENTS ("check", "--json", "--key", no_key), "bad-key" },
		{ DOCKER_LINE, ARGUMENTS ("check", "--json", "--key", "/nonexistent"), "failed" },
		{ DOCKER_LINE, ARGUMENTS ("check", "--json", "--key", key, "--title", "a\nTrusted: yes"), "invalid" },
		{ address, ARGUMENTS ("check", "--json", "--key", key), "no-suite" },
		{ address, ARGUMENTS ("check", "--json", "--key", key, "--suite", "a\nTrusted: yes", "--component", "b"), "invalid" },
		{ address, ARGUMENTS ("check", "--json", "--key", key, "--suite", "a", "--component", "b\nTrusted: yes"), "invalid" },
		{ "", ARGUMENTS ("check", "--json", "--key", key), "invalid" },
	};

	for (gsize i = 0; i < G_N_ELEMENTS (cases); i++) {
		g_auto(Result) result = run_program (cases[i].input, cases[i].arguments);

		assert_failed (&result, 1, cases[i].code);
	}

	{
		g_auto(Result) result = run_program (DOCKER_LINE, ARGUMENTS ("check"));

		g_assert_cmpint (result.status, ==, 1);
		g_assert_cmpstr (result.output, ==, "");
		assert_one_line (result.complaints);
	}

	{
		/* The message keeps its quotes, whatever the caller's language is. */
		g_auto(Result) result = run_program ("deb https://example.com/apt $(date) main\n", ARGUMENTS ("check"));

		g_assert_cmpint (result.status, ==, 1);
		assert_one_line (result.complaints);
		g_assert_nonnull (strstr (result.complaints, "“$(date)”"));
	}

	delete_key (key);
	delete_key (no_key);
}

/* The start, and then as many of the character as it takes. */
static GBytes *
fill (const char *start, char character, gsize length)
{
	char *data = g_malloc (length);

	memset (data, character, length);
	memcpy (data, start, strlen (start));

	return g_bytes_new_take (data, length);
}

static void
test_limits (void)
{
	const char with_nul[] = "deb https://example.com/apt stable main\0\n";
	g_autoptr(TsTestMaker) maker = ts_test_maker_new (OWNER, NULL);
	g_autoptr(GBytes) armored = ts_test_maker_key (maker, TRUE);
	g_autofree char *key = write_key (armored);
	g_autoptr(GBytes) most = fill (DOCKER_LINE, '\n', TS_MAX_INPUT);
	g_autoptr(GBytes) too_much = fill (DOCKER_LINE, '\n', TS_MAX_INPUT + 1);
	g_autoptr(GBytes) broken = g_bytes_new_static (with_nul, sizeof with_nul - 1);
	g_autofree char *armored_text = get_text (armored);
	g_autoptr(GBytes) long_key = fill (armored_text, '\n', TS_MAX_INPUT + 1);
	g_autofree char *long_key_path = write_key (long_key);
	const char *const *const check = ARGUMENTS ("check", "--json", "--key", key);
	g_autofree char *source = NULL;
	g_auto(Result) accepted = run_bytes (most, check);
	g_auto(Result) refused = run_bytes (too_much, check);
	g_auto(Result) nul = run_bytes (broken, check);
	g_auto(Result) refused_key = run_program (DOCKER_LINE, ARGUMENTS ("check", "--json", "--key", long_key_path));

	source = assert_checked (&accepted);
	assert_failed (&refused, 1, "invalid");
	assert_failed (&nul, 1, "invalid");
	assert_failed (&refused_key, 1, "bad-key");

	delete_key (key);
	delete_key (long_key_path);
}

static void
test_not_root (void)
{
	const char *const *const cases[] = {
		ARGUMENTS ("enable", "docker", "--json"),
		ARGUMENTS ("enable", "--all", "--no-update", "--json"),
		ARGUMENTS ("disable", "docker", "--json"),
		ARGUMENTS ("disable", "--all", "--json"),
		ARGUMENTS ("add", "example", "--json"),
		ARGUMENTS ("remove", "docker", "--json"),
	};

	/* It would change this computer. */
	if (geteuid () == 0) {
		g_test_skip ("this test runs as root");
		return;
	}

	for (gsize i = 0; i < G_N_ELEMENTS (cases); i++) {
		g_auto(Result) result = run_program (NULL, cases[i]);

		assert_failed (&result, 1, "not-root");
	}

	{
		g_auto(Result) result = run_program (NULL, ARGUMENTS ("refresh"));

		g_assert_cmpint (result.status, ==, 1);
		g_assert_cmpstr (result.output, ==, "");
		assert_one_line (result.complaints);
	}
}

static void
test_codes (void)
{
	const char *const codes[] = {
		"usage", "not-root", "unknown-name", "protected", "exists", "invalid", "no-suite", "no-key", "bad-key",
		"download", "apt-unreadable", "busy", "failed",
	};
	g_autoptr(GError) other = g_error_new_literal (G_FILE_ERROR, G_FILE_ERROR_ACCES, "x");

	g_assert_cmpuint (G_N_ELEMENTS (codes), ==, TS_ERROR_FAILED + 1);
	for (int code = 0; code <= TS_ERROR_FAILED; code++) {
		g_autoptr(GError) error = g_error_new_literal (TS_ERROR, code, "x");

		g_assert_cmpstr (ts_error_code (error), ==, codes[code]);
	}
	g_assert_cmpstr (ts_error_code (other), ==, "failed");
}

/* What a source file or apt says must not reach a terminal as it is. */
static void
test_to_printable (void)
{
	g_autofree char *escape = to_printable ("a\033[31mb\nc\td\177");
	g_autofree char *turned = to_printable ("a\342\200\256b\342\200\250c");
	g_autofree char *broken = to_printable ("a\xff" "b");
	g_autofree char *good = to_printable ("“Ação” 日本");

	g_assert_cmpstr (escape, ==, "a?[31mb?c?d?");
	g_assert_cmpstr (turned, ==, "a?b?c");
	g_assert_true (g_utf8_validate (broken, -1, NULL));
	g_assert_cmpstr (good, ==, "“Ação” 日本");
}

static void
test_lock (void)
{
	g_autoptr(GError) error = NULL;
	g_autofree char *root = g_dir_make_tmp ("ts-XXXXXX", &error);
	g_autoptr(TsPaths) paths = ts_paths_new (root);
	g_autofree char *path = g_build_filename (root, "var/lib/tare-sources/lock", NULL);
	const char *const folders[] = { "var/lib/tare-sources", "var/lib", "var", "" };
	struct stat info;
	int first, second;

	g_assert_no_error (error);

	/* The folder is not there yet. */
	first = take_lock (paths, 0, &error);
	g_assert_no_error (error);
	g_assert_cmpint (first, >=, 0);

	/* Whoever can open it can hold it, and so keep every command waiting. */
	g_assert_cmpint (g_stat (path, &info), ==, 0);
	g_assert_cmpint (info.st_mode & 0777, ==, 0600);

	second = take_lock (paths, 1, &error);
	g_assert_error (error, TS_ERROR, TS_ERROR_BUSY);
	g_assert_cmpint (second, ==, -1);
	g_clear_error (&error);

	close (first);
	second = take_lock (paths, 0, &error);
	g_assert_no_error (error);
	g_assert_cmpint (second, >=, 0);
	close (second);

	g_assert_cmpint (g_unlink (path), ==, 0);
	for (gsize i = 0; i < G_N_ELEMENTS (folders); i++) {
		g_autofree char *folder = g_build_filename (root, folders[i], NULL);

		g_assert_cmpint (g_rmdir (folder), ==, 0);
	}
}

/* What is read of the policy file: each action by its id, as a table of its default answers and annotations. */
typedef struct {
	GHashTable	*actions;
	GHashTable	*action;	/* the one that is being read */
	char		*key;		/* what the next text is */
} Policy;

static void
start_element (G_GNUC_UNUSED GMarkupParseContext *context, const char *element, const char **names, const char **values,
	       gpointer data, GError **error)
{
	Policy *policy = data;

	if (g_str_equal (element, "action")) {
		const char *id = NULL;

		if (!g_markup_collect_attributes (element, names, values, error, G_MARKUP_COLLECT_STRING, "id", &id,
						  G_MARKUP_COLLECT_INVALID))
			return;
		g_assert_false (g_hash_table_contains (policy->actions, id));
		policy->action = g_hash_table_new_full (g_str_hash, g_str_equal, g_free, g_free);
		g_hash_table_insert (policy->actions, g_strdup (id), policy->action);
	} else if (g_str_equal (element, "annotate")) {
		const char *key = NULL;

		if (g_markup_collect_attributes (element, names, values, error, G_MARKUP_COLLECT_STRING, "key", &key,
						 G_MARKUP_COLLECT_INVALID))
			policy->key = g_strdup (key);
	} else if (g_str_has_prefix (element, "allow_") || g_str_equal (element, "message")) {
		policy->key = g_strdup (element);
	}
}

static void
end_element (G_GNUC_UNUSED GMarkupParseContext *context, G_GNUC_UNUSED const char *element, gpointer data,
	     G_GNUC_UNUSED GError **error)
{
	g_clear_pointer (&((Policy *) data)->key, g_free);
}

static void
read_text (G_GNUC_UNUSED GMarkupParseContext *context, const char *text, gsize length, gpointer data,
	   G_GNUC_UNUSED GError **error)
{
	Policy *policy = data;

	if (policy->key == NULL)
		return;
	g_assert_nonnull (policy->action);
	g_assert_true (g_hash_table_insert (policy->action, g_steal_pointer (&policy->key), g_strndup (text, length)));
}

static void
test_policy (void)
{
	const GMarkupParser parser = { .start_element = start_element, .end_element = end_element, .text = read_text };
	const struct {
		const char	*name;
		const char	*active;
		const char	*implied[2];
		const char	*message;
	} expected[] = {
		{ "enable", "auth_admin_keep", { ID "disable", ID "remove" }, "turn on a software repository" },
		{ "disable", "auth_admin_keep", { ID "enable", ID "remove" }, "turn off a software repository" },
		{ "remove", "auth_admin_keep", { ID "enable", ID "disable" }, "remove a software repository" },
		{ "add", "auth_admin", { NULL, NULL }, "add a software repository from an address you gave" },
	};
	Policy policy = { g_hash_table_new_full (g_str_hash, g_str_equal, g_free, (GDestroyNotify) g_hash_table_unref), NULL, NULL };
	g_autoptr(GMarkupParseContext) context = g_markup_parse_context_new (&parser, 0, &policy, NULL);
	g_autofree char *text = NULL;
	gsize length;
	g_autoptr(GError) error = NULL;

	g_file_get_contents (g_getenv ("TS_POLICY"), &text, &length, &error);
	g_assert_no_error (error);
	g_markup_parse_context_parse (context, text, (gssize) length, &error);
	g_assert_no_error (error);
	g_markup_parse_context_end_parse (context, &error);
	g_assert_no_error (error);

	/* It would let a program with a window run as root. */
	g_assert_null (strstr (text, "allow_gui"));

	g_assert_cmpuint (g_hash_table_size (policy.actions), ==, G_N_ELEMENTS (expected));
	for (gsize i = 0; i < G_N_ELEMENTS (expected); i++) {
		g_autofree char *id = g_strconcat (ID, expected[i].name, NULL);
		g_autofree char *message = g_strconcat ("Authentication is required to ", expected[i].message, NULL);
		GHashTable *action = g_hash_table_lookup (policy.actions, id);
		const char *implied;

		g_assert_nonnull (action);
		g_assert_cmpstr (g_hash_table_lookup (action, "message"), ==, message);
		g_assert_cmpstr (g_hash_table_lookup (action, "allow_any"), ==, "auth_admin");
		g_assert_cmpstr (g_hash_table_lookup (action, "allow_inactive"), ==, "auth_admin");
		g_assert_cmpstr (g_hash_table_lookup (action, "allow_active"), ==, expected[i].active);
		g_assert_cmpstr (g_hash_table_lookup (action, POLKIT "exec.path"), ==, "/usr/bin/tare-sources");
		g_assert_cmpstr (g_hash_table_lookup (action, POLKIT "exec.argv1"), ==, expected[i].name);

		implied = g_hash_table_lookup (action, POLKIT "imply");
		if (expected[i].implied[0] == NULL) {
			g_assert_null (implied);
		} else {
			g_auto(GStrv) ids = NULL;

			g_assert_nonnull (implied);
			ids = g_strsplit (implied, " ", -1);
			g_assert_cmpuint (g_strv_length (ids), ==, 2);
			g_assert_true (g_strv_contains ((const char *const *) ids, expected[i].implied[0]));
			g_assert_true (g_strv_contains ((const char *const *) ids, expected[i].implied[1]));
		}
	}

	g_hash_table_unref (policy.actions);
}

int
main (int argc, char **argv)
{
	g_test_init (&argc, &argv, NULL);

	g_test_add_func ("/cli/wrong-use", test_wrong_use);
	g_test_add_func ("/cli/usage", test_usage);
	g_test_add_func ("/cli/full-output", test_full_output);
	g_test_add_func ("/cli/list", test_list);
	g_test_add_func ("/cli/check", test_check);
	g_test_add_func ("/cli/check-refuses", test_check_refuses);
	g_test_add_func ("/cli/limits", test_limits);
	g_test_add_func ("/cli/not-root", test_not_root);
	g_test_add_func ("/cli/codes", test_codes);
	g_test_add_func ("/cli/to-printable", test_to_printable);
	g_test_add_func ("/cli/lock", test_lock);
	g_test_add_func ("/cli/policy", test_policy);

	return g_test_run ();
}

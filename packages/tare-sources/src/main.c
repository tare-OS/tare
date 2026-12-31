/* SPDX-License-Identifier: MIT */

#include <errno.h>
#include <fcntl.h>
#include <locale.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

#include <gio/gio.h>
#include <json-glib/json-glib.h>

#include "ts-check.h"
#include "ts-commands.h"
#include "ts-error.h"
#include "ts-key.h"
#include "ts-run.h"
#include "ts-source.h"
#include "ts-system.h"

#define LOCK_SECONDS (5 * 60)
#define DPKG_SECONDS 10

enum {
	EXIT_DONE = 0,
	EXIT_FAILED = 1,
	EXIT_WRONG_USE = 2
};

/* What the command line and standard input say. There is one, as GOptionEntry needs its address. */
static struct {
	gboolean	 json;
	gboolean	 all;
	gboolean	 no_update;
	char		*key;
	char		*title;
	char		*suite;
	GStrv		 components;
	GStrv		 names;
	GBytes		*input;		/* ends in a NUL that is not in its size */
} request;

#define OPTION(name, type, field) { name, 0, 0, G_OPTION_ARG_##type, &request.field, NULL, NULL }
#define JSON OPTION ("json", NONE, json)
#define ALL OPTION ("all", NONE, all)
#define NAMES OPTION (G_OPTION_REMAINING, STRING_ARRAY, names)

static const GOptionEntry list_options[] = { JSON, G_OPTION_ENTRY_NULL };
static const GOptionEntry check_options[] = {
	JSON,
	OPTION ("key", FILENAME, key),
	OPTION ("title", STRING, title),
	OPTION ("suite", STRING, suite),
	OPTION ("component", STRING_ARRAY, components),
	G_OPTION_ENTRY_NULL
};
static const GOptionEntry enable_options[] = {
	JSON, ALL, OPTION ("no-update", NONE, no_update), NAMES, G_OPTION_ENTRY_NULL
};
static const GOptionEntry disable_options[] = { JSON, ALL, NAMES, G_OPTION_ENTRY_NULL };
static const GOptionEntry name_options[] = { JSON, NAMES, G_OPTION_ENTRY_NULL };
static const GOptionEntry no_options[] = { G_OPTION_ENTRY_NULL };

typedef struct {
	const char		*name;
	const char		*usage;		/* the whole command line, after the program */
	const GOptionEntry	*options;
	gboolean		 reads_input;
	gboolean		 changes;	/* needs root and the lock */
	gboolean		 (*run)		(const TsPaths *paths, GError **error);
} Command;

/* For a terminal: "?" for what cannot be shown, as anyone can write anything in a source file. */
static char *
to_printable (const char *text)
{
	g_autofree char *valid = g_utf8_make_valid (text, -1);
	GString *shown = g_string_new (NULL);

	for (const char *c = valid; *c != '\0'; c = g_utf8_next_char (c)) {
		gunichar character = g_utf8_get_char (c);
		GUnicodeType type = g_unichar_type (character);
		gboolean is_shown = g_unichar_isprint (character) &&
				    type != G_UNICODE_LINE_SEPARATOR && type != G_UNICODE_PARAGRAPH_SEPARATOR;

		g_string_append_unichar (shown, is_shown ? character : '?');
	}

	return g_string_free (shown, FALSE);
}

/* One line on standard error. The text can be several lines of apt's. */
static void
complain (const char *start, const char *text)
{
	g_autofree char *line = g_strdelimit (g_strstrip (g_strdup (text)), "\n", ' ');
	g_autofree char *shown = to_printable (line);

	g_printerr ("tare-sources: %s%s\n", start, shown);
}

static void
print_json (JsonBuilder *builder)
{
	g_autoptr(JsonNode) root = json_builder_get_root (builder);
	g_autofree char *text = json_to_string (root, FALSE);

	g_print ("%s\n", text);
}

static void
add_text (JsonBuilder *builder, const char *name, const char *text)
{
	g_autofree char *valid = text != NULL ? g_utf8_make_valid (text, -1) : NULL;

	json_builder_set_member_name (builder, name);
	if (valid != NULL)
		json_builder_add_string_value (builder, valid);
	else
		json_builder_add_null_value (builder);
}

static void
add_answer (JsonBuilder *builder, const char *name, gboolean answer)
{
	json_builder_set_member_name (builder, name);
	json_builder_add_boolean_value (builder, answer);
}

/* Gives the status to exit with. */
static int
report_failure (const GError *error, gboolean json)
{
	complain ("", error->message);

	if (json) {
		g_autoptr(JsonBuilder) builder = json_builder_new ();

		json_builder_begin_object (builder);
		json_builder_set_member_name (builder, "error");
		json_builder_begin_object (builder);
		add_text (builder, "code", ts_error_code (error));
		add_text (builder, "message", error->message);
		json_builder_end_object (builder);
		json_builder_end_object (builder);
		print_json (builder);
	}

	return g_error_matches (error, TS_ERROR, TS_ERROR_USAGE) ? EXIT_WRONG_USE : EXIT_FAILED;
}

/* The bytes, with a NUL after them that is not in their size. NULL for more than TS_MAX_INPUT. */
static GBytes *
read_all (int fd, const char *name, TsError too_long, GError **error)
{
	g_autofree char *data = g_malloc (TS_MAX_INPUT + 1);
	gsize length = 0;

	/* One byte more than is allowed, to see that there is more. */
	while (length <= TS_MAX_INPUT) {
		gssize count = read (fd, data + length, TS_MAX_INPUT + 1 - length);

		if (count < 0 && errno == EINTR)
			continue;
		if (count < 0) {
			g_set_error (error, TS_ERROR, TS_ERROR_FAILED, "%s could not be read: %s", name, g_strerror (errno));
			return NULL;
		}
		if (count == 0)
			break;
		length += (gsize) count;
	}

	if (length > TS_MAX_INPUT) {
		g_set_error (error, TS_ERROR, too_long, "%s is longer than 256 KiB", name);
		return NULL;
	}
	data[length] = '\0';

	return g_bytes_new_take (g_steal_pointer (&data), length);
}

static GBytes *
read_input (GError **error)
{
	g_autoptr(GBytes) input = read_all (STDIN_FILENO, "The text", TS_ERROR_INVALID, error);
	const char *text;
	gsize length;

	if (input == NULL)
		return NULL;

	text = g_bytes_get_data (input, &length);
	if (length > 0 && memchr (text, '\0', length) != NULL) {
		g_set_error_literal (error, TS_ERROR, TS_ERROR_INVALID, "This is not plain text.");
		return NULL;
	}

	return g_steal_pointer (&input);
}

/* Unlike the text, a key can have NUL bytes in it: many makers publish theirs in binary. */
static GBytes *
read_key_file (const char *path, GError **error)
{
	int fd = open (path, O_RDONLY | O_CLOEXEC);
	GBytes *bytes;

	if (fd < 0) {
		g_set_error (error, TS_ERROR, TS_ERROR_FAILED, "The key file could not be opened: %s", g_strerror (errno));
		return NULL;
	}
	bytes = read_all (fd, "The key file", TS_ERROR_BAD_KEY, error);
	close (fd);

	return bytes;
}

/* Waits until no other command is changing this computer's sources. The lock is held for as long as the file is
 * open, so until the program ends, however it does. -1 when it fails. */
static int
take_lock (const TsPaths *paths, guint seconds, GError **error)
{
	g_autofree char *folder = ts_paths_resolve (paths, paths->state);
	g_autofree char *path = g_build_filename (folder, "lock", NULL);
	gint64 end_time = g_get_monotonic_time () + seconds * G_TIME_SPAN_SECOND;
	int fd = -1;

	/* Only root can open the file: whoever can is able to hold the lock, and so to keep every command waiting. */
	if (g_mkdir_with_parents (folder, 0755) == 0)
		fd = open (path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0600);
	if (fd < 0) {
		g_set_error (error, TS_ERROR, TS_ERROR_FAILED, "%s could not be opened: %s", path, g_strerror (errno));
		return -1;
	}

	while (flock (fd, LOCK_EX | LOCK_NB) != 0) {
		if (errno != EWOULDBLOCK && errno != EINTR) {
			g_set_error (error, TS_ERROR, TS_ERROR_FAILED, "%s could not be locked: %s", path, g_strerror (errno));
			close (fd);
			return -1;
		}
		if (g_get_monotonic_time () >= end_time) {
			g_set_error_literal (error, TS_ERROR, TS_ERROR_BUSY,
					     "Another program is changing the sources: try again when it is done.");
			close (fd);
			return -1;
		}
		g_usleep (G_USEC_PER_SEC / 5);
	}

	return fd;
}

static gboolean
run_list (const TsPaths *paths, GError **error)
{
	g_autoptr(GPtrArray) rows = ts_list (paths, error);
	g_autoptr(JsonBuilder) builder = json_builder_new ();

	if (rows == NULL)
		return FALSE;

	json_builder_begin_array (builder);
	for (guint i = 0; i < rows->len; i++) {
		const TsRow *row = g_ptr_array_index (rows, i);

		if (request.json) {
			json_builder_begin_object (builder);
			add_text (builder, "name", row->name);
			add_text (builder, "title", row->title);
			add_text (builder, "address", row->address);
			add_answer (builder, "present", row->present);
			add_answer (builder, "enabled", row->enabled);
			add_answer (builder, "predefined", row->predefined);
			add_answer (builder, "can_switch", row->can_switch);
			add_answer (builder, "can_remove", row->can_remove);
			json_builder_end_object (builder);
		} else {
			const char *state = !row->present ? "not added" : row->enabled ? "on" : "off";
			g_autofree char *name = to_printable (row->name);
			g_autofree char *address = to_printable (row->address);
			g_autofree char *title = to_printable (row->title);

			g_print ("%-20s  %-9s  %-30s  %s\n", name, state, address, title);
		}
	}
	json_builder_end_array (builder);

	if (request.json)
		print_json (builder);

	return TRUE;
}

/* As dpkg says it, or NULL. */
static char *
get_architecture (void)
{
	const char *const argv[] = { "/usr/bin/dpkg", "--print-architecture", NULL };
	gboolean succeeded = FALSE;
	g_autofree char *output = ts_run (argv, TS_RUN_READ_OUTPUT, DPKG_SECONDS, 64, &succeeded, NULL);

	return output != NULL && succeeded ? g_strstrip (g_steal_pointer (&output)) : NULL;
}

/* The source as the person gave it, without its key unless that is in the text. */
static TsEntry *
read_source (GError **error)
{
	g_autofree char *architecture = get_architecture ();
	g_autofree char *codename = g_get_os_info ("VERSION_CODENAME");
	const TsHost host = { architecture, codename };
	TsEntry *entry = ts_check_loose (g_bytes_get_data (request.input, NULL), request.suite,
					 (const char *const *) request.components, &host, error);

	if (entry != NULL && request.title != NULL) {
		g_free (entry->title);
		entry->title = g_strdup (request.title);
	}

	return entry;
}

/* Puts the good keys of the file, or else of the text, in the entry. Gives an array of TsKey. */
static GPtrArray *
read_keys (TsEntry *entry, GError **error)
{
	g_autoptr(GBytes) bytes = NULL;
	g_autoptr(GPtrArray) keys = NULL;
	char *armored = NULL;

	if (request.key != NULL) {
		bytes = read_key_file (request.key, error);
		if (bytes == NULL)
			return NULL;
	} else if (entry->signed_by != NULL) {
		bytes = g_bytes_new (entry->signed_by, strlen (entry->signed_by));
	} else {
		g_set_error_literal (error, TS_ERROR, TS_ERROR_NO_KEY, "The source needs its maker's signing key.");
		return NULL;
	}

	keys = ts_key_read (bytes, &armored, error);
	if (keys == NULL)
		return NULL;
	g_free (entry->signed_by);
	entry->signed_by = g_strchomp (armored);

	return g_steal_pointer (&keys);
}

/* A name that no source on this computer has, nor one of Tare's. */
static char *
suggest_name (const TsPaths *paths, const TsEntry *entry, GError **error)
{
	g_autoptr(GPtrArray) rows = ts_list (paths, error);
	g_autoptr(GPtrArray) taken = g_ptr_array_new ();

	if (rows == NULL)
		return NULL;
	for (guint i = 0; i < rows->len; i++)
		g_ptr_array_add (taken, ((const TsRow *) g_ptr_array_index (rows, i))->name);
	g_ptr_array_add (taken, NULL);

	return ts_check_suggest_name (entry->uris[0], (const char *const *) taken->pdata);
}

static void
print_checked (const char *name, const char *source, const GPtrArray *keys)
{
	g_autoptr(JsonBuilder) builder = json_builder_new ();

	if (!request.json)
		g_print ("%s", source);

	json_builder_begin_object (builder);
	add_text (builder, "name", name);
	add_text (builder, "source", source);
	json_builder_set_member_name (builder, "keys");
	json_builder_begin_array (builder);
	for (guint i = 0; i < keys->len; i++) {
		const TsKey *key = g_ptr_array_index (keys, i);

		if (!request.json) {
			g_autofree char *line = g_strdup_printf ("%s  %s", key->fingerprint, key->owner);

			complain ("key ", line);
		}
		json_builder_begin_object (builder);
		add_text (builder, "owner", key->owner);
		add_text (builder, "fingerprint", key->fingerprint);
		json_builder_end_object (builder);
	}
	json_builder_end_array (builder);
	json_builder_end_object (builder);

	if (request.json)
		print_json (builder);
}

static gboolean
run_check (const TsPaths *paths, GError **error)
{
	g_autoptr(TsEntry) entry = read_source (error);
	g_autoptr(TsEntry) checked = NULL;
	g_autoptr(GPtrArray) keys = NULL;
	g_autofree char *source = NULL;
	g_autofree char *name = NULL;

	if (entry == NULL)
		return FALSE;
	keys = read_keys (entry, error);
	if (keys == NULL)
		return FALSE;

	/* What is shown is what "add" takes, whatever was in the options. */
	source = ts_entry_to_text (entry);
	checked = ts_check_strict (source, -1, error);
	if (checked == NULL)
		return FALSE;
	name = suggest_name (paths, checked, error);
	if (name == NULL)
		return FALSE;

	print_checked (name, source, keys);

	return TRUE;
}

/* What went well enough. */
static void
print_outcome (const TsOutcome *outcome, gboolean is_new)
{
	g_autoptr(JsonBuilder) builder = NULL;

	if (!request.json) {
		if (outcome->still_broken != NULL)
			complain ("apt cannot read this computer's sources, as before: ", outcome->still_broken);
		/* It is about every source, so the reason may have nothing to do with the one that was changed. */
		if (outcome->update_failed != NULL)
			complain ("it is done, but the list of apps could not be brought up to date: ", outcome->update_failed);
		return;
	}

	builder = json_builder_new ();
	json_builder_begin_object (builder);
	add_text (builder, "still_broken", outcome->still_broken);
	add_text (builder, "update_failed", outcome->update_failed);
	if (is_new)
		add_answer (builder, "describes_apps", outcome->describes_apps);
	json_builder_end_object (builder);
	print_json (builder);
}

static gboolean
run_enable (const TsPaths *paths, GError **error)
{
	g_auto(GStrv) all = request.all ? ts_definition_names (paths) : NULL;
	g_auto(TsOutcome) outcome = { 0 };

	if (!ts_enable (paths, (const char *const *) (all != NULL ? all : request.names), !request.no_update, &outcome, error))
		return FALSE;
	print_outcome (&outcome, FALSE);

	return TRUE;
}

/* The names of Tare's sources that are on this computer. */
static GStrv
get_present_definitions (const TsPaths *paths, GError **error)
{
	g_autoptr(GPtrArray) rows = ts_list (paths, error);
	g_autoptr(GStrvBuilder) names = g_strv_builder_new ();

	if (rows == NULL)
		return NULL;
	for (guint i = 0; i < rows->len; i++) {
		const TsRow *row = g_ptr_array_index (rows, i);

		if (row->predefined && row->present)
			g_strv_builder_add (names, row->name);
	}

	return g_strv_builder_end (names);
}

static gboolean
run_disable (const TsPaths *paths, GError **error)
{
	g_auto(GStrv) all = NULL;
	g_auto(TsOutcome) outcome = { 0 };

	if (request.all) {
		all = get_present_definitions (paths, error);
		if (all == NULL)
			return FALSE;
	}

	if (!ts_disable (paths, (const char *const *) (all != NULL ? all : request.names), &outcome, error))
		return FALSE;
	print_outcome (&outcome, FALSE);

	return TRUE;
}

static gboolean
run_add (const TsPaths *paths, GError **error)
{
	g_auto(TsOutcome) outcome = { 0 };
	gsize length;
	const char *text = g_bytes_get_data (request.input, &length);

	if (!ts_add (paths, request.names[0], text, (gssize) length, &outcome, error))
		return FALSE;
	print_outcome (&outcome, TRUE);

	return TRUE;
}

static gboolean
run_remove (const TsPaths *paths, GError **error)
{
	g_auto(TsOutcome) outcome = { 0 };

	if (!ts_remove (paths, request.names[0], &outcome, error))
		return FALSE;
	print_outcome (&outcome, FALSE);

	return TRUE;
}

/* The names are those of the actions in data/dev.tareos.sources.policy. */
static const Command commands[] = {
	{ "list", "list [--json]", list_options, FALSE, FALSE, run_list },
	{ "check", "check [--json] [--key FILE] [--title TITLE] [--suite SUITE] [--component COMPONENT]…",
	  check_options, TRUE, FALSE, run_check },
	{ "enable", "enable NAME…|--all [--no-update] [--json]", enable_options, FALSE, TRUE, run_enable },
	{ "disable", "disable NAME…|--all [--json]", disable_options, FALSE, TRUE, run_disable },
	{ "add", "add NAME [--json]", name_options, TRUE, TRUE, run_add },
	{ "remove", "remove NAME [--json]", name_options, FALSE, TRUE, run_remove },
	{ "refresh", "refresh", no_options, FALSE, TRUE, ts_refresh },
};

static void
print_usage (void (*print) (const char *format, ...) G_GNUC_PRINTF (1, 2))
{
	print ("Usage:\n");
	for (gsize i = 0; i < G_N_ELEMENTS (commands); i++)
		print ("  tare-sources %s\n", commands[i].usage);
}

/* The command is always the first argument, as that is the one that polkit looks at. */
static const Command *
find_command (const char *name, GError **error)
{
	for (gsize i = 0; i < G_N_ELEMENTS (commands); i++) {
		if (g_str_equal (commands[i].name, name))
			return &commands[i];
	}

	g_set_error_literal (error, TS_ERROR, TS_ERROR_USAGE,
			     "The first argument must be list, check, enable, disable, add, remove or refresh.");

	return NULL;
}

/* Whether the command got as many names as it takes. Those without NAMES in their options leave them in rest. */
static gboolean
has_right_names (const Command *command, const GStrv rest)
{
	guint count = request.names != NULL ? g_strv_length (request.names) : 0;

	if (g_strv_length (rest) > 1)
		return FALSE;
	if (command->options == name_options)
		return count == 1;
	if (command->options == enable_options || command->options == disable_options)
		return request.all ? count == 0 : count > 0;

	return TRUE;
}

/* The arguments start with the command. */
static gboolean
read_arguments (const Command *command, char **arguments, GError **error)
{
	g_autoptr(GOptionContext) context = g_option_context_new (NULL);
	g_auto(GStrv) rest = g_strdupv (arguments);
	g_autoptr(GError) local_error = NULL;

	g_option_context_set_help_enabled (context, FALSE);
	g_option_context_add_main_entries (context, command->options, NULL);

	if (!g_option_context_parse_strv (context, &rest, &local_error)) {
		g_set_error_literal (error, TS_ERROR, TS_ERROR_USAGE, local_error->message);
		return FALSE;
	}
	if (!has_right_names (command, rest)) {
		g_set_error (error, TS_ERROR, TS_ERROR_USAGE, "Use it as: tare-sources %s", command->usage);
		return FALSE;
	}

	return TRUE;
}

static gboolean
run_command (const Command *command, GError **error)
{
	g_autoptr(TsPaths) paths = ts_paths_new ("/");

	if (command->changes && geteuid () != 0) {
		g_set_error (error, TS_ERROR, TS_ERROR_NOT_ROOT, "Only an administrator can use “%s”: run it with pkexec or sudo.",
			     command->name);
		return FALSE;
	}

	/* Before the lock, as whoever writes it can take as long as they like. */
	if (command->reads_input) {
		request.input = read_input (error);
		if (request.input == NULL)
			return FALSE;
	}

	if (command->changes && take_lock (paths, LOCK_SECONDS, error) < 0)
		return FALSE;

	return command->run (paths, error);
}

/* Whether all that was printed is written, which g_print() does not say. */
static gboolean
flush_output (GError **error)
{
	if (fflush (stdout) == 0 && !ferror (stdout))
		return TRUE;

	g_set_error_literal (error, TS_ERROR, TS_ERROR_FAILED, "The output could not be written");

	return FALSE;
}

int
main (int argc, char **argv)
{
	const Command *command;
	g_autoptr(GError) error = NULL;

	/* No setting of the caller's may change what it does as root. */
	clearenv ();
	umask (022);
	/* Else GLib takes the messages' quotes out. */
	setlocale (LC_CTYPE, "C.UTF-8");
	/* A caller that is gone must not end a change halfway, when there is something to tell it. */
	signal (SIGPIPE, SIG_IGN);

	if (argc < 2) {
		print_usage (g_printerr);
		return EXIT_WRONG_USE;
	}
	if (argc == 2 && g_str_equal (argv[1], "--help")) {
		print_usage (g_print);
		return flush_output (&error) ? EXIT_DONE : report_failure (error, FALSE);
	}

	command = find_command (argv[1], &error);
	if (command == NULL || !read_arguments (command, argv + 1, &error))
		/* The options were not read, or not all of them. */
		return report_failure (error, g_strv_contains ((const char *const *) argv + 1, "--json"));

	if (!run_command (command, &error))
		return report_failure (error, request.json);

	/* Those that change something did it, whether or not anyone hears of it. */
	if (!command->changes && !flush_output (&error))
		return report_failure (error, FALSE);

	return EXIT_DONE;
}

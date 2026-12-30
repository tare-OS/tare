/* SPDX-License-Identifier: MIT */

#include <string.h>

#include "ts-check.h"
#include "ts-error.h"

#define KEY_FIELD \
	"Signed-By:\n" \
	" -----BEGIN PGP PUBLIC KEY BLOCK-----\n" \
	" Comment: An example\n" \
	" .\n" \
	" mDMEZexample+/key=\n" \
	" =abcd\n" \
	" -----END PGP PUBLIC KEY BLOCK-----\n"

#define KEY \
	"-----BEGIN PGP PUBLIC KEY BLOCK-----\n" \
	"Comment: An example\n" \
	"\n" \
	"mDMEZexample+/key=\n" \
	"=abcd\n" \
	"-----END PGP PUBLIC KEY BLOCK-----"

#define PLACE \
	"URIs: https://e.com/a\n" \
	"Suites: stable\n"

#define FIELDS \
	"Types: deb\n" \
	PLACE \
	"Components: main\n"

#define GOOD FIELDS KEY_FIELD

#define FULL \
	"X-Tare-Name: Example\n" \
	FIELDS \
	"Architectures: amd64 arm64\n" \
	KEY_FIELD

#define DOCKER(architecture, codename) \
	"deb [arch=" architecture " signed-by=/etc/apt/keyrings/docker.asc] " \
	"https://download.docker.com/linux/debian " codename " stable"

#define ARCHITECTURE "$(dpkg --print-architecture)"
#define CODENAME "$(. /etc/os-release && echo \"$VERSION_CODENAME\")"

#define NO_BREAK_SPACE "\xc2\xa0"

/* What a message repeats of the input is at most 60 characters, and the rest is one sentence. */
#define MAX_MESSAGE 220

static const TsHost host = { "amd64", "forky" };

static void
assert_words (GStrv words, const char *expected)
{
	g_autofree char *joined = g_strjoinv (" ", words);

	g_assert_cmpstr (joined, ==, expected);
}

/* One plain sentence that names the cause. */
static void
assert_message (const GError *error, const char *cause)
{
	g_assert_true (g_utf8_validate (error->message, -1, NULL));
	g_assert_cmpint (g_utf8_strlen (error->message, -1), <=, MAX_MESSAGE);
	g_assert_null (strchr (error->message, '\n'));
	if (strstr (error->message, cause) == NULL)
		g_error ("“%s” is not in the message: %s", cause, error->message);
}

static TsEntry *
loose (const char *text)
{
	g_autoptr(GError) error = NULL;
	TsEntry *entry = ts_check_loose (text, NULL, NULL, &host, &error);

	g_assert_no_error (error);
	g_assert_nonnull (entry);
	return entry;
}

static void
assert_loose_refused (const char *text, const char *suite, const char *const *components, TsError code, const char *cause)
{
	g_autoptr(GError) error = NULL;
	g_autoptr(TsEntry) entry = ts_check_loose (text, suite, components, &host, &error);

	g_assert_error (error, TS_ERROR, (int) code);
	g_assert_null (entry);
	assert_message (error, cause);
}

static TsEntry *
strict (const char *text, gssize length)
{
	g_autoptr(GError) error = NULL;
	TsEntry *entry = ts_check_strict (text, length, &error);

	g_assert_no_error (error);
	g_assert_nonnull (entry);
	return entry;
}

static void
assert_strict_refused (const char *text, gssize length, TsError code, const char *cause)
{
	g_autoptr(GError) error = NULL;
	g_autoptr(TsEntry) entry = ts_check_strict (text, length, &error);

	g_assert_error (error, TS_ERROR, (int) code);
	g_assert_null (entry);
	assert_message (error, cause);
}

static void
test_loose_docker (void)
{
	const char *const lines[] = {
		DOCKER (ARCHITECTURE, CODENAME),
		DOCKER (ARCHITECTURE, "$(. /etc/os-release && echo $VERSION_CODENAME)"),
		DOCKER (ARCHITECTURE, "$(lsb_release -cs)"),
		DOCKER ("amd64", "forky"),
	};
	g_autoptr(TsEntry) part = NULL;

	for (gsize i = 0; i < G_N_ELEMENTS (lines); i++) {
		g_autoptr(TsEntry) entry = loose (lines[i]);

		assert_words (entry->types, "deb");
		assert_words (entry->uris, "https://download.docker.com/linux/debian");
		assert_words (entry->suites, "forky");
		assert_words (entry->components, "stable");
		assert_words (entry->architectures, "amd64");
		assert_words (entry->other_fields, "");
		g_assert_null (entry->signed_by);
		g_assert_null (entry->title);
		g_assert_true (entry->enabled);
	}

	/* As a part of a word, which PostgreSQL's line has. */
	part = loose ("deb https://apt.postgresql.org/pub/repos/apt $(lsb_release -cs)-pgdg main");
	assert_words (part->suites, "forky-pgdg");
}

static void
test_loose_refused (void)
{
	const struct { const char *text; const char *cause; } cases[] = {
		{ "deb https://e.com $(curl x) main", "“$(curl x)”" },
		{ "deb https://e.com/$HOME stable main", "“$HOME”" },
		{ "deb https://e.com `lsb_release -cs` main", "“`lsb_release -cs`”" },
		{ "deb [trusted=yes] https://e.com stable main", "“trusted”" },
		{ "deb-src https://e.com stable main", "deb-src" },
		{ "deb https://e.com stable main\ndeb https://e.org stable main", "one source" },
		{ "echo \"deb https://e.com s m\" | sudo tee /x", "starts with deb" },
		{ "deb “https://e.com” stable main", "curly quotes" },
		{ "deb ‘https://e.com’ stable main", "curly quotes" },
		{ "deb ftp://e.com stable main", "https://" },
		{ "ftp://e.com", "https://" },
		{ "deb file:/x stable main", "https://" },
		{ "file:/x", "https://" },
		{ "deb https://user:pw@e.com stable main", "user name" },
		{ "https://user:pw@e.com", "user name" },
		/* and more than the brief lists */
		{ "", "Paste" },
		{ NULL, "Paste" },
		{ " \n\t", "Paste" },
		{ "\xff\xfe", "text" },
		{ "deb https://e.com stable main\x1b[1m", "cannot be seen" },
		{ "deb https://e.com sta\xe2\x80\x8b" "ble main", "cannot be seen" },
		{ "# deb https://e.com stable main", "starts with deb" },
		{ "# a remark", "starts with deb" },
		{ "deb https://e.com", "a version and a section" },
		{ "deb https://e.com stable", "section" },
		{ "deb https://e.com / main", "section" },
		{ "deb https://e.com stable main | sudo", "“|”" },
		{ "deb https:///x stable main", "https://" },
		{ "deb https://e.com st:able main", "“st:able”" },
		{ "deb https://e.com ../", "“../”" },
		{ "deb https://e.com . main", "“.”" },
		{ "deb https://e.com ./ main", "section" },
		{ "deb [arch=AMD64] https://e.com stable main", "“AMD64”" },
		{ "Types: deb-src\n" PLACE "Components: main\n", "deb-src" },
		{ "Types: rpm\n" PLACE "Components: main\n", "“rpm”" },
		{ FIELDS "Trusted: yes\n", "“Trusted”" },
		{ FIELDS "Enabled: no\n", "turned off" },
		{ FIELDS "\n" FIELDS, "one source" },
		{ "Types: deb\nURIs: https://e.com https://e.org\nSuites: stable\nComponents: main\n", "one address" },
		{ "Types: deb\nURIs: https://e.com\nSuites: stable testing\nComponents: main\n", "one version" },
		{ "Types: deb\nURIs: https://e.com\nComponents: main\n", "one version" },
		{ PLACE "Components: main\n", "whole block" },
		{ FIELDS "EOF\n", "whole block" },
	};
	const char *const bad_component[] = { "main\nTrusted: yes", NULL };
	g_autoptr(GString) brackets = g_string_new ("deb ");
	g_autofree char *word = g_strnfill (3000, 'x');
	g_autofree char *long_option = g_strdup_printf ("deb [%s=1] https://e.com stable main", word);
	g_autofree char *long_command = g_strdup_printf ("deb https://e.com $(%s) main", word);
	g_autofree char *long_text = g_strnfill (TS_MAX_INPUT + 1, 'x');

	for (gsize i = 0; i < G_N_ELEMENTS (cases); i++)
		assert_loose_refused (cases[i].text, NULL, NULL, TS_ERROR_INVALID, cases[i].cause);

	/* A private key is refused, and not taken for the name of a file. */
	assert_loose_refused (FIELDS "Signed-By:\n -----BEGIN PGP PRIVATE KEY BLOCK-----\n .\n abcd\n"
			      " -----END PGP PRIVATE KEY BLOCK-----\n",
			      NULL, NULL, TS_ERROR_BAD_KEY, "private");

	/* What is typed beside an address is no safer than what is pasted. */
	assert_loose_refused ("https://e.com", "stable\nTrusted: yes", NULL, TS_ERROR_INVALID, "“stable");
	assert_loose_refused ("https://e.com", "stable", bad_component, TS_ERROR_INVALID, "“main");
	assert_loose_refused ("https://e.com", "\xff", NULL, TS_ERROR_INVALID, "version");

	/* Too long, and only a little of it in the message. */
	for (int i = 0; i < 200000; i++)
		g_string_append_c (brackets, '[');
	assert_loose_refused (brackets->str, NULL, NULL, TS_ERROR_INVALID, "too long");
	assert_loose_refused (long_text, NULL, NULL, TS_ERROR_INVALID, "too long");
	assert_loose_refused (long_option, NULL, NULL, TS_ERROR_INVALID, "xxx…”");
	assert_loose_refused (long_command, NULL, NULL, TS_ERROR_INVALID, "xxx…”");
}

static void
test_loose_spaces (void)
{
	const char *const lines[] = {
		"  \t deb  https://e.com/a\tstable   main \t\n\n",
		NO_BREAK_SPACE "deb" NO_BREAK_SPACE "https://e.com/a" NO_BREAK_SPACE NO_BREAK_SPACE "stable main" NO_BREAK_SPACE,
		"deb\xe2\x80\xaf" "https://e.com/a\xe2\x80\x83stable main",
		"\xef\xbb\xbf" "deb https://e.com/a stable main\r\n",
		"# from the maker\ndeb https://e.com/a stable main\n# deb-src https://e.com/a stable main\n",
		NO_BREAK_SPACE "\r\nTypes: deb\r\nURIs:" NO_BREAK_SPACE "https://e.com/a\r\nSuites:\tstable\r\nComponents: main",
	};

	for (gsize i = 0; i < G_N_ELEMENTS (lines); i++) {
		g_autoptr(TsEntry) entry = loose (lines[i]);

		assert_words (entry->types, "deb");
		assert_words (entry->uris, "https://e.com/a");
		assert_words (entry->suites, "stable");
		assert_words (entry->components, "main");
	}
}

static void
test_loose_address (void)
{
	const char *const components[] = { "main", NULL };
	const char *const none[] = { NULL };
	g_autoptr(GError) error = NULL;
	g_autoptr(TsEntry) entry = NULL;
	g_autoptr(TsEntry) flat = NULL;
	g_autoptr(TsEntry) dot = NULL;
	g_autoptr(TsEntry) line = NULL;

	assert_loose_refused ("https://e.com/apt", NULL, NULL, TS_ERROR_NO_SUITE, "version");
	assert_loose_refused ("https://e.com/apt", "", none, TS_ERROR_NO_SUITE, "version");
	assert_loose_refused ("https://e.com/apt", "stable", none, TS_ERROR_INVALID, "section");

	entry = ts_check_loose (" https://e.com/apt\n", "stable", components, &host, &error);
	g_assert_no_error (error);
	assert_words (entry->types, "deb");
	assert_words (entry->uris, "https://e.com/apt");
	assert_words (entry->suites, "stable");
	assert_words (entry->components, "main");
	assert_words (entry->architectures, "");
	assert_words (entry->other_fields, "");
	g_assert_null (entry->signed_by);
	g_assert_true (entry->enabled);

	flat = ts_check_loose ("https://e.com/apt", "/", NULL, &host, &error);
	g_assert_no_error (error);
	assert_words (flat->suites, "/");
	assert_words (flat->components, "");

	/* Another way to write "/", which is kept as it is. */
	dot = loose ("deb https://e.com/apt ./");
	assert_words (dot->uris, "https://e.com/apt");
	assert_words (dot->suites, "./");
	assert_words (dot->components, "");

	/* A whole line has its own. */
	line = ts_check_loose ("deb https://e.com/apt testing contrib", "stable", components, &host, &error);
	g_assert_no_error (error);
	assert_words (line->suites, "testing");
	assert_words (line->components, "contrib");
}

static void
test_loose_block (void)
{
	g_autoptr(TsEntry) with_key = loose (FULL);
	g_autoptr(TsEntry) with_path = loose (FIELDS "Signed-By: /etc/apt/keyrings/e.asc\n");
	g_autoptr(TsEntry) both_types = loose ("Types: deb deb-src\n" PLACE "Components: main contrib\nEnabled: yes\n");
	g_autoptr(TsEntry) commands = loose ("Types: deb\nURIs: https://e.com\nSuites: " CODENAME "\n"
					     "Components: main\nArchitectures: " ARCHITECTURE "\n");

	g_assert_cmpstr (with_key->signed_by, ==, KEY);
	g_assert_cmpstr (with_key->title, ==, "Example");
	assert_words (with_key->architectures, "amd64 arm64");

	g_assert_null (with_path->signed_by);

	assert_words (both_types->types, "deb");
	assert_words (both_types->components, "main contrib");

	assert_words (commands->suites, "forky");
	assert_words (commands->architectures, "amd64");
}

static void
test_strict_accepts (void)
{
	g_autoptr(TsEntry) pasted = loose (FULL);
	g_autofree char *text = ts_entry_to_text (pasted);
	g_autofree char *with_rest = g_strconcat (text, "Trusted: yes\n", NULL);
	g_autofree char *title = g_strnfill (64, 'x');
	g_autofree char *with_title = g_strdup_printf (GOOD "X-Tare-Name: %s\n", title);
	g_autoptr(GString) longest = g_string_new (GOOD "#");
	g_autoptr(TsEntry) entry = strict (text, -1);
	g_autoptr(TsEntry) cut = strict (with_rest, strlen (text));
	g_autoptr(TsEntry) flat = strict ("Types: deb\nURIs: http://e.com:8080/a\nSuites: /\n" KEY_FIELD, -1);
	g_autoptr(TsEntry) dot = strict ("Types: deb\nURIs: https://e.com\nSuites: ./\n" KEY_FIELD, -1);
	g_autoptr(TsEntry) folder = strict ("Types: deb\nURIs: https://e.com\nSuites: stable/\n" KEY_FIELD, -1);
	g_autoptr(TsEntry) titled = strict (with_title, -1);
	g_autoptr(TsEntry) accents = strict (GOOD "X-Tare-Name: Café – “Ünï”\n", -1);
	g_autoptr(TsEntry) full_size = NULL;

	g_assert_true (ts_entry_same_fields (entry, pasted));
	g_assert_cmpstr (entry->signed_by, ==, KEY);
	g_assert_true (ts_entry_same_fields (cut, pasted));

	assert_words (flat->suites, "/");
	assert_words (flat->components, "");
	assert_words (dot->suites, "./");
	assert_words (dot->components, "");
	assert_words (folder->suites, "stable/");
	g_assert_cmpstr (titled->title, ==, title);
	g_assert_cmpstr (accents->title, ==, "Café – “Ünï”");

	while (longest->len < TS_MAX_INPUT)
		g_string_append_c (longest, 'x');
	full_size = strict (longest->str, longest->len);
	g_assert_cmpstr (full_size->signed_by, ==, KEY);
}

static void
test_strict_refuses (void)
{
	const struct { const char *text; TsError code; const char *cause; } cases[] = {
		{ GOOD "Trusted: yes\n", TS_ERROR_INVALID, "“Trusted”" },
		{ GOOD "Allow-Insecure: yes\n", TS_ERROR_INVALID, "“Allow-Insecure”" },
		{ GOOD "Enabled: no\n", TS_ERROR_INVALID, "Enabled" },
		{ GOOD "\n" GOOD, TS_ERROR_INVALID, "one source" },
		{ "Types: deb\nURIs: https://e.com https://e.org\nSuites: stable\nComponents: main\n" KEY_FIELD,
		  TS_ERROR_INVALID, "one address" },
		{ "Types: deb\nURIs: https://e.com\nSuites: stable testing\nComponents: main\n" KEY_FIELD,
		  TS_ERROR_INVALID, "one version" },
		{ FIELDS, TS_ERROR_NO_KEY, "key" },
		{ FIELDS "Signed-By: /etc/apt/keyrings/e.asc\n", TS_ERROR_INVALID, "name of a file" },
		{ FIELDS "Signed-By:\n -----BEGIN PGP PRIVATE KEY BLOCK-----\n .\n abcd\n"
		  " -----END PGP PRIVATE KEY BLOCK-----\n", TS_ERROR_BAD_KEY, "private" },
		{ GOOD "X-Tare-Name: a\x1b[1mb\n", TS_ERROR_INVALID, "name" },
		{ GOOD "X-Tare-Name: a\n b\n", TS_ERROR_INVALID, "name" },
		{ "Types: deb\n" PLACE KEY_FIELD, TS_ERROR_INVALID, "section" },
		/* and more than the brief lists */
		{ "", TS_ERROR_INVALID, "one source" },
		{ "deb https://e.com stable main\n", TS_ERROR_INVALID, "field" },
		{ GOOD "eNaBled : yes\n", TS_ERROR_INVALID, "Enabled" },
		{ GOOD "\n" GOOD "Enabled: no\n", TS_ERROR_INVALID, "one source" },
		{ GOOD "X-Tare-Name: a\xe2\x80\xae" "b\n", TS_ERROR_INVALID, "name" },
		{ GOOD "X-Tare-Name: a\xe2\x80\xa8" "b\n", TS_ERROR_INVALID, "name" },
		{ GOOD "X-Tare-Name: \xff\n", TS_ERROR_INVALID, "text" },
		{ "Types: deb deb-src\n" PLACE "Components: main\n" KEY_FIELD, TS_ERROR_INVALID, "deb" },
		{ "Types: deb-src\n" PLACE "Components: main\n" KEY_FIELD, TS_ERROR_INVALID, "deb" },
		{ "Types: deb\nSuites: stable\nComponents: main\n" KEY_FIELD, TS_ERROR_INVALID, "one address" },
		{ "Types: deb\nURIs: https://e.com\nComponents: main\n" KEY_FIELD, TS_ERROR_INVALID, "one version" },
		{ "Types: deb\nURIs: file:/x\nSuites: stable\nComponents: main\n" KEY_FIELD, TS_ERROR_INVALID, "https://" },
		{ "Types: deb\nURIs: https://a:b@e.com\nSuites: stable\nComponents: main\n" KEY_FIELD,
		  TS_ERROR_INVALID, "user name" },
		{ "Types: deb\nURIs: https://e.com/$(ARCH)\nSuites: stable\nComponents: main\n" KEY_FIELD,
		  TS_ERROR_INVALID, "address" },
		{ "Types: deb\nURIs: https://e.com/é\nSuites: stable\nComponents: main\n" KEY_FIELD,
		  TS_ERROR_INVALID, "address" },
		{ "Types: deb\nURIs: https://e.com\nSuites: $(ARCH)/\n" KEY_FIELD, TS_ERROR_INVALID, "“$(ARCH)/”" },
		{ "Types: deb\nURIs: https://e.com\nSuites: ../x/\n" KEY_FIELD, TS_ERROR_INVALID, "“../x/”" },
		{ "Types: deb\nURIs: https://e.com\nSuites: ../\n" KEY_FIELD, TS_ERROR_INVALID, "“../”" },
		{ "Types: deb\nURIs: https://e.com\nSuites: .\nComponents: main\n" KEY_FIELD, TS_ERROR_INVALID, "“.”" },
		{ "Types: deb\nURIs: https://e.com\nSuites: /\nComponents: main\n" KEY_FIELD, TS_ERROR_INVALID, "section" },
		{ "Types: deb\n" PLACE "Components: ma~in\n" KEY_FIELD, TS_ERROR_INVALID, "“ma~in”" },
		{ GOOD "Architectures: amd64 a_b\n", TS_ERROR_INVALID, "“a_b”" },
		/* a key with something else in it, without its empty line, without a body, cut, or twice */
		{ FIELDS "Signed-By:\n -----BEGIN PGP PUBLIC KEY BLOCK-----\n .\n ab cd\n -----END PGP PUBLIC KEY BLOCK-----\n",
		  TS_ERROR_BAD_KEY, "whole" },
		{ FIELDS "Signed-By:\n -----BEGIN PGP PUBLIC KEY BLOCK-----\n abcd\n -----END PGP PUBLIC KEY BLOCK-----\n",
		  TS_ERROR_BAD_KEY, "whole" },
		{ FIELDS "Signed-By:\n -----BEGIN PGP PUBLIC KEY BLOCK-----\n .\n -----END PGP PUBLIC KEY BLOCK-----\n",
		  TS_ERROR_BAD_KEY, "whole" },
		{ FIELDS "Signed-By:\n -----BEGIN PGP PUBLIC KEY BLOCK-----\n .\n abcd\n", TS_ERROR_BAD_KEY, "whole" },
		{ FIELDS "Signed-By: -----BEGIN PGP PUBLIC KEY BLOCK-----\n", TS_ERROR_BAD_KEY, "whole" },
		{ FIELDS "Signed-By:\n /etc/x.asc\n -----BEGIN PGP PUBLIC KEY BLOCK-----\n .\n abcd\n"
		  " -----END PGP PUBLIC KEY BLOCK-----\n", TS_ERROR_BAD_KEY, "whole" },
		{ GOOD " -----BEGIN PGP PUBLIC KEY BLOCK-----\n .\n abcd\n -----END PGP PUBLIC KEY BLOCK-----\n",
		  TS_ERROR_BAD_KEY, "whole" },
	};
	/* The last would count, for apt too. */
	const char *const twice[] = {
		"Types: deb\n", "uris : https://e.com/a\n", "Suites: stable\n", "Components: main\n",
		"Architectures: amd64\n", "X-Tare-Name: Example\n", KEY_FIELD,
	};
	static const char with_nul[] = GOOD "\0Trusted: yes\n";
	g_autofree char *title = g_strnfill (65, 'x');
	g_autofree char *long_title = g_strdup_printf (GOOD "X-Tare-Name: %s\n", title);
	g_autoptr(GString) too_long = g_string_new (GOOD "#");

	for (gsize i = 0; i < G_N_ELEMENTS (cases); i++)
		assert_strict_refused (cases[i].text, -1, cases[i].code, cases[i].cause);

	for (gsize i = 0; i < G_N_ELEMENTS (twice); i++) {
		g_autofree char *text = g_strconcat (FULL, twice[i], NULL);

		assert_strict_refused (text, -1, TS_ERROR_INVALID, "more than once");
	}

	assert_strict_refused (NULL, 0, TS_ERROR_INVALID, "one source");
	assert_strict_refused (long_title, -1, TS_ERROR_INVALID, "64");

	/* In the middle, and as the last byte. */
	assert_strict_refused (with_nul, sizeof (with_nul) - 1, TS_ERROR_INVALID, "text");
	assert_strict_refused (GOOD, strlen (GOOD) + 1, TS_ERROR_INVALID, "text");

	while (too_long->len < TS_MAX_INPUT + 1)
		g_string_append_c (too_long, 'x');
	assert_strict_refused (too_long->str, too_long->len, TS_ERROR_INVALID, "too long");
	assert_strict_refused (too_long->str, -1, TS_ERROR_INVALID, "too long");
}

static void
test_name (void)
{
	const char *const refused[] = { "debian", "tare", "", "-x", "A", "a.b", "a/b", "..", "a\n", "a b", "é", "\xff" };
	g_autofree char *longest = g_strnfill (64, 'x');
	g_autofree char *too_long = g_strnfill (65, 'x');
	g_autoptr(GError) error = NULL;
	g_autoptr(GError) long_error = NULL;

	g_assert_true (ts_check_name ("example-com", &error));
	g_assert_true (ts_check_name ("7zip", &error));
	g_assert_true (ts_check_name ("debian-2", &error));
	g_assert_true (ts_check_name (longest, &error));
	g_assert_no_error (error);

	for (gsize i = 0; i < G_N_ELEMENTS (refused); i++) {
		g_autoptr(GError) reason = NULL;

		g_assert_false (ts_check_name (refused[i], &reason));
		g_assert_error (reason, TS_ERROR, TS_ERROR_INVALID);
		assert_message (reason, "name");
	}

	g_assert_false (ts_check_name (too_long, &long_error));
	g_assert_error (long_error, TS_ERROR, TS_ERROR_INVALID);
	assert_message (long_error, "64");
}

static void
assert_suggested (const char *uri, const char *const *taken, const char *expected)
{
	g_autofree char *name = ts_check_suggest_name (uri, taken);

	g_assert_cmpstr (name, ==, expected);
	g_assert_true (ts_check_name (name, NULL));
}

static void
test_suggest_name (void)
{
	const char *const one[] = { "example-com", NULL };
	const char *const two[] = { "example-com-2", "example-com", "repository", NULL };
	g_autofree char *label = g_strnfill (62, 'x');
	g_autofree char *uri = g_strdup_printf ("https://%s.example.com/", label);
	g_autofree char *name = g_strdup_printf ("%s-e", label);
	g_autofree char *second = g_strdup_printf ("%s-2", label);
	const char *const long_taken[] = { name, NULL };

	assert_suggested ("https://example.com/apt", NULL, "example-com");
	assert_suggested ("https://example.com/apt", one, "example-com-2");
	assert_suggested ("https://example.com/apt", two, "example-com-3");
	assert_suggested ("http://Download..Docker_.com:8080/linux", one, "download-docker-com");
	assert_suggested ("https://a.b:c@example.com?x", NULL, "example-com");
	assert_suggested ("https://debian/", NULL, "debian-2");
	assert_suggested ("https://[::1]/", NULL, "repository");
	assert_suggested ("https://é/", two, "repository-2");
	assert_suggested ("", NULL, "repository");

	/* At most 64 characters, also with a number. */
	assert_suggested (uri, NULL, name);
	assert_suggested (uri, long_taken, second);
}

/* A text of up to 8 pieces, each cut from a sample or made of random bytes. */
static char *
random_text (GRand *random)
{
	const char *const samples[] = { GOOD, FULL, FIELDS, KEY_FIELD, DOCKER (ARCHITECTURE, CODENAME) "\n",
					"deb https://e.com/a stable main\n", "https://e.com/a", "Trusted: yes\n",
					"Enabled: no\n", "Suites: /\n", "Signed-By: /k.asc\n", "\n", "\r\n", "# ", "$" };
	GString *text = g_string_new (NULL);
	int pieces = g_rand_int_range (random, 1, 9);

	for (int i = 0; i < pieces; i++) {
		const char *sample = samples[g_rand_int_range (random, 0, G_N_ELEMENTS (samples))];
		int length = strlen (sample);
		int from, to;

		switch (g_rand_int_range (random, 0, 4)) {
		case 0:
			for (int left = g_rand_int_range (random, 1, 9); left > 0; left--)
				g_string_append_c (text, (char) g_rand_int_range (random, 1, 256));
			break;
		case 1:
			from = g_rand_int_range (random, 0, length);
			to = g_rand_int_range (random, from, length + 1);
			g_string_append_len (text, sample + from, to - from);
			break;
		default:
			g_string_append (text, sample);
			break;
		}
	}

	return g_string_free (text, FALSE);
}

/* A good text with up to 3 bytes changed. */
static char *
damaged_text (GRand *random)
{
	const char marks[] = "\n\r\t :#$@[]/.-";
	char *text = g_strdup (FULL);

	for (int left = g_rand_int_range (random, 1, 4); left > 0; left--) {
		gsize position = g_rand_int_range (random, 0, strlen (text));

		if (g_rand_boolean (random))
			text[position] = marks[g_rand_int_range (random, 0, strlen (marks))];
		else
			text[position] = (char) g_rand_int_range (random, 1, 256);
	}

	return text;
}

static void
check_accepted (const TsEntry *entry)
{
	g_autofree char *text = ts_entry_to_text (entry);
	g_autoptr(TsEntry) again = strict (text, -1);

	assert_words (entry->types, "deb");
	g_assert_cmpuint (g_strv_length (entry->uris), ==, 1);
	g_assert_cmpuint (g_strv_length (entry->suites), ==, 1);
	g_assert_cmpuint (g_strv_length (entry->other_fields), ==, 0);
	g_assert_true (entry->enabled);
	g_assert_true (g_str_has_prefix (entry->signed_by, "-----BEGIN PGP PUBLIC KEY BLOCK-----\n"));
	g_assert_true (g_str_has_suffix (entry->signed_by, "\n-----END PGP PUBLIC KEY BLOCK-----"));

	/* A title or a comment in the key may have one. */
	g_assert_null (strchr (entry->uris[0], '$'));
	g_assert_null (strchr (entry->suites[0], '$'));
	for (gsize i = 0; entry->components[i] != NULL; i++)
		g_assert_null (strchr (entry->components[i], '$'));

	g_assert_true (ts_entry_same_fields (entry, again));
}

static void
test_strict_random (void)
{
	g_autoptr(GRand) random = g_rand_new_with_seed (20261230);
	guint accepted = 0;

	for (int i = 0; i < 20000; i++) {
		g_autofree char *text = i % 2 == 0 ? random_text (random) : damaged_text (random);
		g_autoptr(GError) error = NULL;
		g_autoptr(TsEntry) entry = ts_check_strict (text, -1, &error);

		if (entry == NULL) {
			g_assert_nonnull (error);
			g_assert_true (error->domain == TS_ERROR);
			assert_message (error, "");
			continue;
		}

		g_assert_no_error (error);
		check_accepted (entry);
		accepted++;
	}

	/* Not so broken that nothing passed, and not all of it did. */
	g_assert_cmpuint (accepted, >, 500);
	g_assert_cmpuint (accepted, <, 15000);
}

/* Whatever the loose reader gives is, with a key, what the strict one takes. */
static void
test_loose_random (void)
{
	g_autoptr(GRand) random = g_rand_new_with_seed (20261230);
	const char *const components[] = { "main", NULL };
	guint accepted = 0;

	for (int i = 0; i < 20000; i++) {
		g_autofree char *text = i % 2 == 0 ? random_text (random) : damaged_text (random);
		g_autoptr(GError) error = NULL;
		g_autoptr(TsEntry) entry = ts_check_loose (text, "stable", components, &host, &error);

		if (entry == NULL) {
			g_assert_nonnull (error);
			g_assert_true (error->domain == TS_ERROR);
			assert_message (error, "");
			continue;
		}

		g_assert_no_error (error);
		if (entry->signed_by == NULL)
			entry->signed_by = g_strdup (KEY);
		check_accepted (entry);
		accepted++;
	}

	g_assert_cmpuint (accepted, >, 500);
	g_assert_cmpuint (accepted, <, 15000);
}

int
main (int argc, char **argv)
{
	g_test_init (&argc, &argv, NULL);

	g_test_add_func ("/check/loose/docker", test_loose_docker);
	g_test_add_func ("/check/loose/refused", test_loose_refused);
	g_test_add_func ("/check/loose/spaces", test_loose_spaces);
	g_test_add_func ("/check/loose/address", test_loose_address);
	g_test_add_func ("/check/loose/block", test_loose_block);
	g_test_add_func ("/check/loose/random", test_loose_random);
	g_test_add_func ("/check/strict/accepts", test_strict_accepts);
	g_test_add_func ("/check/strict/refuses", test_strict_refuses);
	g_test_add_func ("/check/strict/random", test_strict_random);
	g_test_add_func ("/check/name", test_name);
	g_test_add_func ("/check/suggest-name", test_suggest_name);

	return g_test_run ();
}

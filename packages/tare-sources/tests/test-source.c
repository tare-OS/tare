/* SPDX-License-Identifier: MIT */

#include <string.h>

#include "ts-error.h"
#include "ts-source.h"

#define DEBIAN \
	"Types: deb\n" \
	"URIs: http://deb.debian.org/debian\n" \
	"Suites: forky forky-updates\n" \
	"Components: main non-free-firmware\n" \
	"Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg\n" \
	"\n" \
	"Types: deb\n" \
	"URIs: http://security.debian.org/debian-security\n" \
	"Suites: forky-security\n" \
	"Components: main non-free-firmware\n" \
	"Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg\n"

#define EMBEDDED_KEY \
	"X-Tare-Name: Example\n" \
	"Types: deb\n" \
	"URIs: https://e.com/a\n" \
	"Suites: stable\n" \
	"Components: main\n" \
	"Architectures: amd64 arm64\n" \
	"Signed-By:\n" \
	" -----BEGIN PGP PUBLIC KEY BLOCK-----\n" \
	" .\n" \
	" mDMEZexample+/key=\n" \
	" =abcd\n" \
	" -----END PGP PUBLIC KEY BLOCK-----\n"

#define KEY \
	"-----BEGIN PGP PUBLIC KEY BLOCK-----\n" \
	"\n" \
	"mDMEZexample+/key=\n" \
	"=abcd\n" \
	"-----END PGP PUBLIC KEY BLOCK-----"

#define LIST \
	"deb [arch=amd64,arm64 signed-by=/k.asc] https://e.com/a stable main\n" \
	"# deb https://e.com/a stable main\n" \
	"# a remark\n"

/* A comment, CRLF ends and no final newline. */
#define AWKWARD_SOURCES \
	"# made by hand\r\n" \
	"Types: deb\r\n" \
	"# the address\r\n" \
	"URIs: https://e.com/a\r\n" \
	"Suites: stable\r\n" \
	"Components: main\r\n" \
	"\r\n" \
	"URIs: https://e.com/b\r\n" \
	"Suites: /\r\n" \
	"Types: deb\r\n" \
	" deb-src"

#define AWKWARD_LIST \
	"# a remark\r\n" \
	"deb https://e.com/a stable main # another\r\n" \
	"\r\n" \
	"\tdeb [ arch=amd64 ] https://e.com/b /"

static TsFile *
parse (TsFormat format, const char *text)
{
	g_autoptr(GError) error = NULL;
	TsFile *file = ts_file_parse (format, text, &error);

	g_assert_no_error (error);
	g_assert_nonnull (file);
	return file;
}

static const TsEntry *
entry_at (const TsFile *file, guint index)
{
	g_assert_cmpuint (index, <, file->entries->len);
	return g_ptr_array_index (file->entries, index);
}

static void
assert_words (GStrv words, const char *expected)
{
	g_autofree char *joined = g_strjoinv (" ", words);

	g_assert_cmpstr (joined, ==, expected);
}

static void
assert_invalid (TsFormat format, const char *text)
{
	g_autoptr(GError) error = NULL;
	g_autoptr(TsFile) file = ts_file_parse (format, text, &error);

	g_assert_error (error, TS_ERROR, TS_ERROR_INVALID);
	g_assert_null (file);
}

static void
test_deb822 (void)
{
	g_autoptr(TsFile) file = parse (TS_FORMAT_DEB822, DEBIAN);
	g_autoptr(TsFile) other = NULL;
	const TsEntry *entry;

	g_assert_cmpuint (file->entries->len, ==, 2);
	g_assert_cmpstr (file->text, ==, DEBIAN);

	entry = entry_at (file, 0);
	assert_words (entry->types, "deb");
	assert_words (entry->uris, "http://deb.debian.org/debian");
	g_assert_cmpuint (g_strv_length (entry->suites), ==, 2);
	assert_words (entry->suites, "forky forky-updates");
	assert_words (entry->components, "main non-free-firmware");
	assert_words (entry->architectures, "");
	assert_words (entry->other_fields, "");
	g_assert_cmpstr (entry->signed_by, ==, "/usr/share/keyrings/debian-archive-keyring.gpg");
	g_assert_null (entry->title);
	g_assert_true (entry->enabled);

	assert_words (entry_at (file, 1)->suites, "forky-security");

	/* Names in any case, comments inside a value, a value on more lines, the last of two fields. */
	other = parse (TS_FORMAT_DEB822,
		       "# a remark alone\n\n\n"
		       "TYPES: deb\nuris : https://e.com/a\nSuites: gone\nsuites: one\n# not this\n two\n\tthree\n"
		       "Trusted: yes\nx-tare-name: An example\n \nComponents: main\n");
	g_assert_cmpuint (other->entries->len, ==, 1);
	entry = entry_at (other, 0);
	assert_words (entry->types, "deb");
	assert_words (entry->uris, "https://e.com/a");
	assert_words (entry->suites, "one two three");
	assert_words (entry->components, "main");
	assert_words (entry->other_fields, "Trusted");
	g_assert_cmpstr (entry->title, ==, "An example");
}

static void
test_embedded_key (void)
{
	g_autoptr(TsFile) file = parse (TS_FORMAT_DEB822, EMBEDDED_KEY);
	g_autoptr(TsFile) again = NULL;
	g_autofree char *text = NULL;

	g_assert_cmpstr (entry_at (file, 0)->signed_by, ==, KEY);

	text = ts_entry_to_text (entry_at (file, 0));
	g_assert_cmpstr (text, ==, EMBEDDED_KEY);
	g_assert_nonnull (strstr (text, "\n .\n"));

	again = parse (TS_FORMAT_DEB822, text);
	g_assert_cmpstr (entry_at (again, 0)->signed_by, ==, KEY);
	g_assert_true (ts_entry_same_fields (entry_at (file, 0), entry_at (again, 0)));
}

/* gpg ends a key with a newline, and the parser does not. */
static void
test_key_newline (void)
{
	g_autoptr(TsFile) file = parse (TS_FORMAT_DEB822, EMBEDDED_KEY);
	g_autoptr(TsFile) other = parse (TS_FORMAT_DEB822, EMBEDDED_KEY);
	TsEntry *entry = g_ptr_array_index (other->entries, 0);
	g_autofree char *text = NULL;

	g_free (entry->signed_by);
	entry->signed_by = g_strdup (KEY "\n");

	text = ts_entry_to_text (entry);
	g_assert_cmpstr (text, ==, EMBEDDED_KEY);
	g_assert_true (ts_entry_same_fields (entry_at (file, 0), entry));
	g_assert_true (ts_entry_same_fields (entry, entry_at (file, 0)));
}

static void
test_list (void)
{
	g_autoptr(TsFile) file = parse (TS_FORMAT_LIST, LIST);
	g_autoptr(TsFile) other = NULL;
	const TsEntry *entry;

	g_assert_cmpuint (file->entries->len, ==, 2);

	entry = entry_at (file, 0);
	assert_words (entry->types, "deb");
	assert_words (entry->uris, "https://e.com/a");
	assert_words (entry->suites, "stable");
	assert_words (entry->components, "main");
	g_assert_cmpuint (g_strv_length (entry->architectures), ==, 2);
	assert_words (entry->architectures, "amd64 arm64");
	g_assert_cmpstr (entry->signed_by, ==, "/k.asc");
	g_assert_true (entry->enabled);

	entry = entry_at (file, 1);
	assert_words (entry->uris, "https://e.com/a");
	g_assert_null (entry->signed_by);
	g_assert_false (entry->enabled);

	other = parse (TS_FORMAT_LIST,
		       "# deb is a kind of package\n"
		       "deb [trusted=yes] cdrom:[Debian 14 # 1]/ forky main contrib # a remark\n");
	g_assert_cmpuint (other->entries->len, ==, 1);
	entry = entry_at (other, 0);
	g_assert_cmpuint (g_strv_length (entry->uris), ==, 1);
	assert_words (entry->uris, "cdrom:[Debian 14 # 1]/");
	assert_words (entry->components, "main contrib");
	assert_words (entry->other_fields, "trusted");
}

static void
test_enabled (void)
{
	const char *const off[] = { "no", "false", "0", "off", "without", "disable", "No", "FALSE", "Off", "\n no",
				    "00", "0x0", "+0", "-0" };
	const char *const on[] = { "yes", "true", "1", "on", "with", "enable", "", "nope", "no no", "01", "-1", "0x", "0 0" };
	g_autoptr(TsFile) none = parse (TS_FORMAT_DEB822, "Types: deb\n");

	g_assert_true (entry_at (none, 0)->enabled);

	for (gsize i = 0; i < G_N_ELEMENTS (off); i++) {
		g_autofree char *text = g_strdup_printf ("Types: deb\nEnabled: %s\n", off[i]);
		g_autoptr(TsFile) file = parse (TS_FORMAT_DEB822, text);

		g_assert_false (entry_at (file, 0)->enabled);
	}

	for (gsize i = 0; i < G_N_ELEMENTS (on); i++) {
		g_autofree char *text = g_strdup_printf ("Types: deb\nEnabled: %s\n", on[i]);
		g_autoptr(TsFile) file = parse (TS_FORMAT_DEB822, text);

		g_assert_true (entry_at (file, 0)->enabled);
	}
}

static void
assert_set_enabled (TsFormat format, const char *text, gboolean enabled, const char *expected)
{
	g_autoptr(TsFile) file = parse (format, text);
	g_autofree char *changed = ts_file_set_enabled (file, enabled);

	g_assert_cmpstr (changed, ==, expected);
}

static void
test_set_enabled (void)
{
	const char *sources_off =
		"# made by hand\r\n"
		"Types: deb\r\n"
		"Enabled: no\r\n"
		"# the address\r\n"
		"URIs: https://e.com/a\r\n"
		"Suites: stable\r\n"
		"Components: main\r\n"
		"\r\n"
		"URIs: https://e.com/b\r\n"
		"Suites: /\r\n"
		"Types: deb\r\n"
		" deb-src\r\n"
		"Enabled: no";
	const char *list_off =
		"# a remark\r\n"
		"# deb https://e.com/a stable main # another\r\n"
		"\r\n"
		"# \tdeb [ arch=amd64 ] https://e.com/b /";

	assert_set_enabled (TS_FORMAT_DEB822, AWKWARD_SOURCES, FALSE, sources_off);
	assert_set_enabled (TS_FORMAT_DEB822, sources_off, TRUE, AWKWARD_SOURCES);
	assert_set_enabled (TS_FORMAT_LIST, AWKWARD_LIST, FALSE, list_off);
	assert_set_enabled (TS_FORMAT_LIST, list_off, TRUE, AWKWARD_LIST);

	/* Nothing to change. */
	assert_set_enabled (TS_FORMAT_DEB822, AWKWARD_SOURCES, TRUE, AWKWARD_SOURCES);
	assert_set_enabled (TS_FORMAT_DEB822, sources_off, FALSE, sources_off);
	assert_set_enabled (TS_FORMAT_LIST, list_off, FALSE, list_off);

	/* A line the command would not have written stays, with another value. */
	assert_set_enabled (TS_FORMAT_DEB822, "enabled: yes\nTypes: deb\n", FALSE, "enabled: no\nTypes: deb\n");
	assert_set_enabled (TS_FORMAT_DEB822, "enabled: no\nTypes: deb\n", TRUE, "enabled: yes\nTypes: deb\n");
	assert_set_enabled (TS_FORMAT_DEB822, "Types: deb\nEnabled: false\n", TRUE, "Types: deb\nEnabled: yes\n");

	/* Of two Enabled fields apt reads the last. */
	assert_set_enabled (TS_FORMAT_DEB822, "Enabled: no\nTypes: deb\nEnabled: no\n", TRUE,
			    "Enabled: no\nTypes: deb\nEnabled: yes\n");

	assert_set_enabled (TS_FORMAT_LIST, "#deb https://e.com/a stable main\n", TRUE,
			    "deb https://e.com/a stable main\n");
}

/* A source of deb-src alone that is off stays off, so off and on again gives the same bytes. */
static void
test_set_enabled_deb_src (void)
{
	const char *list =
		"deb https://e.com/a stable main\n"
		"# deb-src https://e.com/a stable main\n";
	const char *list_off =
		"# deb https://e.com/a stable main\n"
		"# deb-src https://e.com/a stable main\n";
	const char *sources =
		"Types: deb\nURIs: https://e.com/a\nSuites: stable\nComponents: main\n\n"
		"Types: deb-src\nEnabled: no\nURIs: https://e.com/a\nSuites: stable\nComponents: main\n";
	const char *sources_off =
		"Types: deb\nEnabled: no\nURIs: https://e.com/a\nSuites: stable\nComponents: main\n\n"
		"Types: deb-src\nEnabled: no\nURIs: https://e.com/a\nSuites: stable\nComponents: main\n";

	assert_set_enabled (TS_FORMAT_LIST, list, FALSE, list_off);
	assert_set_enabled (TS_FORMAT_LIST, list_off, TRUE, list);
	assert_set_enabled (TS_FORMAT_DEB822, sources, FALSE, sources_off);
	assert_set_enabled (TS_FORMAT_DEB822, sources_off, TRUE, sources);

	/* One that is on is turned off like any other. */
	assert_set_enabled (TS_FORMAT_LIST, "deb-src https://e.com/a stable main\n", FALSE,
			    "# deb-src https://e.com/a stable main\n");
	assert_set_enabled (TS_FORMAT_DEB822, "Types: deb-src\n", FALSE, "Types: deb-src\nEnabled: no\n");
}

static void
assert_without (TsFormat format, const char *text, guint index, const char *expected)
{
	g_autoptr(TsFile) file = parse (format, text);
	g_autofree char *changed = ts_file_without (file, index);

	g_assert_cmpstr (changed, ==, expected);
}

static void
test_without (void)
{
	const char *second = strstr (DEBIAN, "\n\n") + 2;
	g_autofree char *first = g_strndup (DEBIAN, strlen (DEBIAN) - strlen (second));

	assert_without (TS_FORMAT_DEB822, DEBIAN, 0, second);
	assert_without (TS_FORMAT_DEB822, DEBIAN, 1, first);
	assert_without (TS_FORMAT_DEB822, EMBEDDED_KEY, 0, NULL);

	assert_without (TS_FORMAT_LIST, LIST, 0, "# deb https://e.com/a stable main\n# a remark\n");
	assert_without (TS_FORMAT_LIST, "# a remark\ndeb https://e.com/a stable main\n", 0, NULL);
}

static gboolean
same_place (const char *uri_a, const char *suite_a, const char *uri_b, const char *suite_b)
{
	g_autofree char *text = g_strdup_printf ("Types: deb\nURIs: %s\nSuites: %s\n\n"
						 "Types: deb\nURIs: %s\nSuites: %s\n",
						 uri_a, suite_a, uri_b, suite_b);
	g_autoptr(TsFile) file = parse (TS_FORMAT_DEB822, text);

	return ts_entry_same_place (entry_at (file, 0), entry_at (file, 1));
}

static void
test_same_place (void)
{
	g_assert_true (same_place ("https://E.com/a", "stable", "https://e.com/a/", "stable"));
	g_assert_true (same_place ("https://e.com", "stable", "HTTPS://e.com/", "stable"));
	g_assert_true (same_place ("https://e.com/a", "/", "https://e.com/a", "/"));
	g_assert_true (same_place ("https://e.com/a https://e.com/b", "one two", "https://e.com/b", "two three"));

	g_assert_false (same_place ("https://e.com/A", "stable", "https://e.com/a", "stable"));
	g_assert_false (same_place ("https://e.com/a", "stable", "https://e.com/a", "testing"));
	g_assert_false (same_place ("https://e.com/a", "stable", "https://e.com/a", "/"));
	g_assert_false (same_place ("https://e.com/a", "stable", "http://e.com/a", "stable"));
}

static gboolean
same_fields (const char *text_a, const char *text_b)
{
	g_autoptr(TsFile) a = parse (TS_FORMAT_DEB822, text_a);
	g_autoptr(TsFile) b = parse (TS_FORMAT_DEB822, text_b);

	return ts_entry_same_fields (entry_at (a, 0), entry_at (b, 0));
}

static void
test_same_fields (void)
{
	const char *text = "X-Tare-Name: E\nTypes: deb\nURIs: https://e.com/a\nSuites: s\nComponents: main extra\n"
			   "Architectures: amd64\nSigned-By: /k.asc\n";
	const struct { const char *from, *to; } differences[] = {
		{ "X-Tare-Name: E\n", "X-Tare-Name: F\n" },
		{ "X-Tare-Name: E\n", "" },
		{ "Types: deb\n", "Types: deb deb-src\n" },
		{ "e.com/a", "e.com/b" },
		{ "Suites: s\n", "Suites: t\n" },
		{ "main extra", "main" },
		{ "amd64", "arm64" },
		{ "/k.asc", "/l.asc" },
		{ "Signed-By: /k.asc\n", "" },
		{ "Types: deb\n", "Types: deb\nTrusted: yes\n" },
	};
	g_autoptr(TsFile) list = parse (TS_FORMAT_LIST, "deb [arch=amd64 signed-by=/k.asc] https://e.com/a s main\n");
	g_autoptr(TsFile) sources = parse (TS_FORMAT_DEB822, "Types: deb\nURIs: https://e.com/a\nSuites: s\nComponents: main\n"
							     "Architectures: amd64\nSigned-By: /k.asc\n");

	g_assert_true (same_fields (text, text));
	g_assert_false (same_fields ("Types: deb\nTrusted: yes\n", "Types: deb\nLanguages: en\n"));

	for (gsize i = 0; i < G_N_ELEMENTS (differences); i++) {
		g_autoptr(GString) changed = g_string_new (text);

		g_assert_cmpuint (g_string_replace (changed, differences[i].from, differences[i].to, 1), ==, 1);
		g_assert_false (same_fields (text, changed->str));
		g_assert_false (same_fields (changed->str, text));
	}

	/* Off, the fields and words in another order, and an address as PackageKit writes it. */
	g_assert_true (same_fields (text,
				    "Enabled: no\nSigned-By: /k.asc\nArchitectures: amd64\nComponents: extra main\n"
				    "Suites: s\nURIs: https://e.com/a/\nTypes: deb\nX-Tare-Name: E\n"));

	g_assert_true (ts_entry_same_fields (entry_at (list, 0), entry_at (sources, 0)));
}

static void
test_malformed (void)
{
	assert_invalid (TS_FORMAT_DEB822, "garbage\nTypes: deb\n");
	assert_invalid (TS_FORMAT_DEB822, "Types: deb\n\ngarbage\n");
	assert_invalid (TS_FORMAT_DEB822, "Types: deb\ngarbage\n");
	assert_invalid (TS_FORMAT_DEB822, " continued\nTypes: deb\n");
	assert_invalid (TS_FORMAT_DEB822, ": deb\nTypes: deb\n");
	assert_invalid (TS_FORMAT_DEB822, "URIs: https://e.com/a\nSuites: stable\n");

	assert_invalid (TS_FORMAT_LIST, "garbage\n");
	assert_invalid (TS_FORMAT_LIST, "rpm https://e.com/a stable main\n");
	assert_invalid (TS_FORMAT_LIST, "deb https://e.com/a\n");
	assert_invalid (TS_FORMAT_LIST, "deb [arch=amd64 https://e.com/a stable main\n");
	assert_invalid (TS_FORMAT_LIST, "deb [trusted] https://e.com/a stable main\n");
}

static void
test_empty (void)
{
	const char *const texts[] = { "", "\n\n", "# a remark\n" };

	for (gsize i = 0; i < G_N_ELEMENTS (texts); i++) {
		g_autoptr(TsFile) sources = parse (TS_FORMAT_DEB822, texts[i]);
		g_autoptr(TsFile) list = parse (TS_FORMAT_LIST, texts[i]);

		g_assert_cmpuint (sources->entries->len, ==, 0);
		g_assert_cmpuint (list->entries->len, ==, 0);
	}
}

static void
test_error_code (void)
{
	g_autoptr(GError) unknown = g_error_new_literal (TS_ERROR, TS_ERROR_UNKNOWN_NAME, "x");
	g_autoptr(GError) no_key = g_error_new_literal (TS_ERROR, TS_ERROR_NO_KEY, "x");
	g_autoptr(GError) failed = g_error_new_literal (TS_ERROR, TS_ERROR_FAILED, "x");
	g_autoptr(GError) other = g_error_new_literal (G_FILE_ERROR, G_FILE_ERROR_NOENT, "x");

	g_assert_cmpstr (ts_error_code (unknown), ==, "unknown-name");
	g_assert_cmpstr (ts_error_code (no_key), ==, "no-key");
	g_assert_cmpstr (ts_error_code (failed), ==, "failed");
	g_assert_cmpstr (ts_error_code (other), ==, "failed");
}

/* A text of up to 8 pieces, each cut from a sample or made of random bytes. */
static char *
random_text (GRand *random)
{
	const char *const samples[] = { DEBIAN, EMBEDDED_KEY, LIST, AWKWARD_SOURCES, AWKWARD_LIST,
					"Enabled: no\n", "Enabled: yes\r\n", "Types: deb\n", "\n\n", "\r\n", "# " };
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

static void
check_written (TsFormat format, const TsEntry *entry)
{
	g_autofree char *text = ts_entry_to_text (entry);
	g_autoptr(TsFile) file = parse (TS_FORMAT_DEB822, text);

	g_assert_cmpuint (file->entries->len, ==, 1);
	g_assert_cmpint (entry_at (file, 0)->enabled, ==, entry->enabled);

	/* A word of a .list file can have spaces inside [], and the other fields are not written. */
	if (format == TS_FORMAT_DEB822 && entry->other_fields[0] == NULL)
		g_assert_true (ts_entry_same_fields (entry, entry_at (file, 0)));
}

static gboolean
has_deb (const TsEntry *entry)
{
	return g_strv_contains ((const char *const *) entry->types, "deb");
}

static void
check_switched (const TsFile *file, gboolean enabled)
{
	g_autofree char *text = ts_file_set_enabled (file, enabled);
	g_autoptr(TsFile) switched = parse (file->format, text);

	g_assert_cmpuint (switched->entries->len, ==, file->entries->len);
	for (guint i = 0; i < file->entries->len; i++) {
		const TsEntry *before = entry_at (file, i);

		g_assert_cmpint (entry_at (switched, i)->enabled, ==, enabled && (before->enabled || has_deb (before)));
		g_assert_true (ts_entry_same_fields (entry_at (switched, i), entry_at (file, i)));
	}
}

/* Off and on again gives the same bytes, when all of it was on, had the type deb, and had no Enabled field. */
static void
check_round_trip (const TsFile *file)
{
	g_autofree char *lower = g_ascii_strdown (file->text, -1);
	g_autofree char *off = NULL;
	g_autofree char *on = NULL;
	g_autoptr(TsFile) switched = NULL;

	for (guint i = 0; i < file->entries->len; i++) {
		if (!entry_at (file, i)->enabled || !has_deb (entry_at (file, i)))
			return;
	}
	if (strstr (lower, "enabled") != NULL)
		return;

	off = ts_file_set_enabled (file, FALSE);
	switched = parse (file->format, off);
	on = ts_file_set_enabled (switched, TRUE);
	g_assert_cmpstr (on, ==, file->text);
}

static void
test_random (void)
{
	g_autoptr(GRand) random = g_rand_new_with_seed (20261230);
	guint entries = 0;

	for (int i = 0; i < 20000; i++) {
		TsFormat format = i % 2 == 0 ? TS_FORMAT_DEB822 : TS_FORMAT_LIST;
		g_autofree char *text = random_text (random);
		g_autoptr(GError) error = NULL;
		g_autoptr(TsFile) file = ts_file_parse (format, text, &error);

		if (file == NULL) {
			g_assert_error (error, TS_ERROR, TS_ERROR_INVALID);
			continue;
		}

		g_assert_no_error (error);
		entries += file->entries->len;
		for (guint j = 0; j < file->entries->len; j++) {
			g_autofree char *rest = ts_file_without (file, j);

			check_written (format, entry_at (file, j));
			if (file->entries->len == 1) {
				g_assert_null (rest);
			} else {
				g_autoptr(TsFile) others = parse (format, rest);

				g_assert_cmpuint (others->entries->len, ==, file->entries->len - 1);
			}
		}
		check_switched (file, FALSE);
		check_switched (file, TRUE);
		check_round_trip (file);
	}

	/* The texts are not so broken that nothing was read. */
	g_assert_cmpuint (entries, >, 1000);
}

int
main (int argc, char **argv)
{
	g_test_init (&argc, &argv, NULL);

	g_test_add_func ("/source/deb822", test_deb822);
	g_test_add_func ("/source/embedded-key", test_embedded_key);
	g_test_add_func ("/source/embedded-key/newline", test_key_newline);
	g_test_add_func ("/source/list", test_list);
	g_test_add_func ("/source/enabled", test_enabled);
	g_test_add_func ("/source/set-enabled", test_set_enabled);
	g_test_add_func ("/source/set-enabled/deb-src", test_set_enabled_deb_src);
	g_test_add_func ("/source/without", test_without);
	g_test_add_func ("/source/same-place", test_same_place);
	g_test_add_func ("/source/same-fields", test_same_fields);
	g_test_add_func ("/source/malformed", test_malformed);
	g_test_add_func ("/source/empty", test_empty);
	g_test_add_func ("/source/error-code", test_error_code);
	g_test_add_func ("/source/random", test_random);

	return g_test_run ();
}

/* SPDX-License-Identifier: MIT */

#include <string.h>

#include "ts-check.h"
#include "ts-error.h"

#define SMALL_LETTERS "abcdefghijklmnopqrstuvwxyz"
#define LETTERS "ABCDEFGHIJKLMNOPQRSTUVWXYZ" SMALL_LETTERS
#define DIGITS "0123456789"

#define KEY_BEGIN "-----BEGIN PGP PUBLIC KEY BLOCK-----"
#define KEY_END "-----END PGP PUBLIC KEY BLOCK-----"

/* The fields that a source added here can have. */
static const char *const known_fields[] = {
	"Types", "URIs", "Suites", "Components", "Architectures", "Signed-By", "X-Tare-Name"
};

/* In characters. */
#define MAX_TITLE 64
#define MAX_NAME 64
#define MAX_REPEATED 60

/* In bytes. The reader of .list files is slow at a very long line with many "[" in it. */
#define MAX_LINE 4096

/* Always gives FALSE, for a caller to return. */
static gboolean
refuse (GError **error, TsError code, const char *reason)
{
	g_set_error_literal (error, TS_ERROR, code, reason);

	return FALSE;
}

/* The same, with a sentence that starts with a part of the input: cut when it is long,
 * and "?" for what cannot be shown. */
static gboolean
refuse_word (GError **error, const char *word, const char *problem)
{
	g_autofree char *valid = g_utf8_make_valid (word, -1);
	g_autoptr(GString) shown = g_string_new (NULL);
	gboolean cut = g_utf8_strlen (valid, -1) > MAX_REPEATED;
	const char *end = cut ? g_utf8_offset_to_pointer (valid, MAX_REPEATED - 1) : valid + strlen (valid);

	for (const char *c = valid; c < end; c = g_utf8_next_char (c)) {
		gunichar character = g_utf8_get_char (c);

		g_string_append_unichar (shown, g_unichar_isprint (character) ? character : '?');
	}

	g_set_error (error, TS_ERROR, TS_ERROR_INVALID, "“%s%s” %s", shown->str, cut ? "…" : "", problem);

	return FALSE;
}

static gboolean
has_only (const char *text, const char *characters)
{
	return text[strspn (text, characters)] == '\0';
}

static gboolean
is_suite (const char *word)
{
	return g_str_equal (word, "/") || g_str_equal (word, "./") ||
	       (g_ascii_isalnum (*word) && has_only (word, LETTERS DIGITS "._~/+-"));
}

static gboolean
is_component (const char *word)
{
	return g_ascii_isalnum (*word) && has_only (word, LETTERS DIGITS "._/+-");
}

static gboolean
is_architecture (const char *word)
{
	return *word != '\0' && has_only (word, SMALL_LETTERS DIGITS "-");
}

static gboolean
check_address (const char *uri, GError **error)
{
	const char *host = NULL;

	if (g_str_has_prefix (uri, "https://"))
		host = uri + strlen ("https://");
	else if (g_str_has_prefix (uri, "http://"))
		host = uri + strlen ("http://");

	/* First, so that no message repeats a password. */
	if (strchr (uri, '@') != NULL)
		return refuse (error, TS_ERROR_INVALID, "The address must not have an “@”, a user name or a password in it.");
	if (host == NULL || !(g_ascii_isalnum (*host) || *host == '['))
		return refuse_word (error, uri, "is not an address that starts with https:// or http:// and a computer's name.");

	for (const char *c = uri; *c != '\0'; c++) {
		if (!g_ascii_isgraph (*c) || *c == '$')
			return refuse_word (error, uri, "has a character that an address cannot have.");
	}

	return TRUE;
}

static gboolean
check_title (const char *title, GError **error)
{
	if (g_utf8_strlen (title, -1) > MAX_TITLE)
		return refuse (error, TS_ERROR_INVALID, "The name to show (X-Tare-Name) must have at most 64 characters.");

	for (const char *c = title; *c != '\0'; c = g_utf8_next_char (c)) {
		gunichar character = g_utf8_get_char (c);
		GUnicodeType type = g_unichar_type (character);

		if (!g_unichar_isprint (character) ||
		    type == G_UNICODE_LINE_SEPARATOR || type == G_UNICODE_PARAGRAPH_SEPARATOR)
			return refuse (error, TS_ERROR_INVALID,
				       "The name to show (X-Tare-Name) must be one line, with no characters that cannot be seen.");
	}

	return TRUE;
}

/* A line such as "Comment: made by an example". */
static gboolean
is_key_header (const char *line)
{
	const char *colon = line + strspn (line, LETTERS);

	if (colon == line || *colon != ':')
		return FALSE;

	for (const char *c = colon; *c != '\0'; c++) {
		if (!g_ascii_isprint (*c))
			return FALSE;
	}

	return TRUE;
}

/* Whether the text is one armored public key and nothing else. Only gpg can tell if the key is good. */
static gboolean
check_key (const char *key, GError **error)
{
	g_auto(GStrv) lines = g_strsplit (key, "\n", -1);
	guint last = g_strv_length (lines) - 1;
	gboolean has_body = FALSE;
	guint i = 1;

	if (strstr (key, "PRIVATE KEY") != NULL)
		return refuse (error, TS_ERROR_BAD_KEY,
			       "This is a private key, which its owner must keep secret: use the public key.");

	if (last == 0 || !g_str_equal (lines[0], KEY_BEGIN) || !g_str_equal (lines[last], KEY_END))
		goto broken;

	while (i < last && is_key_header (lines[i]))
		i++;
	if (*lines[i] != '\0')
		goto broken;

	for (; i < last; i++) {
		if (!has_only (lines[i], LETTERS DIGITS "+/="))
			goto broken;
		if (*lines[i] != '\0')
			has_body = TRUE;
	}
	if (has_body)
		return TRUE;

broken:
	return refuse (error, TS_ERROR_BAD_KEY,
		       "The key must be one whole public key, from its line with BEGIN to its line with END.");
}

/* What the loose and the strict reader both ask of a source. The signed_by is up to them. */
static gboolean
check_entry (const TsEntry *entry, GError **error)
{
	if (entry->other_fields[0] != NULL)
		return refuse_word (error, entry->other_fields[0], "is an option that a source added here cannot have.");
	if (!entry->enabled)
		return refuse (error, TS_ERROR_INVALID, "The source is turned off: leave out the line with Enabled.");

	if (g_strv_length (entry->types) != 1 || !g_str_equal (entry->types[0], "deb"))
		return refuse (error, TS_ERROR_INVALID, "The source must have the type deb and no other.");

	if (g_strv_length (entry->uris) != 1)
		return refuse (error, TS_ERROR_INVALID, "The source must have one address (URIs), no more and no less.");
	if (!check_address (entry->uris[0], error))
		return FALSE;

	if (g_strv_length (entry->suites) != 1)
		return refuse (error, TS_ERROR_INVALID, "The source must have one version (Suites), no more and no less.");
	if (!is_suite (entry->suites[0]))
		return refuse_word (error, entry->suites[0], "cannot be the version (suite) of a source.");

	for (gsize i = 0; entry->components[i] != NULL; i++) {
		if (!is_component (entry->components[i]))
			return refuse_word (error, entry->components[i], "cannot be a section (component) of a source.");
	}
	if (g_str_has_suffix (entry->suites[0], "/")) {
		if (entry->components[0] != NULL)
			return refuse (error, TS_ERROR_INVALID, "A version that ends in “/” cannot have a section (component).");
	} else if (entry->components[0] == NULL) {
		return refuse (error, TS_ERROR_INVALID, "The source needs a section (component) after its version, such as main.");
	}

	for (gsize i = 0; entry->architectures[i] != NULL; i++) {
		if (!is_architecture (entry->architectures[i]))
			return refuse_word (error, entry->architectures[i], "cannot be the architecture of a source.");
	}

	return entry->title == NULL || check_title (entry->title, error);
}

/* How many lines of the text start a field with this name. */
static guint
count_fields (const char *text, const char *name)
{
	gsize length = strlen (name);
	guint count = 0;

	for (const char *line = text; line != NULL; line = strchr (line, '\n')) {
		if (*line == '\n')
			line++;
		if (g_ascii_strncasecmp (line, name, length) == 0) {
			const char *end = line + length;

			while (*end != '\n' && g_ascii_isspace (*end))
				end++;
			if (*end == ':')
				count++;
		}
	}

	return count;
}

TsEntry *
ts_check_strict (const char *text, gssize length, GError **error)
{
	g_autofree char *copy = NULL;
	g_autoptr(TsFile) file = NULL;
	const TsEntry *entry;
	gsize size;

	/* An empty GBytes has no text at all. */
	if (text == NULL)
		text = "";
	size = length < 0 ? strlen (text) : (gsize) length;

	if (size > TS_MAX_INPUT) {
		refuse (error, TS_ERROR_INVALID, "The text is too long to be a source.");
		return NULL;
	}
	/* A NUL is not valid either. */
	if (!g_utf8_validate (text, size, NULL)) {
		refuse (error, TS_ERROR_INVALID, "This is not plain text.");
		return NULL;
	}

	copy = g_strndup (text, size);
	file = ts_file_parse (TS_FORMAT_DEB822, copy, error);
	if (file == NULL)
		return NULL;
	if (file->entries->len != 1) {
		refuse (error, TS_ERROR_INVALID, "The text must have one source, no more and no less.");
		return NULL;
	}

	/* Also one that says yes, which is not in other_fields. */
	if (count_fields (copy, "Enabled") > 0) {
		refuse_word (error, "Enabled", "is an option that a source added here cannot have.");
		return NULL;
	}

	entry = g_ptr_array_index (file->entries, 0);
	if (!check_entry (entry, error))
		return NULL;

	/* The last of them would count, and a person may have looked at the first. */
	for (gsize i = 0; i < G_N_ELEMENTS (known_fields); i++) {
		if (count_fields (copy, known_fields[i]) > 1) {
			refuse_word (error, known_fields[i], "is there more than once.");
			return NULL;
		}
	}

	if (entry->signed_by == NULL) {
		refuse (error, TS_ERROR_NO_KEY, "The source needs its maker's signing key.");
		return NULL;
	}
	if (strstr (entry->signed_by, "-----BEGIN") == NULL) {
		refuse (error, TS_ERROR_INVALID, "Signed-By must have the key itself, and not the name of a file.");
		return NULL;
	}
	if (!check_key (entry->signed_by, error))
		return NULL;

	return g_ptr_array_steal_index (file->entries, 0);
}

/* The text with plain spaces and line ends, and none around it. What a web page adds is often not visible. */
static char *
clean_text (const char *text, GError **error)
{
	g_autoptr(GString) clean = g_string_new (NULL);

	for (const char *c = text; *c != '\0'; c = g_utf8_next_char (c)) {
		gunichar character = g_utf8_get_char (c);

		if (character >= 0x2018 && character <= 0x201f) {
			refuse (error, TS_ERROR_INVALID, "The text has curly quotes, which a source cannot have: leave them out.");
			return NULL;
		}

		/* 0xfeff is a no-break space with no width, which some editors put before a text. */
		if (character == '\t' || character == 0xfeff || g_unichar_type (character) == G_UNICODE_SPACE_SEPARATOR) {
			g_string_append_c (clean, ' ');
		} else if (character == '\r' && c[1] == '\n') {
			continue;
		} else if (character == '\n' || g_unichar_isprint (character)) {
			g_string_append_unichar (clean, character);
		} else {
			refuse (error, TS_ERROR_INVALID,
				"The text has a character that cannot be seen: type the line instead of pasting it.");
			return NULL;
		}
	}

	return g_strstrip (g_string_free (g_steal_pointer (&clean), FALSE));
}

/* Puts this computer's values in place of the commands that makers write in their lines.
 * Nothing is ever run, and any other command is refused. */
static char *
replace_commands (const char *text, const TsHost *host, GError **error)
{
	const struct { const char *command; const char *value; } known[] = {
		{ "$(dpkg --print-architecture)", host->architecture },
		{ "$(. /etc/os-release && echo \"$VERSION_CODENAME\")", host->codename },
		{ "$(. /etc/os-release && echo $VERSION_CODENAME)", host->codename },
		{ "$(lsb_release -cs)", host->codename },
	};
	g_autoptr(GString) replaced = g_string_new (text);
	const char *command;

	for (gsize i = 0; i < G_N_ELEMENTS (known); i++) {
		if (known[i].value != NULL)
			g_string_replace (replaced, known[i].command, known[i].value, 0);
	}

	command = strpbrk (replaced->str, "$`");
	if (command != NULL) {
		const char *end = NULL;
		g_autofree char *word = NULL;

		if (*command == '`')
			end = strchr (command + 1, '`');
		else if (command[1] == '(')
			end = strchr (command, ')');
		word = g_strndup (command, end != NULL ? (gsize) (end + 1 - command) : strcspn (command, " \n"));

		refuse_word (error, word, "is for a terminal to fill in: put the value itself in its place.");
		return NULL;
	}

	return g_string_free (g_steal_pointer (&replaced), FALSE);
}

/* The one entry that is on, taken out of the file. Makers often add another one as a comment. */
static TsEntry *
take_entry (TsFile *file, const char *none, GError **error)
{
	guint found = file->entries->len;

	for (guint i = 0; i < file->entries->len; i++) {
		const TsEntry *entry = g_ptr_array_index (file->entries, i);

		if (!entry->enabled)
			continue;
		if (found < file->entries->len) {
			refuse (error, TS_ERROR_INVALID, "Paste only one source at a time.");
			return NULL;
		}
		found = i;
	}

	if (found == file->entries->len) {
		refuse (error, TS_ERROR_INVALID, none);
		return NULL;
	}

	return g_ptr_array_steal_index (file->entries, found);
}

static TsEntry *
read_line (const char *text, GError **error)
{
	const char *only_deb = "Paste only the part that starts with deb.";
	g_autoptr(TsFile) file = NULL;
	TsEntry *entry;

	if (strlen (text) > MAX_LINE) {
		refuse (error, TS_ERROR_INVALID, "The text is too long to be a source.");
		return NULL;
	}

	file = ts_file_parse (TS_FORMAT_LIST, text, NULL);
	if (file == NULL) {
		if (strchr (text, '\n') == NULL && (g_str_has_prefix (text, "deb ") || g_str_has_prefix (text, "deb-src ")))
			refuse (error, TS_ERROR_INVALID, "The line needs an address, a version and a section after deb, "
				"such as “deb https://example.com/apt stable main”.");
		else
			refuse (error, TS_ERROR_INVALID, only_deb);
		return NULL;
	}

	entry = take_entry (file, only_deb, error);

	/* It names a file that is not on this computer. */
	if (entry != NULL)
		g_clear_pointer (&entry->signed_by, g_free);

	return entry;
}

static TsEntry *
read_block (const char *text, GError **error)
{
	g_autoptr(TsFile) file = ts_file_parse (TS_FORMAT_DEB822, text, NULL);
	g_autoptr(TsEntry) entry = NULL;

	if (file == NULL) {
		refuse (error, TS_ERROR_INVALID, "Paste the whole block, from the line with Types to its last line, and nothing else.");
		return NULL;
	}

	entry = take_entry (file, "The source is turned off: leave out the line with Enabled.", error);
	if (entry == NULL)
		return NULL;

	if (entry->signed_by != NULL && strstr (entry->signed_by, "-----BEGIN") == NULL)
		g_clear_pointer (&entry->signed_by, g_free);
	if (entry->signed_by != NULL && !check_key (entry->signed_by, error))
		return NULL;

	return g_steal_pointer (&entry);
}

static TsEntry *
read_address (const char *address, const char *suite, const char *const *components, GError **error)
{
	g_autoptr(TsEntry) entry = NULL;

	if (!check_address (address, error))
		return NULL;
	if (suite == NULL || *suite == '\0') {
		refuse (error, TS_ERROR_NO_SUITE, "This is only an address: fill in the version too, such as stable.");
		return NULL;
	}

	entry = g_new0 (TsEntry, 1);
	entry->types = g_strdupv ((char *[]) { (char *) "deb", NULL });
	entry->uris = g_strdupv ((char *[]) { (char *) address, NULL });
	entry->suites = g_strdupv ((char *[]) { (char *) suite, NULL });
	entry->components = components != NULL ? g_strdupv ((char **) components) : g_new0 (char *, 1);
	entry->architectures = g_new0 (char *, 1);
	entry->other_fields = g_new0 (char *, 1);
	entry->enabled = TRUE;

	return g_steal_pointer (&entry);
}

/* Leaves only deb. The source code of the packages is of no use to the store. */
static gboolean
drop_deb_src (TsEntry *entry, GError **error)
{
	gboolean has_deb = FALSE;

	for (gsize i = 0; entry->types[i] != NULL; i++) {
		if (g_str_equal (entry->types[i], "deb"))
			has_deb = TRUE;
		else if (!g_str_equal (entry->types[i], "deb-src"))
			return refuse_word (error, entry->types[i], "is not a type of source: it must be deb.");
	}
	if (!has_deb)
		return refuse (error, TS_ERROR_INVALID, "A source of type deb-src has no apps: paste the one of type deb.");

	g_strfreev (entry->types);
	entry->types = g_strdupv ((char *[]) { (char *) "deb", NULL });

	return TRUE;
}

static gboolean
is_block (const char *text)
{
	for (gsize i = 0; i < G_N_ELEMENTS (known_fields); i++) {
		if (count_fields (text, known_fields[i]) > 0)
			return TRUE;
	}

	return FALSE;
}

TsEntry *
ts_check_loose (const char *text, const char *suite, const char *const *components, const TsHost *host, GError **error)
{
	g_autofree char *clean = NULL;
	g_autofree char *source = NULL;
	g_autoptr(TsEntry) entry = NULL;

	if (text == NULL)
		text = "";
	if (strlen (text) > TS_MAX_INPUT) {
		refuse (error, TS_ERROR_INVALID, "The text is too long to be a source.");
		return NULL;
	}
	if (!g_utf8_validate (text, -1, NULL)) {
		refuse (error, TS_ERROR_INVALID, "This is not plain text.");
		return NULL;
	}

	clean = clean_text (text, error);
	if (clean == NULL)
		return NULL;
	if (*clean == '\0') {
		refuse (error, TS_ERROR_INVALID, "Paste the line that starts with deb, or the repository's address.");
		return NULL;
	}

	source = replace_commands (clean, host, error);
	if (source == NULL)
		return NULL;

	if (is_block (source))
		entry = read_block (source, error);
	else if (strpbrk (source, " \n") != NULL)
		entry = read_line (source, error);
	else
		entry = read_address (source, suite, components, error);

	if (entry == NULL || !drop_deb_src (entry, error) || !check_entry (entry, error))
		return NULL;

	return g_steal_pointer (&entry);
}

static gboolean
is_reserved (const char *name)
{
	return g_str_equal (name, "debian") || g_str_equal (name, "tare");
}

gboolean
ts_check_name (const char *name, GError **error)
{
	if (*name == '\0' || *name == '-' || !has_only (name, SMALL_LETTERS DIGITS "-"))
		return refuse (error, TS_ERROR_INVALID,
			       "The name can only have small letters, digits and hyphens, and cannot start with a hyphen.");
	if (strlen (name) > MAX_NAME)
		return refuse (error, TS_ERROR_INVALID, "The name must have at most 64 characters.");
	if (is_reserved (name))
		return refuse (error, TS_ERROR_INVALID, "The names debian and tare belong to the system: choose another name.");

	return TRUE;
}

/* The start of a name, with no hyphen at its end. */
static char *
cut_name (const char *name, gsize length)
{
	char *start = g_strndup (name, length);

	for (gsize end = strlen (start); end > 0 && start[end - 1] == '-'; end--)
		start[end - 1] = '\0';

	return start;
}

char *
ts_check_suggest_name (const char *uri, const char *const *taken)
{
	const char *scheme_end = strstr (uri, "://");
	const char *host = scheme_end != NULL ? scheme_end + 3 : uri;
	const char *host_end = host + strcspn (host, "/?#");
	const char *user = g_strrstr_len (host, host_end - host, "@");
	g_autoptr(GString) words = g_string_new (NULL);
	g_autofree char *base = NULL;
	char *name;

	if (user != NULL)
		host = user + 1;

	for (const char *c = host; c < host_end && *c != ':'; c++) {
		if (g_ascii_isalnum (*c))
			g_string_append_c (words, g_ascii_tolower (*c));
		else if (words->len > 0 && words->str[words->len - 1] != '-')
			g_string_append_c (words, '-');
	}
	if (words->len == 0)
		g_string_assign (words, "repository");

	base = cut_name (words->str, MAX_NAME);
	name = g_strdup (base);

	for (guint number = 2; is_reserved (name) || (taken != NULL && g_strv_contains (taken, name)); number++) {
		g_autofree char *suffix = g_strdup_printf ("-%u", number);
		g_autofree char *start = cut_name (base, MAX_NAME - strlen (suffix));

		g_free (name);
		name = g_strconcat (start, suffix, NULL);
	}

	return name;
}

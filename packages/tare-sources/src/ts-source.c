/* SPDX-License-Identifier: MIT */

#include <string.h>

#include "ts-error.h"
#include "ts-source.h"

#define DISABLED_LINE "Enabled: no"

/* A line of the text. What ends it is between end and next. */
typedef struct {
	gsize	start;
	gsize	end;
	gsize	next;
} TsLine;

/* A field of a stanza, with the lines that continue it. */
typedef struct {
	gsize	start;
	gsize	value;		/* after the colon */
	gsize	end;		/* of the last line, without what ends it */
	gsize	next;		/* the line after the field */
} TsField;

typedef struct {
	gsize	start;
	gsize	next;		/* the line after the entry */
	/* only in a .sources file */
	TsField	types;
	TsField	enabled;	/* the last, which is the one apt reads */
	guint	n_enabled;
} TsSpan;

static TsLine
line_at (const char *text, gsize start)
{
	TsLine line = { .start = start, .end = start + strcspn (text + start, "\n") };

	line.next = line.end + (text[line.end] == '\n' ? 1 : 0);
	while (line.end > line.start && text[line.end - 1] == '\r')
		line.end--;

	return line;
}

static void
set_invalid (GError **error, const char *text, gsize position, const char *problem)
{
	guint number = 1;

	for (gsize i = 0; i < position; i++) {
		if (text[i] == '\n')
			number++;
	}

	g_set_error (error, TS_ERROR, TS_ERROR_INVALID, "Line %u: %s", number, problem);
}

static TsEntry *
entry_new (void)
{
	TsEntry *entry = g_new0 (TsEntry, 1);

	entry->types = g_new0 (char *, 1);
	entry->uris = g_new0 (char *, 1);
	entry->suites = g_new0 (char *, 1);
	entry->components = g_new0 (char *, 1);
	entry->architectures = g_new0 (char *, 1);
	entry->other_fields = g_new0 (char *, 1);
	entry->enabled = TRUE;

	return entry;
}

void
ts_entry_free (TsEntry *entry)
{
	if (entry == NULL)
		return;

	g_strfreev (entry->types);
	g_strfreev (entry->uris);
	g_strfreev (entry->suites);
	g_strfreev (entry->components);
	g_strfreev (entry->architectures);
	g_strfreev (entry->other_fields);
	g_free (entry->signed_by);
	g_free (entry->title);
	g_free (entry);
}

void
ts_file_free (TsFile *file)
{
	if (file == NULL)
		return;

	g_free (file->text);
	g_ptr_array_unref (file->entries);
	g_array_unref (file->spans);
	g_free (file);
}

static void
take_words (GStrv *words, GStrv value)
{
	g_strfreev (*words);
	*words = value;
}

static void
take_text (char **text, char *value)
{
	g_free (*text);
	*text = value;
}

/* The words of a text, without the empty ones that g_strsplit_set() gives. */
static GStrv
split_words (const char *text, const char *separators)
{
	g_auto(GStrv) parts = g_strsplit_set (text, separators, -1);
	g_autoptr(GStrvBuilder) words = g_strv_builder_new ();

	for (gsize i = 0; parts[i] != NULL; i++) {
		if (*parts[i] != '\0')
			g_strv_builder_add (words, parts[i]);
	}

	return g_strv_builder_end (words);
}

static GStrv
one_word (const char *word)
{
	GStrv words = g_new0 (char *, 2);

	words[0] = g_strdup (word);

	return words;
}

/* The text of a value: no indent, and a line of "." is an empty one. NULL for an empty text. */
static char *
decode_text (const char *value)
{
	g_auto(GStrv) lines = g_strsplit (value, "\n", -1);
	g_autofree char *text = NULL;

	for (gsize i = 0; lines[i] != NULL; i++) {
		g_strstrip (lines[i]);
		if (g_str_equal (lines[i], "."))
			*lines[i] = '\0';
	}

	text = g_strjoinv ("\n", lines);
	g_strstrip (text);

	return *text != '\0' ? g_steal_pointer (&text) : NULL;
}

/* apt takes any other word than these as true, but for a zero written in another way, such as 00 or 0x0. */
static gboolean
is_false (const char *value)
{
	const char *const words[] = { "no", "false", "0", "off", "without", "disable" };
	g_autofree char *word = g_strstrip (g_strdup (value));
	char *end = NULL;

	for (gsize i = 0; i < G_N_ELEMENTS (words); i++) {
		if (g_ascii_strcasecmp (word, words[i]) == 0)
			return TRUE;
	}

	return *word != '\0' && g_ascii_strtoll (word, &end, 0) == 0 && *end == '\0';
}

/* The last of two fields with the same name counts, as in apt. */
static void
set_field (TsEntry *entry, TsSpan *span, const TsField *field, const char *name, const char *value, GStrvBuilder *others)
{
	const struct { const char *name; GStrv *words; } lists[] = {
		{ "Types", &entry->types },
		{ "URIs", &entry->uris },
		{ "Suites", &entry->suites },
		{ "Components", &entry->components },
		{ "Architectures", &entry->architectures },
	};

	for (gsize i = 0; i < G_N_ELEMENTS (lists); i++) {
		if (g_ascii_strcasecmp (name, lists[i].name) == 0) {
			take_words (lists[i].words, split_words (value, " \t\n\r\f"));
			if (lists[i].words == &entry->types)
				span->types = *field;
			return;
		}
	}

	if (g_ascii_strcasecmp (name, "Signed-By") == 0) {
		take_text (&entry->signed_by, decode_text (value));
	} else if (g_ascii_strcasecmp (name, "X-Tare-Name") == 0) {
		take_text (&entry->title, decode_text (value));
	} else if (g_ascii_strcasecmp (name, "Enabled") == 0) {
		entry->enabled = !is_false (value);
		span->enabled = *field;
		span->n_enabled++;
	} else {
		g_strv_builder_add (others, name);
	}
}

/* Reads the stanza from span->start to span->next, which has no empty line. */
static TsEntry *
parse_stanza (const char *text, TsSpan *span, GError **error)
{
	g_autoptr(TsEntry) entry = entry_new ();
	g_autoptr(GStrvBuilder) others = g_strv_builder_new ();
	gsize position = span->start;

	while (position < span->next) {
		TsLine line = line_at (text, position);
		const char *colon = memchr (text + line.start, ':', line.end - line.start);
		g_autoptr(GString) value = NULL;
		g_autofree char *name = NULL;
		TsField field;

		position = line.next;
		if (text[line.start] == '#')
			continue;

		if (colon != NULL)
			name = g_strchomp (g_strndup (text + line.start, colon - (text + line.start)));
		if (name == NULL || *name == '\0' || g_ascii_isspace (*name)) {
			set_invalid (error, text, line.start, "this is not a field of a source");
			return NULL;
		}

		field.start = line.start;
		field.value = colon + 1 - text;
		field.end = line.end;
		field.next = line.next;
		value = g_string_new_len (text + field.value, field.end - field.value);

		/* A comment can stand between the lines of a value. */
		while (position < span->next && strchr (" \t#", text[position]) != NULL) {
			line = line_at (text, position);
			position = line.next;
			if (text[line.start] == '#')
				continue;

			g_string_append_c (value, '\n');
			g_string_append_len (value, text + line.start, line.end - line.start);
			field.end = line.end;
			field.next = line.next;
		}

		set_field (entry, span, &field, name, value->str, others);
	}

	if (span->types.next == 0) {
		set_invalid (error, text, span->start, "the source that starts here has no Types field");
		return NULL;
	}

	take_words (&entry->other_fields, g_strv_builder_end (others));

	return g_steal_pointer (&entry);
}

static gboolean
parse_deb822 (TsFile *file, GError **error)
{
	const char *text = file->text;
	gsize position = 0;

	while (text[position] != '\0') {
		TsSpan span = { .start = position };
		gboolean has_fields = FALSE;
		TsEntry *entry;
		TsLine line;

		for (line = line_at (text, position); line.end > line.start; line = line_at (text, line.next)) {
			if (text[line.start] != '#')
				has_fields = TRUE;
			span.next = line.next;
		}

		/* Past the empty line. At the end of the text there is none, and this changes nothing. */
		position = line.next;
		if (!has_fields)
			continue;

		entry = parse_stanza (text, &span, error);
		if (entry == NULL)
			return FALSE;

		g_ptr_array_add (file->entries, entry);
		g_array_append_val (file->spans, span);
	}

	return TRUE;
}

/* The next word of a one-line source, or NULL. Spaces and "#" inside [] are part of the word;
 * any other "#" starts a comment. */
static char *
next_word (const char **rest)
{
	const char *start = *rest;
	const char *end;

	while (g_ascii_isspace (*start))
		start++;

	for (end = start; *end != '\0' && *end != '#' && !g_ascii_isspace (*end); end++) {
		const char *close = *end == '[' ? strchr (end, ']') : NULL;

		if (close != NULL)
			end = close;
	}

	*rest = end;

	return end > start ? g_strndup (start, end - start) : NULL;
}

/* Reads "[arch=amd64,arm64 signed-by=/path]". */
static gboolean
parse_options (TsEntry *entry, const char *word)
{
	g_autoptr(GStrvBuilder) others = g_strv_builder_new ();
	g_autofree char *inside = NULL;
	g_auto(GStrv) options = NULL;

	if (!g_str_has_suffix (word, "]"))
		return FALSE;

	inside = g_strndup (word + 1, strlen (word) - 2);
	options = split_words (inside, " \t\r\f");

	for (gsize i = 0; options[i] != NULL; i++) {
		char *value = strchr (options[i], '=');

		if (value == NULL || value == options[i])
			return FALSE;
		*value++ = '\0';

		if (g_str_equal (options[i], "arch"))
			take_words (&entry->architectures, split_words (value, ","));
		else if (g_str_equal (options[i], "signed-by"))
			take_text (&entry->signed_by, *value != '\0' ? g_strdup (value) : NULL);
		else
			g_strv_builder_add (others, options[i]);
	}

	take_words (&entry->other_fields, g_strv_builder_end (others));

	return TRUE;
}

/* Reads "deb [options] uri suite component…", or gives NULL. */
static TsEntry *
parse_one_line (const char *line)
{
	g_autoptr(TsEntry) entry = entry_new ();
	g_autoptr(GStrvBuilder) components = g_strv_builder_new ();
	g_autofree char *type = next_word (&line);
	g_autofree char *uri = NULL;
	g_autofree char *suite = NULL;

	if (g_strcmp0 (type, "deb") != 0 && g_strcmp0 (type, "deb-src") != 0)
		return NULL;

	uri = next_word (&line);
	if (uri != NULL && *uri == '[') {
		if (!parse_options (entry, uri))
			return NULL;
		g_free (uri);
		uri = next_word (&line);
	}

	/* The colon tells a source that is commented out from a remark that starts with "deb". */
	suite = next_word (&line);
	if (uri == NULL || strchr (uri, ':') == NULL || suite == NULL)
		return NULL;

	for (;;) {
		g_autofree char *component = next_word (&line);

		if (component == NULL)
			break;
		g_strv_builder_add (components, component);
	}

	take_words (&entry->types, one_word (type));
	take_words (&entry->uris, one_word (uri));
	take_words (&entry->suites, one_word (suite));
	take_words (&entry->components, g_strv_builder_end (components));

	return g_steal_pointer (&entry);
}

static gboolean
parse_list (TsFile *file, GError **error)
{
	const char *text = file->text;
	TsLine line;

	for (gsize position = 0; text[position] != '\0'; position = line.next) {
		g_autofree char *content = NULL;
		TsSpan span = { 0 };
		TsEntry *entry;
		gboolean enabled;

		line = line_at (text, position);
		content = g_strstrip (g_strndup (text + line.start, line.end - line.start));
		if (*content == '\0')
			continue;

		enabled = *content != '#';
		entry = parse_one_line (enabled ? content : content + 1);
		if (entry == NULL && !enabled)
			continue;	/* a remark */
		if (entry == NULL) {
			set_invalid (error, text, line.start, "this is not a source of the form “deb address suite component”");
			return FALSE;
		}

		entry->enabled = enabled;
		span.start = line.start;
		span.next = line.next;
		g_ptr_array_add (file->entries, entry);
		g_array_append_val (file->spans, span);
	}

	return TRUE;
}

TsFile *
ts_file_parse (TsFormat format, const char *text, GError **error)
{
	g_autoptr(TsFile) file = g_new0 (TsFile, 1);
	gboolean parsed;

	file->format = format;
	file->text = g_strdup (text);
	file->entries = g_ptr_array_new_with_free_func ((GDestroyNotify) ts_entry_free);
	file->spans = g_array_new (FALSE, FALSE, sizeof (TsSpan));

	if (format == TS_FORMAT_LIST)
		parsed = parse_list (file, error);
	else
		parsed = parse_deb822 (file, error);

	return parsed ? g_steal_pointer (&file) : NULL;
}

/* What ends the lines of the text: that of the line given, or of the first when that one has none. */
static char *
line_ending (const char *text, gsize end, gsize next)
{
	if (next == end || text[next - 1] != '\n') {
		TsLine first = line_at (text, 0);

		end = first.end;
		next = first.next;
	}
	if (next == end || text[next - 1] != '\n')
		return g_strdup ("\n");

	return g_strndup (text + end, next - end);
}

/* Whether the Enabled field is the line that turn_stanza_off() puts after Types. */
static gboolean
is_own_line (const char *text, const TsSpan *span)
{
	const TsField *field = &span->enabled;

	return span->n_enabled == 1 &&
	       field->start == span->types.next &&
	       field->end - field->start == strlen (DISABLED_LINE) &&
	       strncmp (text + field->start, DISABLED_LINE, strlen (DISABLED_LINE)) == 0;
}

/* Appends the text from *done to from, and then with in place of what is between from and to. */
static void
replace_part (GString *out, const char *text, gsize *done, gsize from, gsize to, const char *with)
{
	g_string_append_len (out, text + *done, from - *done);
	g_string_append (out, with);
	*done = to;
}

static void
turn_stanza_off (GString *out, const char *text, gsize *done, const TsSpan *span)
{
	g_autofree char *ending = NULL;
	g_autofree char *line = NULL;

	if (span->n_enabled > 0) {
		replace_part (out, text, done, span->enabled.value, span->enabled.end, " no");
		return;
	}

	/* The line goes before what ends the Types field, so that this also works at the end of
	 * a text without a last newline, and taking it out gives back the same bytes. */
	ending = line_ending (text, span->types.end, span->types.next);
	line = g_strconcat (ending, DISABLED_LINE, NULL);
	replace_part (out, text, done, span->types.end, span->types.end, line);
}

static void
turn_stanza_on (GString *out, const char *text, gsize *done, const TsSpan *span)
{
	if (is_own_line (text, span))
		replace_part (out, text, done, span->types.end, span->enabled.end, "");
	else
		replace_part (out, text, done, span->enabled.value, span->enabled.end, " yes");
}

static void
turn_line_on (GString *out, const char *text, gsize *done, const TsSpan *span)
{
	gsize hash = span->start + strcspn (text + span->start, "#");

	replace_part (out, text, done, hash, hash + (text[hash + 1] == ' ' ? 2 : 1), "");
}

char *
ts_file_set_enabled (const TsFile *file, gboolean enabled)
{
	GString *out = g_string_new (NULL);
	gsize done = 0;

	for (guint i = 0; i < file->entries->len; i++) {
		const TsEntry *entry = g_ptr_array_index (file->entries, i);
		const TsSpan *span = &g_array_index (file->spans, TsSpan, i);

		if (!entry->enabled == !enabled)
			continue;

		/* Many makers have no source index, and apt fails at one that is missing. */
		if (enabled && !g_strv_contains ((const char *const *) entry->types, "deb"))
			continue;

		if (file->format == TS_FORMAT_LIST && enabled)
			turn_line_on (out, file->text, &done, span);
		else if (file->format == TS_FORMAT_LIST)
			replace_part (out, file->text, &done, span->start, span->start, "# ");
		else if (enabled)
			turn_stanza_on (out, file->text, &done, span);
		else
			turn_stanza_off (out, file->text, &done, span);
	}

	g_string_append (out, file->text + done);

	return g_string_free (out, FALSE);
}

char *
ts_file_without (const TsFile *file, guint index)
{
	const TsSpan *span;
	GString *out;
	gsize next;

	g_return_val_if_fail (index < file->entries->len, NULL);

	if (file->entries->len == 1)
		return NULL;

	span = &g_array_index (file->spans, TsSpan, index);
	next = span->next;

	/* The empty lines after a stanza go with it. */
	while (file->format == TS_FORMAT_DEB822 && file->text[next] != '\0') {
		TsLine line = line_at (file->text, next);

		if (line.end > line.start)
			break;
		next = line.next;
	}

	out = g_string_new_len (file->text, span->start);
	g_string_append (out, file->text + next);

	return g_string_free (out, FALSE);
}

static void
append_words (GString *out, const char *name, GStrv words)
{
	g_autofree char *value = g_strjoinv (" ", words);

	g_string_append_printf (out, "%s:%s%s\n", name, *value != '\0' ? " " : "", value);
}

/* The opposite of decode_text(): a text of more lines starts below the name, each line indented. */
static void
append_text (GString *out, const char *name, const char *text)
{
	g_autofree char *trimmed = g_strstrip (g_strdup (text));
	g_auto(GStrv) lines = g_strsplit (trimmed, "\n", -1);

	if (*trimmed == '\0')
		return;

	if (lines[1] == NULL) {
		g_string_append_printf (out, "%s: %s\n", name, trimmed);
		return;
	}

	g_string_append_printf (out, "%s:\n", name);
	for (gsize i = 0; lines[i] != NULL; i++) {
		g_strstrip (lines[i]);
		g_string_append_printf (out, " %s\n", *lines[i] != '\0' ? lines[i] : ".");
	}
}

char *
ts_entry_to_text (const TsEntry *entry)
{
	GString *out = g_string_new (NULL);

	if (entry->title != NULL)
		append_text (out, "X-Tare-Name", entry->title);
	append_words (out, "Types", entry->types);
	if (!entry->enabled)
		g_string_append (out, DISABLED_LINE "\n");
	append_words (out, "URIs", entry->uris);
	append_words (out, "Suites", entry->suites);
	if (entry->components[0] != NULL)
		append_words (out, "Components", entry->components);
	if (entry->architectures[0] != NULL)
		append_words (out, "Architectures", entry->architectures);
	if (entry->signed_by != NULL)
		append_text (out, "Signed-By", entry->signed_by);

	return g_string_free (out, FALSE);
}

/* An address with its scheme and host in small letters and no "/" at the end. */
static char *
normal_address (const char *uri)
{
	char *address = g_strdup (uri);
	char *host = strstr (address, "://");
	gsize length = strlen (address);

	if (host != NULL) {
		char *path = host + 3 + strcspn (host + 3, "/");
		char *user = memchr (host, '@', path - host);

		for (char *c = address; c < path; c++) {
			/* A user name and password keep their case. */
			if (user == NULL || c < host || c > user)
				*c = g_ascii_tolower (*c);
		}
	}

	while (length > 0 && address[length - 1] == '/')
		address[--length] = '\0';

	return address;
}

static gboolean
equal_addresses (gconstpointer a, gconstpointer b)
{
	g_autofree char *address_a = normal_address (a);
	g_autofree char *address_b = normal_address (b);

	return g_str_equal (address_a, address_b);
}

static gboolean
equal_names (gconstpointer a, gconstpointer b)
{
	return g_ascii_strcasecmp (a, b) == 0;
}

static gboolean
has_word (GStrv words, const char *word, GEqualFunc equal)
{
	for (gsize i = 0; words[i] != NULL; i++) {
		if (equal (words[i], word))
			return TRUE;
	}

	return FALSE;
}

static gboolean
has_common_word (GStrv a, GStrv b, GEqualFunc equal)
{
	for (gsize i = 0; a[i] != NULL; i++) {
		if (has_word (b, a[i], equal))
			return TRUE;
	}

	return FALSE;
}

static gboolean
has_all_words (GStrv words, GStrv wanted, GEqualFunc equal)
{
	for (gsize i = 0; wanted[i] != NULL; i++) {
		if (!has_word (words, wanted[i], equal))
			return FALSE;
	}

	return TRUE;
}

static gboolean
same_words (GStrv a, GStrv b, GEqualFunc equal)
{
	return has_all_words (a, b, equal) && has_all_words (b, a, equal);
}

/* A key as gpg writes it ends in a newline. */
static gboolean
same_key (const char *a, const char *b)
{
	g_autofree char *key_a = g_strdup (a);
	g_autofree char *key_b = g_strdup (b);

	if (key_a == NULL || key_b == NULL)
		return key_a == key_b;

	return g_str_equal (g_strchomp (key_a), g_strchomp (key_b));
}

gboolean
ts_entry_same_place (const TsEntry *a, const TsEntry *b)
{
	return has_common_word (a->uris, b->uris, equal_addresses) &&
	       has_common_word (a->suites, b->suites, g_str_equal);
}

gboolean
ts_entry_same_fields (const TsEntry *a, const TsEntry *b)
{
	return same_words (a->types, b->types, g_str_equal) &&
	       same_words (a->uris, b->uris, equal_addresses) &&
	       same_words (a->suites, b->suites, g_str_equal) &&
	       same_words (a->components, b->components, g_str_equal) &&
	       same_words (a->architectures, b->architectures, g_str_equal) &&
	       same_words (a->other_fields, b->other_fields, equal_names) &&
	       same_key (a->signed_by, b->signed_by) &&
	       g_strcmp0 (a->title, b->title) == 0;
}

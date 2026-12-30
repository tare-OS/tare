/* SPDX-License-Identifier: MIT */

#include <string.h>

#include <glib/gstdio.h>

#include "ts-check.h"
#include "ts-error.h"
#include "ts-key.h"
#include "ts-test.h"

#define OWNER "Test Maker <t@example.com>"

#define BEGIN "-----BEGIN PGP PUBLIC KEY BLOCK-----\n"
#define END "\n-----END PGP PUBLIC KEY BLOCK-----\n"

static guint
count_temporary (void)
{
	g_autoptr(GError) error = NULL;
	g_autoptr(GDir) dir = g_dir_open (g_get_tmp_dir (), 0, &error);
	guint count = 0;

	g_assert_no_error (error);
	while (g_dir_read_name (dir) != NULL)
		count++;

	return count;
}

/* Every key in these tests is read with this, so each also shows that nothing is left behind. */
static GPtrArray *
read_key (GBytes *bytes, char **armored, GError **error)
{
	guint before = count_temporary ();
	GPtrArray *keys = ts_key_read (bytes, armored, error);

	g_assert_cmpuint (count_temporary (), ==, before);

	return keys;
}

static GPtrArray *
read_good (GBytes *bytes, char **armored)
{
	g_autoptr(GError) error = NULL;
	GPtrArray *keys = read_key (bytes, armored, &error);

	g_assert_no_error (error);
	g_assert_nonnull (keys);
	g_assert_true (g_str_has_prefix (*armored, BEGIN));
	g_assert_true (g_str_has_suffix (*armored, END));

	return keys;
}

static void
assert_refused (GBytes *bytes, const char *reason)
{
	g_autofree char *armored = NULL;
	g_autoptr(GError) error = NULL;
	g_autoptr(GPtrArray) keys = read_key (bytes, &armored, &error);

	g_assert_error (error, TS_ERROR, TS_ERROR_BAD_KEY);
	g_assert_nonnull (strstr (error->message, reason));
	g_assert_null (keys);
	g_assert_null (armored);
}

/* gpg keeps a certificate to revoke each key it makes, in a file with the fingerprint as its name. */
static char *
get_fingerprint (TsTestMaker *maker)
{
	g_autofree char *folder = g_build_filename (maker->dir, "openpgp-revocs.d", NULL);
	g_autoptr(GError) error = NULL;
	g_autoptr(GDir) dir = g_dir_open (folder, 0, &error);
	const char *name;

	g_assert_no_error (error);
	name = g_dir_read_name (dir);
	g_assert_nonnull (name);
	g_assert_true (g_str_has_suffix (name, ".rev"));

	return g_strndup (name, strlen (name) - strlen (".rev"));
}

static void
revoke (TsTestMaker *maker)
{
	g_autofree char *fingerprint = get_fingerprint (maker);
	g_autofree char *path = g_strdup_printf ("%s/openpgp-revocs.d/%s.rev", maker->dir, fingerprint);
	g_autofree char *text = NULL;
	g_autoptr(GBytes) output = NULL;
	g_autoptr(GError) error = NULL;
	const char *begin;

	g_file_get_contents (path, &text, NULL, &error);
	g_assert_no_error (error);

	/* The colon is there so that nobody imports it by accident. */
	begin = strstr (text, "\n:-----BEGIN");
	g_assert_nonnull (begin);
	g_file_set_contents (path, begin + strlen ("\n:"), -1, &error);
	g_assert_no_error (error);

	output = ts_test_maker_gpg (maker, "--import", path, NULL);
}

static GBytes *
join (GBytes *a, GBytes *b)
{
	GByteArray *both = g_byte_array_new ();

	g_byte_array_append (both, g_bytes_get_data (a, NULL), (guint) g_bytes_get_size (a));
	g_byte_array_append (both, g_bytes_get_data (b, NULL), (guint) g_bytes_get_size (b));

	return g_byte_array_free_to_bytes (both);
}

static void
assert_key (GPtrArray *keys, guint index, const char *owner, TsTestMaker *maker)
{
	g_autofree char *fingerprint = get_fingerprint (maker);
	const TsKey *key = g_ptr_array_index (keys, index);

	g_assert_cmpstr (key->owner, ==, owner);
	g_assert_cmpstr (key->fingerprint, ==, fingerprint);
}

static void
test_text_and_binary (void)
{
	g_autoptr(TsTestMaker) maker = ts_test_maker_new (OWNER, NULL);
	g_autoptr(GBytes) text = ts_test_maker_key (maker, TRUE);
	g_autoptr(GBytes) binary = ts_test_maker_key (maker, FALSE);
	g_autofree char *from_text = NULL;
	g_autofree char *from_binary = NULL;
	g_autoptr(GPtrArray) text_keys = read_good (text, &from_text);
	g_autoptr(GPtrArray) binary_keys = read_good (binary, &from_binary);

	g_assert_false (g_bytes_equal (text, binary));

	g_assert_cmpuint (text_keys->len, ==, 1);
	assert_key (text_keys, 0, OWNER, maker);
	g_assert_cmpuint (binary_keys->len, ==, 1);
	assert_key (binary_keys, 0, OWNER, maker);

	g_assert_cmpstr (from_text, ==, from_binary);
	g_assert_cmpmem (from_text, strlen (from_text), g_bytes_get_data (text, NULL), g_bytes_get_size (text));
}

static void
test_two_keys (void)
{
	g_autoptr(TsTestMaker) first = ts_test_maker_new ("First", NULL);
	g_autoptr(TsTestMaker) second = ts_test_maker_new ("Second", NULL);

	for (int armored = 0; armored <= 1; armored++) {
		g_autoptr(GBytes) first_key = ts_test_maker_key (first, armored);
		g_autoptr(GBytes) second_key = ts_test_maker_key (second, armored);
		g_autoptr(GBytes) both = join (first_key, second_key);
		g_autoptr(GBytes) again = NULL;
		g_autofree char *text = NULL;
		g_autofree char *text_again = NULL;
		g_autoptr(GPtrArray) keys = read_good (both, &text);
		g_autoptr(GPtrArray) keys_again = NULL;

		g_assert_cmpuint (keys->len, ==, 2);
		assert_key (keys, 0, "First", first);
		assert_key (keys, 1, "Second", second);

		/* The text has both. */
		again = g_bytes_new (text, strlen (text));
		keys_again = read_good (again, &text_again);
		g_assert_cmpuint (keys_again->len, ==, 2);
		g_assert_cmpstr (text_again, ==, text);
	}
}

static void
test_same_key_twice (void)
{
	g_autoptr(TsTestMaker) maker = ts_test_maker_new (OWNER, NULL);
	g_autoptr(GBytes) key = ts_test_maker_key (maker, TRUE);
	g_autoptr(GBytes) twice = join (key, key);
	g_autofree char *armored = NULL;
	g_autoptr(GPtrArray) keys = read_good (twice, &armored);

	g_assert_cmpuint (keys->len, ==, 1);
	assert_key (keys, 0, OWNER, maker);
}

/* A name can have what gpg's list writes in another way, and characters that change how a line is shown. */
static void
test_owner (void)
{
	g_autoptr(TsTestMaker) maker = ts_test_maker_new ("A: b\\x41 João \u202e<t@example.com>", NULL);
	g_autoptr(GBytes) key = ts_test_maker_key (maker, TRUE);
	g_autofree char *armored = NULL;
	g_autoptr(GPtrArray) keys = read_good (key, &armored);

	assert_key (keys, 0, "A: b\\x41 João ?<t@example.com>", maker);
}

/* Anyone can put another name in a copy of a key, but not sign it with that key. */
static void
test_forged_owner (void)
{
	const char forged[] = "\xb4\x05Other";
	g_autoptr(TsTestMaker) maker = ts_test_maker_new (OWNER, NULL);
	g_autoptr(GBytes) key = ts_test_maker_key (maker, FALSE);
	const guint8 *data = g_bytes_get_data (key, NULL);
	gsize primary = 2 + (gsize) data[1];
	g_autoptr(GBytes) start = g_bytes_new_from_bytes (key, 0, primary);
	g_autoptr(GBytes) rest = g_bytes_new_from_bytes (key, primary, g_bytes_get_size (key) - primary);
	g_autoptr(GBytes) name = g_bytes_new_static (forged, strlen (forged));
	g_autoptr(GBytes) start_and_name = join (start, name);
	g_autoptr(GBytes) changed = join (start_and_name, rest);
	g_autofree char *armored = NULL;
	g_autoptr(GPtrArray) keys = NULL;

	/* The first packet is the primary key, with one byte for its length. */
	g_assert_cmphex (data[0], ==, 0x98);

	keys = read_good (changed, &armored);
	g_assert_cmpuint (keys->len, ==, 1);
	assert_key (keys, 0, OWNER, maker);
}

/* Whatever their order in the file, only the good key is given, and the other is not in the text either. */
static void
assert_only_good (TsTestMaker *good, GBytes *bad_key)
{
	g_autoptr(GBytes) good_key = ts_test_maker_key (good, TRUE);

	for (int good_first = 0; good_first <= 1; good_first++) {
		g_autoptr(GBytes) both = good_first ? join (good_key, bad_key) : join (bad_key, good_key);
		g_autoptr(GBytes) again = NULL;
		g_autofree char *armored = NULL;
		g_autofree char *armored_again = NULL;
		g_autoptr(GPtrArray) keys = read_good (both, &armored);
		g_autoptr(GPtrArray) keys_again = NULL;

		g_assert_cmpuint (keys->len, ==, 1);
		assert_key (keys, 0, "Good", good);

		/* Reading the text again would leave out the bad key too, so this shows that it is not there. */
		g_assert_cmpmem (armored, strlen (armored),
				 g_bytes_get_data (good_key, NULL), g_bytes_get_size (good_key));

		again = g_bytes_new (armored, strlen (armored));
		keys_again = read_good (again, &armored_again);
		g_assert_cmpuint (keys_again->len, ==, 1);
		assert_key (keys_again, 0, "Good", good);
		g_assert_cmpstr (armored_again, ==, armored);
	}
}

static void
test_expired (void)
{
	g_autoptr(TsTestMaker) good = ts_test_maker_new ("Good", NULL);
	g_autoptr(TsTestMaker) expired = ts_test_maker_new (OWNER, "1d");
	g_autoptr(GBytes) key = ts_test_maker_key (expired, TRUE);

	assert_refused (key, "expired");
	assert_only_good (good, key);
}

static void
test_revoked (void)
{
	g_autoptr(TsTestMaker) good = ts_test_maker_new ("Good", NULL);
	g_autoptr(TsTestMaker) maker = ts_test_maker_new (OWNER, NULL);
	g_autoptr(GBytes) before = ts_test_maker_key (maker, TRUE);
	g_autoptr(GBytes) key = NULL;
	g_autoptr(GBytes) both = NULL;

	revoke (maker);
	key = ts_test_maker_key (maker, TRUE);
	assert_refused (key, "revoked");
	assert_only_good (good, key);

	/* As it was before does not hide it. */
	both = join (before, key);
	assert_refused (both, "revoked");
}

static void
test_none_good (void)
{
	g_autoptr(TsTestMaker) expired = ts_test_maker_new ("Expired", "1d");
	g_autoptr(TsTestMaker) revoked = ts_test_maker_new ("Revoked", NULL);
	g_autoptr(GBytes) expired_key = ts_test_maker_key (expired, TRUE);
	g_autoptr(GBytes) revoked_key = NULL;
	g_autoptr(GBytes) both = NULL;
	g_autoptr(GBytes) other_order = NULL;

	revoke (revoked);
	revoked_key = ts_test_maker_key (revoked, TRUE);
	both = join (expired_key, revoked_key);
	other_order = join (revoked_key, expired_key);

	/* The reason is that of the first. */
	assert_refused (both, "expired");
	assert_refused (other_order, "revoked");
}

static void
test_private (void)
{
	g_autoptr(TsTestMaker) maker = ts_test_maker_new (OWNER, NULL);
	g_autoptr(GBytes) text = ts_test_maker_gpg (maker, "--armor", "--export-secret-keys", NULL);
	g_autoptr(GBytes) binary = ts_test_maker_gpg (maker, "--export-secret-keys", NULL);
	g_autoptr(GBytes) public = ts_test_maker_key (maker, TRUE);
	g_autoptr(GBytes) both = join (public, text);

	assert_refused (text, "private");
	assert_refused (binary, "private");
	assert_refused (both, "private");
}

static void
test_not_a_key (void)
{
	g_autoptr(GRand) rand = g_rand_new_with_seed (3);
	g_autoptr(GBytes) empty = g_bytes_new_static ("", 0);
	g_autoptr(GBytes) page = g_bytes_new_static ("<html>Not found</html>\n", 23);

	assert_refused (empty, "empty");
	assert_refused (page, "not a signing key");

	for (int i = 0; i < 20; i++) {
		guint8 noise[1000];
		g_autoptr(GBytes) bytes = NULL;

		for (gsize j = 0; j < sizeof noise; j++)
			noise[j] = (guint8) g_rand_int_range (rand, 0, 256);
		bytes = g_bytes_new (noise, sizeof noise);
		assert_refused (bytes, "not a signing key");
	}
}

static void
test_cut_short (void)
{
	g_autoptr(TsTestMaker) maker = ts_test_maker_new (OWNER, NULL);
	g_autoptr(GBytes) key = ts_test_maker_key (maker, FALSE);
	g_autoptr(GBytes) half = g_bytes_new_from_bytes (key, 0, g_bytes_get_size (key) / 2);

	assert_refused (half, "not a signing key");
}

/* Two throw-away keys. The bad one is expired and has the good one as its subkey, so gpg exports both by the good
 * one's fingerprint. Nobody signs anything with either. */
static void
test_borrowed_subkey (void)
{
	g_autofree char *path = g_build_filename (g_getenv ("TS_TESTS"), "throw-away-key-with-a-borrowed-subkey.b64", NULL);
	g_autofree char *text = NULL;
	g_autoptr(GError) error = NULL;
	g_autoptr(GBytes) bytes = NULL;
	guchar *data;
	gsize length;

	g_file_get_contents (path, &text, NULL, &error);
	g_assert_no_error (error);
	data = g_base64_decode (text, &length);
	bytes = g_bytes_new_take (data, length);

	assert_refused (bytes, "told apart");
}

static void
test_length (void)
{
	g_autoptr(TsTestMaker) maker = ts_test_maker_new (OWNER, NULL);
	g_autoptr(GBytes) key = ts_test_maker_key (maker, TRUE);
	gsize length = g_bytes_get_size (key);
	g_autofree char *spaces = g_strnfill (TS_MAX_INPUT + 1 - length, '\n');
	g_autoptr(GBytes) some = g_bytes_new (spaces, TS_MAX_INPUT - length);
	g_autoptr(GBytes) more = g_bytes_new (spaces, TS_MAX_INPUT + 1 - length);
	g_autoptr(GBytes) longest = join (key, some);
	g_autoptr(GBytes) too_long = join (key, more);
	g_autofree char *armored = NULL;
	g_autoptr(GPtrArray) keys = read_good (longest, &armored);

	g_assert_cmpuint (keys->len, ==, 1);
	assert_refused (too_long, "256 KiB");
}

/* The repository that later tests give to apt: signed with the maker's key, with the apps only when asked. */
static void
test_repository (void)
{
	g_autoptr(TsTestMaker) maker = ts_test_maker_new (OWNER, NULL);

	for (int describes_apps = 0; describes_apps <= 1; describes_apps++) {
		g_autofree char *address = ts_test_maker_repository (maker, describes_apps);
		g_autofree char *path = NULL;
		g_autoptr(GBytes) release = NULL;
		g_autofree char *text = NULL;

		if (address == NULL) {
			g_test_skip ("apt-ftparchive is not installed");
			return;
		}

		g_assert_true (g_str_has_prefix (address, "file:/"));
		path = g_build_filename (address + strlen ("file:"), "dists/stable/InRelease", NULL);

		/* gpg gives the text only with a good signature. */
		release = ts_test_maker_gpg (maker, "--decrypt", path, NULL);
		text = g_strndup (g_bytes_get_data (release, NULL), g_bytes_get_size (release));
		g_assert_nonnull (strstr (text, "Suite: stable\n"));
		g_assert_nonnull (strstr (text, " main/binary-amd64/Packages\n"));
		g_assert_cmpint (strstr (text, " main/dep11/Components-amd64.yml\n") != NULL, ==, describes_apps);
	}
}

int
main (int argc, char **argv)
{
	/* A temporary folder of its own, so that what other programs do in the usual one does not count. */
	g_autofree char *folder = g_strdup ("/tmp/ts-XXXXXX");
	int result;

	g_assert_nonnull (g_mkdtemp (folder));
	g_setenv ("TMPDIR", folder, TRUE);

	g_test_init (&argc, &argv, NULL);

	g_test_add_func ("/key/text-and-binary", test_text_and_binary);
	g_test_add_func ("/key/two-keys", test_two_keys);
	g_test_add_func ("/key/same-key-twice", test_same_key_twice);
	g_test_add_func ("/key/owner", test_owner);
	g_test_add_func ("/key/forged-owner", test_forged_owner);
	g_test_add_func ("/key/expired", test_expired);
	g_test_add_func ("/key/revoked", test_revoked);
	g_test_add_func ("/key/none-good", test_none_good);
	g_test_add_func ("/key/private", test_private);
	g_test_add_func ("/key/not-a-key", test_not_a_key);
	g_test_add_func ("/key/cut-short", test_cut_short);
	g_test_add_func ("/key/borrowed-subkey", test_borrowed_subkey);
	g_test_add_func ("/key/length", test_length);
	g_test_add_func ("/key/repository", test_repository);

	result = g_test_run ();

	/* This fails when a test left anything in it. */
	g_assert_cmpint (g_rmdir (folder), ==, 0);

	return result;
}

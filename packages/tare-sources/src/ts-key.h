/* SPDX-License-Identifier: MIT */

#pragma once

#include <glib.h>

typedef struct {
	char		*owner;		/* the first name in the key, with "?" for what cannot be shown.
					 * Anyone can write any name in a key. */
	char		*fingerprint;	/* capital hexadecimal digits, without spaces */
} TsKey;

/* Reads the file a maker gives for its signing key, as text or in binary: an array of TsKey, one for each
 * primary key that is good, never empty. Keys that have expired or were revoked are left out, as many makers
 * keep an old one beside the current one. It takes at most TS_MAX_INPUT bytes.
 *
 * On success armored is the same keys, and no other, as one block of text. It starts with its BEGIN line and
 * ends with one newline after its END line. TsEntry.signed_by has no newline there: the caller strips it.
 *
 * On failure armored is left as it was. It is TS_ERROR_BAD_KEY for what is not a public key, when every key
 * has expired or was revoked, and when gpg takes too long, and TS_ERROR_FAILED when gpg cannot be used. */
GPtrArray	*ts_key_read	(GBytes		 *bytes,
				 char		**armored,
				 GError		**error);

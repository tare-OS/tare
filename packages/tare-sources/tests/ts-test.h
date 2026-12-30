/* SPDX-License-Identifier: MIT */

#pragma once

#include <glib.h>

/* What the tests share: a maker with a signing key, and a repository that it signed.
 * Any failure in here ends the test. */

typedef struct {
	char		*dir;		/* the maker's gpg home, with the private key */
	/*< private >*/
	GPtrArray	*repositories;	/* the folders made for it */
} TsTestMaker;

/* Makes a new ed25519 key. With expire NULL it never expires. Otherwise it is made as if today were
 * 1 January 2020, and expire is how long it lasts, as gpg takes it: with "1d" it has expired. */
TsTestMaker	*ts_test_maker_new		(const char	 *owner,
						 const char	 *expire);

/* Stops the maker's agent and deletes its folders. */
void		 ts_test_maker_free		(TsTestMaker	 *maker);

/* The public key, as a maker would publish it. */
GBytes		*ts_test_maker_key		(TsTestMaker	 *maker,
						 gboolean	  armored);

/* Runs gpg in the maker's home, with these arguments up to a NULL. Gives what it wrote. */
GBytes		*ts_test_maker_gpg		(TsTestMaker	 *maker,
						 const char	 *argument,
						 ...) G_GNUC_NULL_TERMINATED;

/* A new folder with the suite "stable" and its component "main", for amd64, with no packages.
 * Gives its address, as "file:/tmp/…". It is there until ts_test_maker_free().
 * NULL when this computer has no apt-ftparchive: the caller then skips its test. */
char		*ts_test_maker_repository	(TsTestMaker	 *maker,
						 gboolean	  describes_apps);

G_DEFINE_AUTOPTR_CLEANUP_FUNC (TsTestMaker, ts_test_maker_free)

/* SPDX-License-Identifier: MIT */

#pragma once

#include <glib.h>

#include "ts-source.h"

/* The most that is read from standard input or a key file. */
#define TS_MAX_INPUT (256 * 1024)

/* What this computer has in place of the commands in a maker's line. */
typedef struct {
	const char	*architecture;	/* "amd64" */
	const char	*codename;	/* "forky" */
} TsHost;

/* Reads what a person pasted: a line of a .list file, a stanza of a .sources file, or an address alone.
 * The suite and components, which may be NULL, are used only with an address alone; without a suite
 * that is TS_ERROR_NO_SUITE. The signed_by of the result is a key that was inside the text, or NULL.
 * All else in the result is as ts_check_strict() accepts it. */
TsEntry		*ts_check_loose		(const char		 *text,
					 const char		 *suite,
					 const char *const	 *components,
					 const TsHost		 *host,
					 GError			**error);

/* Reads the only form that is accepted as administrator: one stanza, with the key inside it.
 * The text ends at length, or at its NUL when that is -1. */
TsEntry		*ts_check_strict	(const char		 *text,
					 gssize			  length,
					 GError			**error);

/* Whether a new source can have this name. */
gboolean	 ts_check_name		(const char		 *name,
					 GError			**error);

/* A name from the host of the address, which none of those taken has. */
char		*ts_check_suggest_name	(const char		 *uri,
					 const char *const	 *taken);

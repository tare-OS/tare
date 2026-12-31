/* SPDX-License-Identifier: MIT */

#pragma once

#include <glib.h>

typedef enum {
	TS_ERROR_USAGE,
	TS_ERROR_NOT_ROOT,
	TS_ERROR_UNKNOWN_NAME,
	TS_ERROR_PROTECTED,
	TS_ERROR_EXISTS,
	TS_ERROR_INVALID,
	TS_ERROR_NO_SUITE,
	TS_ERROR_NO_KEY,
	TS_ERROR_BAD_KEY,
	TS_ERROR_DOWNLOAD,
	TS_ERROR_APT_UNREADABLE,
	TS_ERROR_BUSY,
	TS_ERROR_FAILED
} TsError;

#define TS_ERROR (ts_error_quark ())

GQuark		 ts_error_quark	(void);

/* The word for an error that other programs read, such as "unknown-name".
 * An error of any other domain is "failed". */
const char	*ts_error_code	(const GError *error);

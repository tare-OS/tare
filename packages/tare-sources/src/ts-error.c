/* SPDX-License-Identifier: MIT */

#include "ts-error.h"

G_DEFINE_QUARK (ts-error-quark, ts_error)

static const char *const codes[] = {
	[TS_ERROR_USAGE] = "usage",
	[TS_ERROR_NOT_ROOT] = "not-root",
	[TS_ERROR_UNKNOWN_NAME] = "unknown-name",
	[TS_ERROR_PROTECTED] = "protected",
	[TS_ERROR_EXISTS] = "exists",
	[TS_ERROR_INVALID] = "invalid",
	[TS_ERROR_NO_SUITE] = "no-suite",
	[TS_ERROR_NO_KEY] = "no-key",
	[TS_ERROR_BAD_KEY] = "bad-key",
	[TS_ERROR_DOWNLOAD] = "download",
	[TS_ERROR_APT_UNREADABLE] = "apt-unreadable",
	[TS_ERROR_BUSY] = "busy",
	[TS_ERROR_FAILED] = "failed",
};

const char *
ts_error_code (const GError *error)
{
	if (error->domain != TS_ERROR || error->code < 0 || error->code >= (int) G_N_ELEMENTS (codes))
		return codes[TS_ERROR_FAILED];

	return codes[error->code];
}

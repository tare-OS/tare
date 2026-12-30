/* SPDX-License-Identifier: MIT */

#pragma once

#include <glib.h>

typedef enum {
	TS_RUN_READ_OUTPUT,	/* its complaints are dropped */
	TS_RUN_READ_ERRORS,	/* its complaints alone */
	TS_RUN_READ_BOTH	/* as they come */
} TsRunRead;

/* Runs a program by its full path, with none of the caller's environment, so that no setting of a person is
 * used. Gives what it wrote, up to max_length bytes, and in succeeded whether it was content.
 *
 * NULL is only for a program that was not run to its end. It is TS_ERROR_FAILED when it could not be started,
 * and G_IO_ERROR_TIMED_OUT or G_IO_ERROR_MESSAGE_TOO_LARGE when it was killed for taking more than max_seconds
 * or writing more than max_length. The programs that it started are killed with it. */
char	*ts_run	(const char *const	 *argv,
		 TsRunRead		  read,
		 guint			  max_seconds,
		 gsize			  max_length,
		 gboolean		 *succeeded,
		 GError			**error);

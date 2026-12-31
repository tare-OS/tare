/* SPDX-License-Identifier: MIT */

#include <string.h>

#include <gio/gio.h>

#include "ts-error.h"
#include "ts-run.h"

#define SHELL(script) { "/bin/sh", "-c", script, NULL }

static void
test_streams (void)
{
	const char *const argv[] = SHELL ("echo said; echo complained >&2; exit 3");
	const struct {
		TsRunRead	 read;
		const char	*expected;
	} cases[] = {
		{ TS_RUN_READ_OUTPUT, "said\n" },
		{ TS_RUN_READ_ERRORS, "complained\n" },
		{ TS_RUN_READ_BOTH, "said\ncomplained\n" },
	};

	for (guint i = 0; i < G_N_ELEMENTS (cases); i++) {
		g_autoptr(GError) error = NULL;
		g_autofree char *output = NULL;
		gboolean succeeded = TRUE;

		output = ts_run (argv, cases[i].read, 30, 1024, &succeeded, &error);
		g_assert_no_error (error);
		g_assert_cmpstr (output, ==, cases[i].expected);
		g_assert_false (succeeded);
	}
}

static void
test_environment (void)
{
	const char *const argv[] = { "/usr/bin/env", NULL };
	g_autoptr(GError) error = NULL;
	g_autofree char *output = NULL;
	gboolean succeeded = FALSE;

	g_setenv ("TS_TEST_SECRET", "1", TRUE);
	output = ts_run (argv, TS_RUN_READ_OUTPUT, 30, 1024, &succeeded, &error);
	g_unsetenv ("TS_TEST_SECRET");

	g_assert_no_error (error);
	g_assert_true (succeeded);
	g_assert_cmpstr (output, ==, "PATH=/usr/sbin:/usr/bin:/sbin:/bin\nLC_ALL=C\nDEBIAN_FRONTEND=noninteractive\n");
}

static void
test_not_there (void)
{
	const char *const argv[] = { "/nonexistent/program", NULL };
	g_autoptr(GError) error = NULL;
	gboolean succeeded;

	g_assert_null (ts_run (argv, TS_RUN_READ_OUTPUT, 30, 1024, &succeeded, &error));
	g_assert_error (error, TS_ERROR, TS_ERROR_FAILED);
	g_assert_nonnull (strstr (error->message, "/nonexistent/program"));
}

static void
test_length (void)
{
	const char *const just_fits[] = SHELL ("printf 12345678");
	const char *const endless[] = { "/usr/bin/yes", NULL };
	g_autoptr(GError) error = NULL;
	g_autofree char *output = NULL;
	gboolean succeeded = FALSE;

	output = ts_run (just_fits, TS_RUN_READ_OUTPUT, 30, 8, &succeeded, &error);
	g_assert_no_error (error);
	g_assert_true (succeeded);
	g_assert_cmpstr (output, ==, "12345678");

	g_assert_null (ts_run (just_fits, TS_RUN_READ_OUTPUT, 30, 7, &succeeded, &error));
	g_assert_error (error, G_IO_ERROR, G_IO_ERROR_MESSAGE_TOO_LARGE);
	g_clear_error (&error);

	g_assert_null (ts_run (endless, TS_RUN_READ_OUTPUT, 30, 1024, &succeeded, &error));
	g_assert_error (error, G_IO_ERROR, G_IO_ERROR_MESSAGE_TOO_LARGE);
}

/* Whether a program with this argument is still there. One that was just killed may need a moment to go. */
static gboolean
is_running (const char *argument)
{
	const char *const argv[] = { "/usr/bin/pgrep", "-f", argument, NULL };

	for (guint i = 0; i < 100; i++) {
		g_autoptr(GError) error = NULL;
		g_autofree char *output = NULL;
		gboolean found;

		output = ts_run (argv, TS_RUN_READ_OUTPUT, 30, 64 * 1024, &found, &error);
		g_assert_no_error (error);
		if (!found)
			return FALSE;
		g_usleep (G_USEC_PER_SEC / 20);
	}

	return TRUE;
}

static void
test_time (void)
{
	/* The second has a program of its own that holds the pipe, as apt has. The third closes it and stays. */
	const char *const scripts[] = {
		"exec sleep 61.%u",
		"sleep 61.%u & wait",
		"exec >&- 2>&-; sleep 61.%u",
	};

	if (!g_file_test ("/usr/bin/pgrep", G_FILE_TEST_IS_EXECUTABLE)) {
		g_test_skip ("pgrep is not installed");
		return;
	}

	for (guint i = 0; i < G_N_ELEMENTS (scripts); i++) {
		/* A number that no other program has. */
		guint number = g_random_int ();
		g_autofree char *argument = g_strdup_printf ("^sleep 61\\.%u$", number);
		g_auto(GStrv) script = g_strsplit (scripts[i], "%u", 2);
		g_autofree char *whole = g_strdup_printf ("%s%u%s", script[0], number, script[1]);
		const char *const argv[] = SHELL (whole);
		g_autoptr(GError) error = NULL;
		gint64 start = g_get_monotonic_time ();
		gboolean succeeded;

		g_assert_null (ts_run (argv, TS_RUN_READ_BOTH, 1, 1024, &succeeded, &error));
		g_assert_error (error, G_IO_ERROR, G_IO_ERROR_TIMED_OUT);
		g_assert_cmpint (g_get_monotonic_time () - start, <, 20 * G_TIME_SPAN_SECOND);
		g_assert_false (is_running (argument));
	}
}

int
main (int argc, char **argv)
{
	g_test_init (&argc, &argv, NULL);

	g_test_add_func ("/run/streams", test_streams);
	g_test_add_func ("/run/environment", test_environment);
	g_test_add_func ("/run/not-there", test_not_there);
	g_test_add_func ("/run/length", test_length);
	g_test_add_func ("/run/time", test_time);

	return g_test_run ();
}

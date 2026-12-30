/* SPDX-License-Identifier: MIT */

#include <signal.h>
#include <sys/prctl.h>
#include <unistd.h>

#include <gio/gio.h>

#include "ts-error.h"
#include "ts-run.h"

/* Ends a program that takes too long, from a thread of its own. */
typedef struct {
	GSubprocess	*process;
	pid_t		 group;		/* 0 when it had ended before it could be asked */
	GCancellable	*reading;
	gint64		 end_time;
	GMutex		 mutex;
	GCond		 has_ended;
	gboolean	 ended;
	gboolean	 timed_out;
} Watch;

/* In the child, before the program starts. */
static void
set_up_child (G_GNUC_UNUSED gpointer data)
{
	/* A group of its own, to end it together with what it starts: apt's downloads are other programs,
	 * which would hold the pipe open. Ctrl+C does not reach that group, so it ends when its parent does. */
	setpgid (0, 0);
	prctl (PR_SET_PDEATHSIG, SIGTERM);
}

static void
kill_all (Watch *self)
{
	if (self->group > 0)
		kill (-self->group, SIGKILL);
	g_subprocess_force_exit (self->process);
}

static gpointer
watch (gpointer data)
{
	Watch *self = data;

	g_mutex_lock (&self->mutex);
	while (!self->ended && !self->timed_out)
		self->timed_out = !g_cond_wait_until (&self->has_ended, &self->mutex, self->end_time);
	if (!self->ended) {
		kill_all (self);
		/* For a program that left the group and still holds the pipe. */
		g_cancellable_cancel (self->reading);
	}
	g_mutex_unlock (&self->mutex);

	return NULL;
}

char *
ts_run (const char *const *argv, TsRunRead read, guint max_seconds, gsize max_length, gboolean *succeeded,
	GError **error)
{
	char *const environment[] = {
		"PATH=/usr/sbin:/usr/bin:/sbin:/bin", "LC_ALL=C", "DEBIAN_FRONTEND=noninteractive", NULL
	};
	const GSubprocessFlags flags[] = {
		[TS_RUN_READ_OUTPUT] = G_SUBPROCESS_FLAGS_STDOUT_PIPE | G_SUBPROCESS_FLAGS_STDERR_SILENCE,
		[TS_RUN_READ_ERRORS] = G_SUBPROCESS_FLAGS_STDOUT_SILENCE | G_SUBPROCESS_FLAGS_STDERR_PIPE,
		[TS_RUN_READ_BOTH] = G_SUBPROCESS_FLAGS_STDOUT_PIPE | G_SUBPROCESS_FLAGS_STDERR_MERGE,
	};
	Watch self = { 0 };
	GThread *thread;
	GInputStream *pipe;
	const char *identifier;
	g_autoptr(GSubprocessLauncher) launcher = g_subprocess_launcher_new (flags[read]);
	g_autoptr(GSubprocess) process = NULL;
	g_autoptr(GCancellable) reading = g_cancellable_new ();
	g_autoptr(GError) local_error = NULL;
	g_autofree char *output = NULL;
	gsize length = 0;
	gboolean was_read;

	g_subprocess_launcher_set_environ (launcher, (char **) environment);
	g_subprocess_launcher_set_child_setup (launcher, set_up_child, NULL, NULL);

	process = g_subprocess_launcher_spawnv (launcher, argv, &local_error);
	if (process == NULL) {
		g_set_error (error, TS_ERROR, TS_ERROR_FAILED, "%s could not be started: %s", argv[0], local_error->message);
		return NULL;
	}

	identifier = g_subprocess_get_identifier (process);
	self.process = process;
	self.group = identifier != NULL ? (pid_t) g_ascii_strtoll (identifier, NULL, 10) : 0;
	self.reading = reading;
	self.end_time = g_get_monotonic_time () + max_seconds * G_TIME_SPAN_SECOND;
	g_mutex_init (&self.mutex);
	g_cond_init (&self.has_ended);
	thread = g_thread_new ("ts-run-watch", watch, &self);

	/* One byte more than is allowed, to see that there is more. */
	pipe = read == TS_RUN_READ_ERRORS ? g_subprocess_get_stderr_pipe (process) : g_subprocess_get_stdout_pipe (process);
	output = g_malloc (max_length + 1);
	was_read = g_input_stream_read_all (pipe, output, max_length + 1, &length, reading, &local_error);
	if (!was_read || length > max_length)
		kill_all (&self);
	g_subprocess_wait (process, NULL, NULL);

	g_mutex_lock (&self.mutex);
	self.ended = TRUE;
	g_cond_signal (&self.has_ended);
	g_mutex_unlock (&self.mutex);
	g_thread_join (thread);
	g_cond_clear (&self.has_ended);
	g_mutex_clear (&self.mutex);

	if (self.timed_out) {
		g_set_error (error, G_IO_ERROR, G_IO_ERROR_TIMED_OUT, "%s took more than %u seconds", argv[0], max_seconds);
		return NULL;
	}
	if (!was_read) {
		g_set_error (error, TS_ERROR, TS_ERROR_FAILED, "%s could not be read: %s", argv[0], local_error->message);
		return NULL;
	}
	if (length > max_length) {
		g_set_error (error, G_IO_ERROR, G_IO_ERROR_MESSAGE_TOO_LARGE, "%s wrote too much", argv[0]);
		return NULL;
	}

	output[length] = '\0';
	*succeeded = g_subprocess_get_successful (process);

	return g_realloc (g_steal_pointer (&output), length + 1);
}

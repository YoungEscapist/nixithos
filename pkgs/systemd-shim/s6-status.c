/* Read s6-svstat flags or PID without spawning
 * a process for each unit in a listing. Never reuse a previous sample. */
#include <config.h>
#include <sys/types.h>
#include <shell.h>
#include <builtins.h>
#include <builtins/common.h>
#include <s6/supervise.h>
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static int read_status(WORD_LIST *args)
{
    if (!args || (args->next && (args->next->next || strcmp(args->next->word->word, "pid"))))
        return EX_USAGE;
    const char *dir = args->word->word;
    s6_svstatus_t st;
    char down[PATH_MAX];
    int n = snprintf(down, sizeof down, "%s/down", dir);
    if (n < 0 || (size_t)n >= sizeof down || s6_svc_ok(dir) != 1 ||
        !s6_svstatus_read(dir, &st) || (access(down, F_OK) < 0 && errno != ENOENT))
        return EXECUTION_FAILURE;
    if (args->next) {
        intmax_t pid = st.pid && !st.flagfinishing ? st.pid : -1;
        return builtin_bind_var_to_int("s6_pid", pid, 0) ? EXECUTION_SUCCESS : EXECUTION_FAILURE;
    }
    if (!builtin_bind_variable("up", st.pid && !st.flagfinishing ? "true" : "false", 0) ||
        !builtin_bind_variable("ready", st.pid && st.flagready ? "true" : "false", 0))
        return EXECUTION_FAILURE;
    return EXECUTION_SUCCESS;
}

static char *const doc[] = { "Set up and ready, or s6_pid, from a supervised service directory.", NULL };

struct builtin nixith_svstat_struct = {
    "nixith_svstat", read_status, BUILTIN_ENABLED, doc, "nixith_svstat DIR [pid]", NULL
};

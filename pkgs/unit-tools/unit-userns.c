#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <inttypes.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

static void fail(const char *operation) {
    fprintf(stderr, "unit-userns: %s: %s\n", operation, strerror(errno));
    _exit(217);
}

static uint32_t parse_id(const char *text) {
    char *end;
    errno = 0;
    unsigned long id = strtoul(text, &end, 10);
    if (!*text || *end || errno || id >= UINT32_MAX) {
        errno = EINVAL;
        fail("invalid user or group ID");
    }
    return (uint32_t) id;
}

static void write_map(pid_t pid, const char *entry, const char *mapping) {
    char path[80];
    snprintf(path, sizeof(path), "/proc/%ld/%s", (long) pid, entry);
    int fd = open(path, O_WRONLY | O_CLOEXEC);
    if (fd < 0)
        fail(path);
    size_t size = strlen(mapping);
    ssize_t written = write(fd, mapping, size);
    if (written != (ssize_t) size) {
        if (written >= 0)
            errno = EIO;
        fail(path);
    }
    close(fd);
}

static void map_self(pid_t pid, const char *entry, uint32_t id, int privileged) {
    char mapping[96];
    if (privileged && id)
        snprintf(mapping, sizeof(mapping), "0 0 1\n%" PRIu32 " %" PRIu32 " 1\n", id, id);
    else
        snprintf(mapping, sizeof(mapping), "%" PRIu32 " %" PRIu32 " 1\n", id, id);
    write_map(pid, entry, mapping);
}

static void set_initial_groups(const char *list) {
    if (!strcmp(list, "-"))
        return;
    char *copy = strdup(list);
    if (!copy)
        fail("copy supplementary groups");
    size_t max_groups = strlen(copy) + 1, n = 0;
    gid_t *groups = calloc(max_groups, sizeof(*groups));
    if (!groups)
        fail("allocate supplementary groups");
    char *cursor, *entry = strtok_r(copy, ",", &cursor);
    for (; entry; entry = strtok_r(NULL, ",", &cursor))
        groups[n++] = parse_id(entry);
    if (setgroups(n, groups) < 0)
        fail("set supplementary groups before isolation");
    free(copy);
    free(groups);
}

static int wait_success(pid_t pid) {
    int status;
    pid_t waited;
    do { waited = waitpid(pid, &status, 0); } while (waited < 0 && errno == EINTR);
    return waited == pid && WIFEXITED(status) && WEXITSTATUS(status) == 0;
}

static void managed_namespace(void) {
    char *client = NULL;
    size_t size = 0;
    FILE *config = fopen("/etc/nixithos/managed-user-varlink", "re");
    if (!config)
        fail("managed user namespaces require nixithos.hardening.managedUsers.enable");
    ssize_t n = getline(&client, &size, config);
    fclose(config);
    if (n <= 0 || client[0] != '/') {
        errno = EINVAL;
        fail("read the namespace broker client path");
    }
    if (client[n - 1] == '\n')
        client[n - 1] = '\0';

    /* Keep an empty namespace alive while the privileged broker allocates
     * the range and installs its BPF-LSM policy. The service keeps its PID. */
    int ready[2];
    if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, ready) < 0)
        fail("create namespace synchronization socket");
    pid_t holder = fork();
    if (holder < 0)
        fail("fork namespace holder");
    if (!holder) {
        close(ready[0]);
        if (unshare(CLONE_NEWUSER) < 0)
            fail("create managed user namespace");
        if (write(ready[1], "x", 1) != 1)
            _exit(217);
        char done;
        while (read(ready[1], &done, 1) < 0 && errno == EINTR) {}
        _exit(0);
    }
    close(ready[1]);
    char byte;
    do { n = read(ready[0], &byte, 1); } while (n < 0 && errno == EINTR);
    if (n != 1) {
        errno = EIO;
        fail("wait for managed user namespace");
    }

    char path[80], push[96], params[160];
    snprintf(path, sizeof(path), "/proc/%ld/ns/user", (long) holder);
    snprintf(push, sizeof(push), "--push-fd=%s", path);
    snprintf(params, sizeof(params),
             "{\"name\":\"nixith-%ld\",\"size\":65536,\"userNamespaceFileDescriptor\":0}",
             (long) holder);
    pid_t request = fork();
    if (request < 0)
        fail("fork namespace allocation request");
    if (!request) {
        /* varlinkctl sends READY=1 on success. Only the service itself can
         * announce readiness on the service's notify socket. */
        unsetenv("NOTIFY_SOCKET");
        /* On a cold start, parallel workers can each load the BPF objects. */
        execl(client, client, "--quiet", "--no-ask-password", "--timeout=120", push, "call",
              "/run/systemd/io.systemd.NamespaceResource",
              "io.systemd.NamespaceResource.AllocateUserRange", params, (char *) NULL);
        fail("execute the namespace broker client");
    }
    free(client);
    if (!wait_success(request)) {
        errno = EPERM;
        fail("allocate a managed UID/GID range");
    }
    int ns = open(path, O_RDONLY | O_CLOEXEC);
    if (ns < 0)
        fail("open the allocated namespace");
    close(ready[0]);
    if (!wait_success(holder)) {
        errno = EIO;
        fail("reap namespace holder");
    }
    if (setgroups(0, NULL) < 0 || setns(ns, CLONE_NEWUSER) < 0 ||
        setresgid(0, 0, 0) < 0 || setresuid(0, 0, 0) < 0)
        fail("enter managed user namespace");
    close(ns);
}

int main(int argc, char **argv) {
    if (argc < 7 || strcmp(argv[5], "--") ||
        (strcmp(argv[1], "self") && strcmp(argv[1], "identity") && strcmp(argv[1], "full") &&
         strcmp(argv[1], "managed"))) {
        fprintf(stderr, "usage: unit-userns self|identity|full|managed UID GID GROUPS -- COMMAND...\n");
        return 2;
    }
    uint32_t uid = parse_id(argv[2]), gid = parse_id(argv[3]);
    int privileged = geteuid() == 0;
    if (!strcmp(argv[1], "managed")) {
        if (!privileged || uid || gid || (argv[4][0] && strcmp(argv[4], "-"))) {
            errno = EPERM;
            fail("managed mode requires a root service without supplementary groups");
        }
        managed_namespace();
        execvp(argv[6], argv + 6);
        fail(argv[6]);
    }
    int full = !strcmp(argv[1], "full"), identity = full || !strcmp(argv[1], "identity");
    if (!privileged && (identity || uid != geteuid() || gid != getegid())) {
        errno = EPERM;
        fail("this mapping requires a privileged service manager");
    }
    set_initial_groups(argv[4]);

    /* The helper remains in the original namespace so it can write both maps.
     * The service keeps its original PID, including for readiness and signals. */
    pid_t service = getpid();
    int ready[2];
    if (pipe2(ready, O_CLOEXEC) < 0)
        fail("pipe");
    pid_t helper = fork();
    if (helper < 0)
        fail("fork");
    if (!helper) {
        close(ready[1]);
        char byte;
        ssize_t n;
        do { n = read(ready[0], &byte, 1); } while (n < 0 && errno == EINTR);
        if (n != 1)
            _exit(217);
        if (!full)
            write_map(service, "setgroups", "deny\n");
        if (identity) {
            const char *map = full ? "0 0 4294967295\n" : "0 0 65536\n";
            write_map(service, "uid_map", map);
            write_map(service, "gid_map", map);
        } else {
            map_self(service, "uid_map", uid, privileged);
            map_self(service, "gid_map", gid, privileged);
        }
        _exit(0);
    }

    close(ready[0]);
    if (!privileged && prctl(PR_SET_DUMPABLE, 1, 0, 0, 0) < 0)
        fail("allow writing ID maps");
    if (unshare(CLONE_NEWUSER) < 0)
        fail("unshare user namespace");
    if (write(ready[1], "x", 1) != 1)
        fail("notify mapper");
    close(ready[1]);
    if (!wait_success(helper))
        return 217;
    execvp(argv[6], argv + 6);
    fail(argv[6]);
}

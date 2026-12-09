#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <fnmatch.h>
#include <linux/bpf.h>
#include <netinet/in.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/sysmacros.h>
#include <unistd.h>

#define MAX_RULES 1024
#define MAX_INSNS 30000
#define READ BPF_DEVCG_ACC_READ
#define WRITE BPF_DEVCG_ACC_WRITE
#define MKNOD BPF_DEVCG_ACC_MKNOD
#define CHAR BPF_DEVCG_DEV_CHAR
#define BLOCK BPF_DEVCG_DEV_BLOCK
#define ANY_MINOR UINT32_MAX

struct network {
    int family;
    unsigned int prefix;
    unsigned char address[16];
    bool allow;
};

struct device {
    unsigned int kind, major, minor, access;
};

struct program {
    struct bpf_insn items[MAX_INSNS];
    unsigned int count;
};

static struct network networks[MAX_RULES];
static struct device devices[MAX_RULES];
static unsigned int network_count, device_count;

static _Noreturn void fail(const char *operation, const char *detail) {
    fprintf(stderr, "unit-cgroup-policy: %s: %s\n", operation, detail);
    exit(1);
}

static _Noreturn void system_error(const char *operation) {
    fail(operation, strerror(errno));
}

static int bpf(enum bpf_cmd command, union bpf_attr *args) {
    return syscall(SYS_bpf, command, args, sizeof(*args));
}

static unsigned int emit(struct program *p, uint8_t op, uint8_t dst,
                         uint8_t src, int16_t offset, int32_t value) {
    if (p->count == MAX_INSNS)
        fail("compile policy", "too many BPF instructions");
    unsigned int i = p->count++;
    p->items[i] = (struct bpf_insn) { op, dst, src, offset, value };
    return i;
}

static void next(struct program *p, unsigned int jump) {
    p->items[jump].off = (int16_t) (p->count - jump - 1);
}

static void mov(struct program *p, int dst, int src) {
    emit(p, BPF_ALU64 | BPF_MOV | BPF_X, dst, src, 0, 0);
}

static void imm(struct program *p, int dst, int val) {
    emit(p, BPF_ALU64 | BPF_MOV | BPF_K, dst, 0, 0, val);
}

static void finish(struct program *p, bool allow) {
    imm(p, BPF_REG_0, allow);
    emit(p, BPF_JMP | BPF_EXIT, 0, 0, 0, 0);
}

static void read_packet(struct program *p, int offset, int size) {
    mov(p, BPF_REG_1, BPF_REG_6);
    imm(p, BPF_REG_2, offset);
    mov(p, BPF_REG_3, BPF_REG_10);
    emit(p, BPF_ALU64 | BPF_ADD | BPF_K, BPF_REG_3, 0, 0, -16);
    imm(p, BPF_REG_4, size);
    imm(p, BPF_REG_5, BPF_HDR_START_NET);
    emit(p, BPF_JMP | BPF_CALL, 0, 0, 0, BPF_FUNC_skb_load_bytes_relative);
    unsigned int success = emit(p, BPF_JMP | BPF_JEQ | BPF_K, BPF_REG_0, 0, 0, 0);
    finish(p, false);
    next(p, success);
}

/* A /0 rule terminates this branch. The kernel rejects unreachable code. */
static bool network_rules(struct program *p, int family, bool allow) {
    for (unsigned int i = 0; i < network_count; ++i) {
        const struct network *rule = &networks[i];
        if (rule->family != family || rule->allow != allow)
            continue;
        unsigned int mismatch[4], count = 0;
        for (unsigned int word = 0; word * 32 < rule->prefix; ++word) {
            unsigned int bits = rule->prefix - word * 32;
            uint32_t mask = htonl(bits >= 32 ? UINT32_MAX : UINT32_MAX << (32 - bits));
            uint32_t address;
            memcpy(&address, rule->address + word * 4, sizeof(address));
            emit(p, BPF_LDX | BPF_MEM | BPF_W, BPF_REG_0, BPF_REG_10, -16 + word * 4, 0);
            emit(p, BPF_ALU | BPF_AND | BPF_K, BPF_REG_0, 0, 0, (int32_t) mask);
            mismatch[count++] = emit(p, BPF_JMP32 | BPF_JNE | BPF_K, BPF_REG_0, 0, 0,
                                     (int32_t) (address & mask));
        }
        finish(p, allow);
        if (!count)
            return true;
        while (count)
            next(p, mismatch[--count]);
    }
    return false;
}

static void network_program(struct program *p, bool ingress) {
    mov(p, BPF_REG_6, BPF_REG_1);
    read_packet(p, 0, 1);
    emit(p, BPF_LDX | BPF_MEM | BPF_B, BPF_REG_7, BPF_REG_10, -16, 0);
    emit(p, BPF_ALU | BPF_RSH | BPF_K, BPF_REG_7, 0, 0, 4);
    unsigned int other = emit(p, BPF_JMP | BPF_JNE | BPF_K, BPF_REG_7, 0, 0, 4);
    read_packet(p, ingress ? 12 : 16, 4);
    if (!network_rules(p, AF_INET, true) && !network_rules(p, AF_INET, false))
        finish(p, true);
    next(p, other);
    other = emit(p, BPF_JMP | BPF_JNE | BPF_K, BPF_REG_7, 0, 0, 6);
    read_packet(p, ingress ? 8 : 24, 16);
    if (!network_rules(p, AF_INET6, true) && !network_rules(p, AF_INET6, false))
        finish(p, true);
    next(p, other);
    finish(p, true);
}

static void add_network(const char *text, bool allow) {
    if (network_count == MAX_RULES)
        fail("parse network policy", "too many networks");
    struct network n = { .allow = allow };
    char *value = strdup(text);
    if (!value)
        system_error("copy network");
    char *slash = strchr(value, '/');
    if (slash)
        *slash++ = '\0';
    n.family = strchr(value, ':') ? AF_INET6 : AF_INET;
    n.prefix = n.family == AF_INET ? 32 : 128;
    if (slash) {
        char *end;
        unsigned long prefix = strtoul(slash, &end, 10);
        if (!*slash || *end || prefix > n.prefix)
            fail("invalid prefix length", text);
        n.prefix = prefix;
    }
    if (inet_pton(n.family, value, n.address) != 1)
        fail("invalid IP address or network", text);
    networks[network_count++] = n;
    free(value);
}

static void network_rule(const char *text, bool allow) {
    const char *v4 = NULL, *v6 = NULL;
    if (!strcmp(text, "any"))        { v4 = "0.0.0.0/0";     v6 = "::/0"; }
    else if (!strcmp(text, "localhost"))  { v4 = "127.0.0.0/8";   v6 = "::1/128"; }
    else if (!strcmp(text, "link-local")) { v4 = "169.254.0.0/16"; v6 = "fe80::/64"; }
    else if (!strcmp(text, "multicast"))  { v4 = "224.0.0.0/4";   v6 = "ff00::/8"; }
    if (v4) {
        add_network(v4, allow);
        add_network(v6, allow);
    } else {
        add_network(text, allow);
    }
}

static void add_device(unsigned int kind, unsigned int major, unsigned int minor,
                       unsigned int access) {
    if (device_count == MAX_RULES)
        fail("parse device policy", "too many devices");
    devices[device_count++] = (struct device) { kind, major, minor, access };
}

static void device_rule(const char *text) {
    char node[4096], mode[4] = "rwm", extra;
    int fields = sscanf(text, "%4095s %3s %c", node, mode, &extra);
    if (fields < 1 || fields > 2 || (fields == 2 && strlen(mode) != strspn(mode, "rwm")))
        fail("invalid device rule", text);
    unsigned int access = (strchr(mode, 'r') ? READ : 0) |
                          (strchr(mode, 'w') ? WRITE : 0) |
                          (strchr(mode, 'm') ? MKNOD : 0);
    if (!strncmp(node, "/dev/", 5)) {
        struct stat st;
        if (stat(node, &st) < 0) {
            if (errno == ENOENT) {
                fprintf(stderr, "unit-cgroup-policy: allowlisted device is absent: %s\n", node);
                return;
            }
            system_error(node);
        }
        if (!S_ISCHR(st.st_mode) && !S_ISBLK(st.st_mode))
            fail("expected a device node", node);
        add_device(S_ISCHR(st.st_mode) ? CHAR : BLOCK, major(st.st_rdev), minor(st.st_rdev), access);
        return;
    }
    unsigned int kind;
    const char *pattern;
    if (!strncmp(node, "char-", 5)) { kind = CHAR; pattern = node + 5; }
    else if (!strncmp(node, "block-", 6)) { kind = BLOCK; pattern = node + 6; }
    else fail("expected a /dev path, char- group or block- group", node);
    FILE *f = fopen("/proc/devices", "re");
    if (!f)
        system_error("open /proc/devices");
    char *line = NULL;
    size_t size = 0;
    unsigned int section = 0;
    while (getline(&line, &size, f) >= 0) {
        unsigned int major;
        char name[256];
        if (!strncmp(line, "Character devices:", 18)) section = CHAR;
        else if (!strncmp(line, "Block devices:", 14)) section = BLOCK;
        else if (section == kind && sscanf(line, "%u %255s", &major, name) == 2 &&
                 !fnmatch(pattern, name, 0))
            add_device(kind, major, ANY_MINOR, access);
    }
    if (ferror(f))
        system_error("read /proc/devices");
    free(line);
    fclose(f);
}

static void device_program(struct program *p) {
    emit(p, BPF_LDX | BPF_MEM | BPF_W, BPF_REG_2, BPF_REG_1,
         offsetof(struct bpf_cgroup_dev_ctx, access_type), 0);
    mov(p, BPF_REG_3, BPF_REG_2);
    emit(p, BPF_ALU | BPF_AND | BPF_K, BPF_REG_2, 0, 0, 0xffff);
    emit(p, BPF_ALU | BPF_RSH | BPF_K, BPF_REG_3, 0, 0, 16);
    emit(p, BPF_LDX | BPF_MEM | BPF_W, BPF_REG_4, BPF_REG_1,
         offsetof(struct bpf_cgroup_dev_ctx, major), 0);
    emit(p, BPF_LDX | BPF_MEM | BPF_W, BPF_REG_5, BPF_REG_1,
         offsetof(struct bpf_cgroup_dev_ctx, minor), 0);
    imm(p, BPF_REG_6, 0);
    for (unsigned int i = 0; i < device_count; ++i) {
        const struct device *d = &devices[i];
        unsigned int kind = emit(p, BPF_JMP32 | BPF_JNE | BPF_K, BPF_REG_2, 0, 0, d->kind);
        unsigned int major = emit(p, BPF_JMP32 | BPF_JNE | BPF_K, BPF_REG_4, 0, 0, d->major);
        unsigned int minor = 0;
        if (d->minor != ANY_MINOR)
            minor = emit(p, BPF_JMP32 | BPF_JNE | BPF_K, BPF_REG_5, 0, 0, d->minor);
        emit(p, BPF_ALU | BPF_OR | BPF_K, BPF_REG_6, 0, 0, d->access);
        next(p, kind);
        next(p, major);
        if (minor)
            next(p, minor);
    }
    emit(p, BPF_ALU | BPF_AND | BPF_X, BPF_REG_6, BPF_REG_3, 0, 0);
    unsigned int allowed = emit(p, BPF_JMP32 | BPF_JEQ | BPF_X, BPF_REG_6, BPF_REG_3, 0, 0);
    finish(p, false);
    next(p, allowed);
    finish(p, true);
}

static int prior_program(int group, enum bpf_attach_type hook, const char *name) {
    uint32_t ids[128];
    union bpf_attr query = { .query = {
        .target_fd = group, .attach_type = hook,
        .prog_ids = (uintptr_t) ids, .prog_cnt = sizeof(ids) / sizeof(*ids),
    } };
    if (bpf(BPF_PROG_QUERY, &query) < 0)
        system_error("query cgroup programs");
    for (unsigned int i = 0; i < query.query.prog_cnt; ++i) {
        union bpf_attr get = { .prog_id = ids[i] };
        int fd = bpf(BPF_PROG_GET_FD_BY_ID, &get);
        if (fd < 0)
            system_error("open attached cgroup program");
        struct bpf_prog_info info = { 0 };
        union bpf_attr describe = { .info = {
            .bpf_fd = fd, .info_len = sizeof(info), .info = (uintptr_t) &info,
        } };
        if (bpf(BPF_OBJ_GET_INFO_BY_FD, &describe) < 0)
            system_error("describe attached cgroup program");
        if (!strcmp((const char *) info.name, name))
            return fd;
        close(fd);
    }
    return -1;
}

static void install_policy(int group, enum bpf_attach_type hook, const char *name,
                           const struct program *program) {
    int previous = prior_program(group, hook, name);
    if (!program->count) {
        if (previous >= 0) {
            union bpf_attr remove = { .target_fd = group, .attach_bpf_fd = previous, .attach_type = hook };
            if (bpf(BPF_PROG_DETACH, &remove) < 0)
                system_error("remove cgroup policy");
            close(previous);
        }
        return;
    }
    char log[16384] = "";
    union bpf_attr load = {
        .prog_type = hook == BPF_CGROUP_DEVICE ? BPF_PROG_TYPE_CGROUP_DEVICE : BPF_PROG_TYPE_CGROUP_SKB,
        .expected_attach_type = hook, .insn_cnt = program->count,
        .insns = (uintptr_t) program->items, .license = (uintptr_t) "GPL",
        .log_buf = (uintptr_t) log, .log_size = sizeof(log), .log_level = 1,
    };
    snprintf(load.prog_name, sizeof(load.prog_name), "%s", name);
    int fd = bpf(BPF_PROG_LOAD, &load);
    if (fd < 0) {
        int saved = errno;
        if (*log)
            fputs(log, stderr);
        errno = saved;
        system_error("load cgroup policy");
    }
    union bpf_attr attach = { .target_fd = group, .attach_bpf_fd = fd, .attach_type = hook,
                             .attach_flags = BPF_F_ALLOW_MULTI };
    if (previous >= 0) {
        attach.attach_flags |= BPF_F_REPLACE;
        attach.replace_bpf_fd = previous;
    }
    if (bpf(BPF_PROG_ATTACH, &attach) < 0)
        system_error("apply cgroup policy");
    if (previous >= 0)
        close(previous);
    close(fd);
}

int main(int argc, char **argv) {
    if (argc < 2 || argc % 2)
        fail("usage", "unit-cgroup-policy CGROUP [--allow CIDR] [--deny CIDR] [--devices POLICY] [--device 'NODE rwm']");
    const char *device_policy = "auto";
    bool restrict_devices = false;
    for (int i = 2; i < argc; i += 2) {
        const char *key = argv[i], *value = argv[i + 1];
        if (!strcmp(key, "--allow") || !strcmp(key, "--deny"))
            network_rule(value, !strcmp(key, "--allow"));
        else if (!strcmp(key, "--devices"))
            device_policy = value;
        else if (!strcmp(key, "--device")) {
            restrict_devices = true;
            device_rule(value);
        } else
            fail("unknown option", key);
    }
    if (!strcmp(device_policy, "closed") || (!strcmp(device_policy, "auto") && restrict_devices)) {
        for (unsigned int i = 3; i <= 9; ++i)
            if (i != 4 && i != 6)
                add_device(CHAR, 1, i, READ | WRITE | MKNOD);
        add_device(CHAR, 5, 0, READ | WRITE | MKNOD);
        add_device(CHAR, 5, 2, READ | WRITE | MKNOD);
        device_rule("char-pts rw");
        restrict_devices = true;
    } else if (!strcmp(device_policy, "strict"))
        restrict_devices = true;
    else if (strcmp(device_policy, "auto"))
        fail("unknown DevicePolicy", device_policy);

    int group = open(argv[1], O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (group < 0)
        system_error(argv[1]);
    struct program program = { 0 };
    if (network_count)
        network_program(&program, true);
    install_policy(group, BPF_CGROUP_INET_INGRESS, "nixith_ip_in", &program);
    program.count = 0;
    if (network_count)
        network_program(&program, false);
    install_policy(group, BPF_CGROUP_INET_EGRESS, "nixith_ip_out", &program);
    program.count = 0;
    if (restrict_devices)
        device_program(&program);
    install_policy(group, BPF_CGROUP_DEVICE, "nixith_dev", &program);
    close(group);
}

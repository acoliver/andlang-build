/* hardlink-exec.c: does macOS kill a freshly written executable that is
 * run through one hard-link name just after another of its names is made
 * or removed?
 *
 *   hardlink-exec BINARY DIR ITERATIONS VARIANT
 *
 * Each iteration copies BINARY to a new file (a new inode, as a build's
 * linker output is), gives it names the way andlang-build does, runs it
 * with no arguments, and records how it ended. It prints how many runs
 * were killed by a signal, and for each the CPU time and peak memory the
 * kernel reports for the child, beside the least and median of the runs
 * that were not killed.
 *
 * The names andlang-build gives a program:
 *   blobs/7a/DIGEST.x        the store blob
 *   pins/DIGEST.x            this build's pin, a hard link, removed after
 *   view/prog.tmp -> prog    the worktree view, a hard link, renamed
 *
 * VARIANT:
 *   full      blob, pin, view linked from the pin, pin removed, run view
 *   keep-pin  the same, but the pin is not removed before the run
 *   no-pin    blob, view linked from the blob, run view
 *   copy      blob, view is a separate copy of the bytes, run view
 *   clone     blob, view is a copy-on-write clone (clonefile), run view
 *   blob      blob only, run the blob by its own name
 */
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/clonefile.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#define DIGEST "7a20a83996c5c68f22706adc7a271f2792d5172eb3b352bfe14807327d17e0be.x"

static void die(const char *what, const char *path) {
    fprintf(stderr, "%s %s: %s\n", what, path, strerror(errno));
    exit(2);
}

static long long usec(struct timeval t) {
    return (long long)t.tv_sec * 1000000 + t.tv_usec;
}

static int by_value(const void *a, const void *b) {
    long long x = *(const long long *)a, y = *(const long long *)b;
    return (x > y) - (x < y);
}

static void copy_to(const char *bytes, size_t len, const char *path) {
    int fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0600);
    if (fd < 0) die("create", path);
    if (write(fd, bytes, len) != (ssize_t)len) die("write", path);
    if (fsync(fd) != 0) die("fsync", path);
    if (fchmod(fd, 0555) != 0) die("chmod", path);
    close(fd);
}

int main(int argc, char **argv) {
    if (argc != 5) {
        fprintf(stderr, "usage: hardlink-exec BINARY DIR ITERATIONS full|keep-pin|no-pin|copy|clone|blob\n");
        return 2;
    }
    const char *variant = argv[4];
    int iterations = atoi(argv[3]);

    int in = open(argv[1], O_RDONLY);
    if (in < 0) die("open", argv[1]);
    struct stat st;
    fstat(in, &st);
    size_t len = (size_t)st.st_size;
    char *bytes = malloc(len);
    if (read(in, bytes, len) != (ssize_t)len) die("read", argv[1]);
    close(in);

    int killed = 0, failed = 0, ok = 0;
    long long *ok_cpu = calloc((size_t)iterations, sizeof *ok_cpu);
    long long *ok_rss = calloc((size_t)iterations, sizeof *ok_rss);
    int first_signal = 0;
    char dir[1024], blobs[1100], pins[1100], view[1100];
    char blob[1300], pin[1300], tmp[1300], prog[1300], stage[1300];
    for (int i = 0; i < iterations; i++) {
        snprintf(dir, sizeof dir, "%s/it%d", argv[2], i);
        snprintf(blobs, sizeof blobs, "%s/blobs", dir);
        snprintf(pins, sizeof pins, "%s/pins", dir);
        snprintf(view, sizeof view, "%s/view", dir);
        snprintf(stage, sizeof stage, "%s/staged", dir);
        snprintf(blob, sizeof blob, "%s/%s", blobs, DIGEST);
        snprintf(pin, sizeof pin, "%s/%s", pins, DIGEST);
        snprintf(tmp, sizeof tmp, "%s/prog.tmp", view);
        snprintf(prog, sizeof prog, "%s/prog", view);
        if (mkdir(dir, 0755) || mkdir(blobs, 0755) || mkdir(pins, 0755) || mkdir(view, 0755)) die("mkdir", dir);

        /* The store: staged, then renamed into place as the blob. */
        copy_to(bytes, len, stage);
        if (rename(stage, blob) != 0) die("rename", blob);

        const char *run = prog;
        if (strcmp(variant, "full") == 0 || strcmp(variant, "keep-pin") == 0) {
            if (link(blob, pin) != 0) die("link", pin);
            if (link(pin, tmp) != 0) die("link", tmp);
            if (rename(tmp, prog) != 0) die("rename", prog);
            if (strcmp(variant, "full") == 0 && unlink(pin) != 0) die("unlink", pin);
        } else if (strcmp(variant, "no-pin") == 0) {
            if (link(blob, tmp) != 0) die("link", tmp);
            if (rename(tmp, prog) != 0) die("rename", prog);
        } else if (strcmp(variant, "copy") == 0) {
            copy_to(bytes, len, tmp);
            if (rename(tmp, prog) != 0) die("rename", prog);
        } else if (strcmp(variant, "clone") == 0) {
            if (clonefile(blob, tmp, 0) != 0) die("clonefile", tmp);
            if (rename(tmp, prog) != 0) die("rename", prog);
        } else if (strcmp(variant, "blob") == 0) {
            run = blob;
        } else {
            fprintf(stderr, "unknown variant %s\n", variant);
            return 2;
        }

        pid_t pid = fork();
        if (pid < 0) die("fork", "");
        if (pid == 0) {
            int null = open("/dev/null", O_WRONLY);
            dup2(null, 1);
            dup2(null, 2);
            execl(run, run, (char *)NULL);
            _exit(127);
        }
        int status = 0;
        struct rusage ru;
        memset(&ru, 0, sizeof ru);
        wait4(pid, &status, 0, &ru);
        long long cpu = usec(ru.ru_utime) + usec(ru.ru_stime);
        if (WIFSIGNALED(status)) {
            killed++;
            if (!first_signal) first_signal = WTERMSIG(status);
            printf("killed: run %d, signal %d, cpu %lld us (user %lld, system %lld), peak memory %ld bytes\n",
                   i, WTERMSIG(status), cpu, usec(ru.ru_utime), usec(ru.ru_stime), ru.ru_maxrss);
            fflush(stdout);
        } else if (WEXITSTATUS(status) != 0) {
            failed++;
        } else {
            ok_cpu[ok] = cpu;
            ok_rss[ok] = ru.ru_maxrss;
            ok++;
        }

        unlink(prog);
        unlink(pin);
        unlink(blob);
        rmdir(view);
        rmdir(pins);
        rmdir(blobs);
        rmdir(dir);
    }
    printf("%-9s %d runs: %d ok, %d killed by a signal (first: %d), %d other failures\n",
           variant, iterations, ok, killed, first_signal, failed);
    if (ok > 0) {
        qsort(ok_cpu, (size_t)ok, sizeof *ok_cpu, by_value);
        qsort(ok_rss, (size_t)ok, sizeof *ok_rss, by_value);
        printf("runs not killed: cpu least %lld us, median %lld us; peak memory least %lld, median %lld bytes\n",
               ok_cpu[0], ok_cpu[ok / 2], ok_rss[0], ok_rss[ok / 2]);
    }
    return 0;
}

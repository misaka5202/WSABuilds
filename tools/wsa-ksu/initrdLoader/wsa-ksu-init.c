/* SPDX-License-Identifier: GPL-2.0-only */
/* x86_64 Linux only: load in PID 1, restore /init, preserve argv/envp. */
#if !defined(__linux__) || !defined(__x86_64__)
#error Build for x86_64 Linux
#endif

static long raw(long nr, long a, long b, long c)
{
    long result;
    __asm__ volatile("syscall" : "=a"(result)
                     : "a"(nr), "D"(a), "S"(b), "d"(c)
                     : "rcx", "r11", "memory", "cc");
    return result;
}

static void text(long fd, const char *s)
{
    long n = 0;
    while (s[n])
        ++n;
    while (n > 0) {
        long written = raw(1, fd, (long)s, n);
        if (written == -4)
            continue;
        if (written <= 0)
            break;
        s += written;
        n -= written;
    }
}

static void status(long fd, const char *message, long result)
{
    char line[192], digits[24];
    long n = 0, k = 0;
    const char prefix[] = "<6>wsa_ksu_init: ";
    unsigned long magnitude;
    for (long i = 0; prefix[i]; ++i)
        line[n++] = prefix[i];
    for (long i = 0; message[i] && n < 140; ++i)
        line[n++] = message[i];
    line[n++] = ' ';
    if (result < 0)
        line[n++] = '-';
    magnitude = result < 0 ? 0UL - (unsigned long)result : (unsigned long)result;
    do {
        digits[k++] = '0' + magnitude % 10;
        magnitude /= 10;
    } while (magnitude);
    while (k)
        line[n++] = digits[--k];
    line[n++] = '\n';
    line[n] = 0;
    text(fd, line);
}

__attribute__((used, noreturn)) void loader_main(long *stack)
{
    long argc = stack[0];
    char **argv = (char **)(stack + 1);
    char **envp = argv + argc + 1;
    static const char *const modules[] = { "/kernelsu.ko", "/nomount.ko" };
    unsigned long i;
    long logfd, modulefd, result;

    if (raw(39, 0, 0, 0) != 1) {
        text(2, "wsa_ksu_init: PID 1 only; no module loaded\n");
        raw(231, 64, 0, 0);
        for (;;) {}
    }

    /* Dedicated temporary device avoids changing mini_init's /dev setup. */
    raw(133, (long)"/ksu-kmsg", 0020600, 0x10b);
    logfd = raw(2, (long)"/ksu-kmsg", 1 | 0x800 | 0x80000, 0);
    if (logfd < 0)
        logfd = 2;
    status(logfd, "PID", 1);

    /* Load every module shipped in this ramdisk, in order. */
    for (i = 0; i < sizeof(modules) / sizeof(modules[0]); ++i) {
        modulefd = raw(2, (long)modules[i], 0x80000, 0);
        if (modulefd < 0) {
            status(logfd, modules[i], modulefd);
            continue;
        }
        /* No ignored CRC/signature checks and no shell-root override. */
        result = raw(313, modulefd, (long)"", 0);
        status(logfd, modules[i], result);
        raw(3, modulefd, 0, 0);
        raw(87, (long)modules[i], 0, 0);
    }

    /* Restore the exact original pathname before mini_init can re-exec it. */
    result = raw(82, (long)"/init.wsa", (long)"/init", 0);
    status(logfd, "restore init result", result);
    if (logfd != 2)
        raw(3, logfd, 0, 0);
    raw(87, (long)"/ksu-kmsg", 0, 0);
    raw(59, (long)(result < 0 ? "/init.wsa" : "/init"), (long)argv, (long)envp);

    /* PID 1 must never exit if the original init unexpectedly cannot run. */
    text(2, "wsa_ksu_init: original init exec failed; restart with original initrd\n");
    for (;;)
        raw(34, 0, 0, 0);
}

__asm__(".text\n"
        ".global _start\n"
        ".type _start,@function\n"
        "_start:\n"
        "xor %ebp,%ebp\n"
        "mov %rsp,%rdi\n"
        "and $-16,%rsp\n"
        "call loader_main\n"
        "ud2\n"
        ".size _start,.-_start\n"
        ".section .note.GNU-stack,\"\",@progbits\n");

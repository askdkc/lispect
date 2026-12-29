// Quote a UTF-8 argv for the Microsoft C runtime. Only backslashes before
// quotes (including the closing quote) need to be doubled.
static char *win_command_line(const char *const *av) {
    size_t cap = 1;
    for (size_t i = 0; av[i]; ++i) {
        size_t n = strlen(av[i]);
        if (n > 131072 || cap > 262144) return NULL;
        cap += 2*n + 3;
    }
    char *line = malloc(cap);
    if (!line) return NULL;
    char *out = line;
    for (size_t i = 0; av[i]; ++i) {
        if (i) *out++ = ' ';
        *out++ = '"';
        for (const char *s = av[i];;) {
            size_t n = strspn(s, "\\");
            s += n;
            size_t count = (*s == '"' || !*s) ? 2*n : n;
            memset(out, '\\', count);
            out += count;
            if (!*s) break;
            if (*s == '"') *out++ = '\\';
            *out++ = *s++;
        }
        *out++ = '"';
    }
    *out = 0;
    return line;
}

static size_t win_solver_lines(char *s) {
    size_t n = 0;
    for (const char *p = s; *p; ++p) {
        if (*p == '\r' && p[1] == '\n') continue;
        s[n++] = *p;
    }
    s[n] = 0;
    return n;
}

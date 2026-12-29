// Hosted x86-64 Windows runtime. All process and filesystem calls use
// wide strings. Compiler and solver arguments never pass through cmd.exe.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include "lispect-win-argv.h"

static wchar_t *win_wide(const char *s) {
    int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s, -1, NULL, 0);
    if (!n) die("invalid UTF-8");
    wchar_t *w = calloc(n, sizeof *w);
    if (!w || !MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s, -1, w, n))
        die("cannot convert UTF-8");
    return w;
}

static char *win_utf8(const wchar_t *w) {
    int n = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, w, -1, NULL, 0, NULL, NULL);
    if (!n) die("invalid UTF-16");
    char *s = malloc(n);
    if (!s || !WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, w, -1, s, n, NULL, NULL))
        die("cannot convert UTF-16");
    return s;
}

static const char *win_module(void) {
    static char *path;
    if (!path) {
        wchar_t name[32768];
        DWORD len = GetModuleFileNameW(NULL, name, 32768);
        if (!len || len >= 32768) die("cannot locate executable");
        path = win_utf8(name);
    }
    return path;
}

static const char *win_runtime(void) {
    const char *env = getenv("LISPECT_RUNTIME_DIR");
    if (env && *env) return env;
    static char *dir;
    if (!dir) {
        dir = strdup(win_module());
        if (!dir) die("out of memory");
        char *slash = strrchr(dir, '\\');
        if (!slash) die("missing runtime directory");
        slash[1] = 0;
    }
    return dir;
}

// Only explicitly named paths and executables on PATH are eligible.
// SearchPath's implicit search order would also include the caller's cwd.
static wchar_t *win_executable(const char *program) {
    wchar_t *name = win_wide(program);
    if (wcspbrk(name, L"\\/:")) return name;
    const wchar_t *path = _wgetenv(L"PATH");
    wchar_t *exe = calloc(32768, sizeof *exe);
    if (!exe) die("out of memory");
    DWORD n = path && *path ? SearchPathW(path, name, L".exe", 32768, exe, NULL) : 0;
    free(name);
    if (!n || n >= 32768) { free(exe); return NULL; }
    return exe;
}

// Duplicate only the three streams for this launch. In particular no
// unrelated temporary file or parent process handle reaches the child.
static DWORD win_spawn(const char *const *av, const HANDLE streams[3]) {
    publish_stdout();
    wchar_t *exe = win_executable(av[0]);
    if (!exe) return 127;
    char *line = win_command_line(av);
    wchar_t *cmd = line ? win_wide(line) : NULL;
    free(line);
    if (!cmd || wcslen(cmd) >= 32767) { free(cmd); free(exe); return 126; }

    DWORD status = 126;
    STARTUPINFOEXW info = {0};
    info.StartupInfo.cb = sizeof info;
    info.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
    HANDLE inherited[3] = {0};
    HANDLE self = GetCurrentProcess();
    SIZE_T size = 0;
    InitializeProcThreadAttributeList(NULL, 1, 0, &size);
    info.lpAttributeList = malloc(size);
    if (!info.lpAttributeList || !InitializeProcThreadAttributeList(info.lpAttributeList, 1, 0, &size))
        die("cannot initialize child process");
    DWORD ids[] = {STD_INPUT_HANDLE, STD_OUTPUT_HANDLE, STD_ERROR_HANDLE};
    for (int i = 0; i < 3; ++i) {
        HANDLE h = streams && streams[i] ? streams[i] : GetStdHandle(ids[i]);
        if (!h || h == INVALID_HANDLE_VALUE) {
            SECURITY_ATTRIBUTES sa = {sizeof sa, NULL, TRUE};
            inherited[i] = CreateFileW(L"NUL", i ? GENERIC_WRITE : GENERIC_READ,
                FILE_SHARE_READ | FILE_SHARE_WRITE, &sa, OPEN_EXISTING, 0, NULL);
            if (inherited[i] == INVALID_HANDLE_VALUE) goto done;
        } else if (!DuplicateHandle(self, h, self, &inherited[i], 0, TRUE, DUPLICATE_SAME_ACCESS))
            goto done;
    }
    info.StartupInfo.hStdInput = inherited[0];
    info.StartupInfo.hStdOutput = inherited[1];
    info.StartupInfo.hStdError = inherited[2];
    if (!UpdateProcThreadAttribute(info.lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
                                   inherited, sizeof inherited, NULL, NULL)) goto done;
    PROCESS_INFORMATION child;
    if (CreateProcessW(exe, cmd, NULL, NULL, TRUE, EXTENDED_STARTUPINFO_PRESENT,
                       NULL, NULL, &info.StartupInfo, &child)) {
        CloseHandle(child.hThread);
        if (WaitForSingleObject(child.hProcess, INFINITE) != WAIT_OBJECT_0 ||
            !GetExitCodeProcess(child.hProcess, &status)) die("cannot wait for process");
        CloseHandle(child.hProcess);
    } else if (GetLastError() == ERROR_FILE_NOT_FOUND || GetLastError() == ERROR_PATH_NOT_FOUND)
        status = 127;
done:
    for (int i = 0; i < 3; ++i)
        if (inherited[i] && inherited[i] != INVALID_HANDLE_VALUE) CloseHandle(inherited[i]);
    DeleteProcThreadAttributeList(info.lpAttributeList);
    free(info.lpAttributeList);
    free(exe);
    free(cmd);
    return status;
}

static void win_temp_root(wchar_t *path) {
    DWORD n = GetTempPathW(MAX_PATH, path);
    if (!n || n >= MAX_PATH) die("cannot locate temporary directory");
}

static void win_temp_name(wchar_t *path, const wchar_t *root) {
    static unsigned serial;
    int n = swprintf(path, MAX_PATH, L"%lslispect-%lu-%u", root, GetCurrentProcessId(), ++serial);
    if (n <= 0 || n >= MAX_PATH) die("temporary path too long");
}

// File-backed streams avoid deadlock when a child writes before reading.
// CREATE_NEW prevents collisions and the last handle closes the file.
static HANDLE win_stream(void) {
    wchar_t root[MAX_PATH], name[MAX_PATH];
    win_temp_root(root);
    for (int i = 0; i < 128; ++i) {
        win_temp_name(name, root);
        HANDLE h = CreateFileW(name, GENERIC_READ | GENERIC_WRITE, 0, NULL, CREATE_NEW,
                               FILE_ATTRIBUTE_TEMPORARY | FILE_FLAG_DELETE_ON_CLOSE, NULL);
        if (h != INVALID_HANDLE_VALUE) return h;
        if (GetLastError() != ERROR_FILE_EXISTS) break;
    }
    die("cannot stage process stream");
}

static bool win_write(HANDLE h, const char *s) {
    size_t len = strlen(s);
    DWORD written;
    return len <= MAXDWORD && WriteFile(h, s, (DWORD)len, &written, NULL) && written == len;
}

static void win_rewind(HANDLE h) {
    LARGE_INTEGER start = {0};
    if (!SetFilePointerEx(h, start, NULL, FILE_BEGIN)) die("cannot seek process stream");
}

static V win_read(HANDLE h) {
    LARGE_INTEGER size;
    if (!GetFileSizeEx(h, &size) || size.QuadPart < 0 || size.QuadPart > MAXDWORD)
        die("invalid process output size");
    DWORD n = (DWORD)size.QuadPart, got;
    win_rewind(h);
    Object *o = alloc_obj((size_t)n + 1);
    if (!ReadFile(h, o->data, n, &got, NULL) || got != n || memchr(o->data, 0, n))
        die("expected text output");
    return ref(o);
}

static DWORD win_capture(const char *const *av, V input, HANDLE out, HANDLE err) {
    HANDLE streams[3] = {win_stream(), out, err};
    if (!win_write(streams[0], str(input))) die("cannot stage input");
    win_rewind(streams[0]);
    DWORD status = win_spawn(av, streams);
    CloseHandle(streams[0]);
    return status;
}

static V p_process(V command, V input) {
    const char *program = str(p_tag(command));
    const char **av = calloc(command.o->len + 3, sizeof *av);
    if (!av) die("out of memory");
    size_t n = 0;
    av[n++] = *program ? program : win_module();
#ifdef LISPECT_ROSETTA_VM
    // The runner shifts args by one before entering the guest.
    if (!*program) av[n++] = args[-1];
#endif
    for (size_t i = 0; i < command.o->len; ++i)
        av[n++] = str(p_tag(command.o->items[i]));
    HANDLE out = win_stream(), err = win_stream();
    DWORD status = win_capture(av, input, out, err);
    free(av);
    V *s = enter(2);
    s[0] = p_decimal(num(status));
    s[1] = p_node(s[0]);
    s[0] = win_read(out);
    p_push(s[1], p_node(s[0]));
    s[0] = win_read(err);
    p_push(s[1], p_node(s[0]));
    CloseHandle(out);
    CloseHandle(err);
    return leave(s, s[1]);
}

static V solver_request(V input, bool optional) {
    const char *z3 = getenv("LISPECT_Z3");
    const char *av[] = {z3 && *z3 ? z3 : "z3.exe", "-in", "-smt2", NULL};
    HANDLE out = win_stream();
    DWORD status = win_capture(av, input, out, NULL);
    V answer = status ? lit("") : win_read(out);
    CloseHandle(out);
    if (status || !answer.o->textlen) {
        if (optional) return lit("unknown\n");
        die("E_SOLVER: Z3 unavailable or failed");
    }
    answer.o->textlen = win_solver_lines(answer.o->data);
    return answer;
}

// Compile in a dedicated directory. For build, stage beside the destination
// so the replacement never crosses volumes or exposes partial output.
typedef struct {
    wchar_t dir[MAX_PATH], source[MAX_PATH], exe[MAX_PATH];
} WinBuild;

static void win_cleanup(WinBuild *work) {
    DeleteFileW(work->source);
    DeleteFileW(work->exe);
    RemoveDirectoryW(work->dir);
}

static void win_compile(WinBuild *work, const char *code, const wchar_t *dest) {
    if (strncmp(code, "#include \"lispect.h\"", 20))
        die("E_BUILD: expected serial C backend");
    wchar_t root[MAX_PATH];
    if (dest) {
        wchar_t *leaf;
        DWORD n = GetFullPathNameW(dest, MAX_PATH, root, &leaf);
        if (!n || n >= MAX_PATH || !leaf) die("E_BUILD: invalid output path");
        *leaf = 0;
    } else win_temp_root(root);
    for (int i = 0; ; ++i) {
        win_temp_name(work->dir, root);
        if (wcslen(work->dir) + 10 >= MAX_PATH) die("E_BUILD: temporary path too long");
        if (CreateDirectoryW(work->dir, NULL)) break;
        if (GetLastError() != ERROR_ALREADY_EXISTS || i >= 127) die("E_BUILD: cannot stage output");
    }
    swprintf(work->source, MAX_PATH, L"%ls\\main.c", work->dir);
    swprintf(work->exe, MAX_PATH, L"%ls\\app.exe", work->dir);
    HANDLE file = CreateFileW(work->source, GENERIC_WRITE, 0, NULL, CREATE_NEW, 0, NULL);
    bool ok = file != INVALID_HANDLE_VALUE && win_write(file, code);
    if (file != INVALID_HANDLE_VALUE && !CloseHandle(file)) ok = false;
    if (ok) {
        const char *zig = getenv("LISPECT_ZIG");
        char *source = win_utf8(work->source), *exe = win_utf8(work->exe);
        const char *av[] = {zig && *zig ? zig : "zig.exe", "cc", "-target",
            "x86_64-windows-gnu", "-std=c11", "-municode", "-O2", "-s",
            "-I", win_runtime(), source, "-o", exe, NULL};
        ok = win_spawn(av, NULL) == 0;
        free(source);
        free(exe);
    }
    DeleteFileW(work->source);
    if (!ok) {
        win_cleanup(work);
        die("E_BUILD: Windows build failed (check Zig and Lispect headers)");
    }
}

static bool win_file_id(const wchar_t *path, BY_HANDLE_FILE_INFORMATION *id) {
    HANDLE h = CreateFileW(path, 0, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                            NULL, OPEN_EXISTING, 0, NULL);
    if (h == INVALID_HANDLE_VALUE) return false;
    BOOL found = GetFileInformationByHandle(h, id);
    CloseHandle(h);
    return found != FALSE;
}

static V p_build(V code, V src, V out) {
    wchar_t *input = win_wide(str(src)), *dest = win_wide(str(out));
    BY_HANDLE_FILE_INFORMATION a, b;
    if (win_file_id(input, &a) && win_file_id(dest, &b) &&
        a.dwVolumeSerialNumber == b.dwVolumeSerialNumber &&
        a.nFileIndexHigh == b.nFileIndexHigh && a.nFileIndexLow == b.nFileIndexLow)
        die("output would overwrite source");
    free(input);
    WinBuild work;
    win_compile(&work, str(code), dest);
    BOOL ok = MoveFileExW(work.exe, dest, MOVEFILE_REPLACE_EXISTING);
    win_cleanup(&work);
    free(dest);
    if (!ok) die("E_BUILD: cannot publish executable");
    return num(0);
}

static V p_run(V code, V skip) {
    if (skip.n < 0 || skip.n > nargs) die("invalid argument offset");
    WinBuild work;
    win_compile(&work, str(code), NULL);
    char *exe = win_utf8(work.exe);
    const char **av = calloc(nargs - skip.n + 2, sizeof *av);
    if (!av) die("out of memory");
    av[0] = exe;
    for (int i = skip.n; i < nargs; ++i) av[1+i-skip.n] = args[i];
    DWORD status = win_spawn(av, NULL);
    free(av);
    free(exe);
    win_cleanup(&work);
    if (status) exit((int)status);
    return num(0);
}
static V p_console(V operation, V data) {
    const char *op = str(operation);
    publish_stdout();
    if (!strcmp(op, "stderr")) {
        fputs(str(data), stderr);
        return lit("");
    }
    if (!strcmp(op, "tty")) return lit(_isatty(0) && _isatty(1) ? "yes" : "");
    if (!strcmp(op, "escape")) return lit("\033");
    if (!strcmp(op, "runtime")) return lit(win_runtime());
    if (!strcmp(op, "key")) {
        int c = _getch();
        if (c <= 0) return lit("");
        Object *o = alloc_obj(2);
        o->data[0] = c;
        return ref(o);
    }
    if (!strcmp(op, "line")) {
        size_t n = 0, cap = 128;
        char *line = malloc(cap);
        if (!line) die("out of memory");
        for (int c; (c = getchar()) != EOF;) {
            if (!c) die("NUL in input");
            if (n == cap) {
                if (cap > SIZE_MAX/2) die("line too long");
                line = realloc(line, cap *= 2);
                if (!line) die("out of memory");
            }
            if (c == '\n' && n && line[n-1] == '\r') --n;
            line[n++] = c;
            if (c == '\n') break;
        }
        Object *o = alloc_obj(n + 1);
        memcpy(o->data, line, n);
        free(line);
        return ref(o);
    }
    if (!strcmp(op, "load-history") || !strcmp(op, "save-history")) return lit("");
    die("unknown console operation");
}

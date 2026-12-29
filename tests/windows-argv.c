// Portable tests for the exact text passed to CreateProcessW and the
// conversion of Windows solver output to the compiler's line protocol.
#include <assert.h>
#include <stdlib.h>
#include <string.h>
#include "lispect-win-argv.h"

int main(void) {
    const char *args[] = {"C:\\Program Files\\tool.exe", "", "a b", "日本語",
                          "a\\\"b\\", "x\\\\", "& | < > %PATH%", NULL};
    char *line = win_command_line(args);
    assert(line && !strcmp(line,
        "\"C:\\Program Files\\tool.exe\" \"\" \"a b\" \"日本語\" "
        "\"a\\\\\\\"b\\\\\" \"x\\\\\\\\\" \"& | < > %PATH%\""));
    free(line);
    char result[] = "sat\r\nunsat\r\nunknown\n";
    assert(win_solver_lines(result) == strlen("sat\nunsat\nunknown\n"));
    assert(!strcmp(result, "sat\nunsat\nunknown\n"));
    return 0;
}

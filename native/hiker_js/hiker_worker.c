#include <fcntl.h>
#include <io.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

__declspec(dllimport) char *dtv_hiker_eval(const char *source, size_t length);
__declspec(dllimport) void dtv_hiker_free(char *value);

int main(void) {
    const size_t limit = 16 * 1024 * 1024;
    _setmode(_fileno(stdin), _O_BINARY);
    _setmode(_fileno(stdout), _O_BINARY);
    char *source = malloc(limit + 1);
    if (!source) return 1;
    size_t size = fread(source, 1, limit + 1, stdin);
    if (ferror(stdin) || size > limit) {
        free(source);
        return 2;
    }
    source[size] = '\0';
    char *result = dtv_hiker_eval(source, size);
    free(source);
    if (!result) return 3;
    const size_t length = strlen(result);
    const size_t written = fwrite(result, 1, length, stdout);
    dtv_hiker_free(result);
    return written == length ? 0 : 4;
}

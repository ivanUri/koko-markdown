#include "koko_markdown.h"

#include <stdlib.h>
#include <string.h>

int main(void) {
    const unsigned char input[] = "<p>Hello <strong>C ABI</strong></p>";
    size_t required = 0;
    if (koko_markdown_abi_version() != 1) return 1;
    if (koko_markdown_convert(input, sizeof(input) - 1, NULL, 0, &required) != 1) return 2;
    if (required == 0) return 3;

    unsigned char *output = (unsigned char *)malloc(required);
    if (output == NULL) return 4;
    size_t written = 0;
    const int status = koko_markdown_convert(input, sizeof(input) - 1, output, required, &written);
    const char expected[] = "Hello **C ABI**";
    const int ok = status == 0 && written == sizeof(expected) - 1 &&
        memcmp(output, expected, sizeof(expected) - 1) == 0;
    free(output);
    if (!ok) return 5;
    if (koko_markdown_convert(NULL, 1, NULL, 0, &written) != 3) return 6;
    return 0;
}

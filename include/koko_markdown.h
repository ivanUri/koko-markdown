#ifndef KOKO_MARKDOWN_H
#define KOKO_MARKDOWN_H
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
unsigned int koko_markdown_abi_version(void);
/* Output is UTF-8 bytes, not NUL terminated. Query with NULL, 0.
 * 0 success, 1 insufficient capacity, 2 conversion error, 3 invalid arguments. */
int koko_markdown_convert(const unsigned char *input, size_t input_len,
    unsigned char *output, size_t capacity, size_t *required);
#ifdef __cplusplus
}
#endif
#endif

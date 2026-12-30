#include "kernel.h"

static I crc(I n) {
  B *s = malloc(n);
  for (I i = 0; i < n; i++) s[i] = i * 7 + (i >> 8);
  uint32_t t[256];
  for (I i = 0; i < 256; i++) {
    uint32_t c = i;
    for (int k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >> 1) : c >> 1;
    t[i] = c;
  }
  uint32_t c = 0xffffffff;
  for (I i = 0; i < n; i++) c = t[(c ^ s[i]) & 255] ^ (c >> 8);
  free(s);
  return c ^ 0xffffffff;
}
RUN(crc(20000000))

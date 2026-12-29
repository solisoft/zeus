// Texts, and the numbers that are written in them. A text is made of bytes, in
// UTF-8. What cuts one gives parts of it, without a copy. Any bytes are a text,
// so nothing here trusts them to be right: a character starts at the first byte
// of the text, and at each one that UTF-8 does not say to continue another.
#include "letters.h"

// ---- strings ---------------------------------------------------------------

// What would not fit is as good as no memory.
static char *room(ZArena *a, int64_t count, int64_t each, int64_t more) {
  int64_t bytes;
  if (__builtin_mul_overflow(count, each, &bytes) || __builtin_add_overflow(bytes, more, &bytes) || bytes > INT64_MAX / 2)
    bytes = INT64_MAX / 2;
  return zs_alloc(a, bytes);
}

void zs_concat(ZStr *out, ZArena *a, const ZStr *parts, int64_t n) {
  int64_t len = 0;
  for (int64_t i = 0; i < n; i++) len += parts[i].len;
  char *p = zs_alloc(a, len), *w = p;
  for (int64_t i = 0; i < n; i++) {
    memcpy(w, parts[i].ptr, (size_t)parts[i].len);
    w += parts[i].len;
  }
  *out = (ZStr){p, len};
}

int32_t zs_str_cmp(const ZStr *a, const ZStr *b) {
  int64_t n = a->len < b->len ? a->len : b->len;
  int c = memcmp(a->ptr, b->ptr, (size_t)n);
  return c ? c : (a->len > b->len) - (a->len < b->len);
}

void zs_str_slice(ZStr *out, const ZStr *s, int64_t from, int64_t count, int32_t line, int32_t col) {
  if (from < 0 || from > s->len) zs_fail_index(from, s->len, line, col);
  if (count < 0) zs_fail(line, col, "`byteslice` needs a count of 0 or more");
  int64_t left = s->len - from;
  *out = (ZStr){s->ptr + from, count < left ? count : left};
}

ZArray *zs_str_bytes(ZArena *a, const ZStr *s) {
  ZArray *x = zs_array_new(a, s->len, 1, 0, 0);
  memcpy(x->data, s->ptr, (size_t)s->len);
  return x;
}

void zs_bytes_str(ZStr *out, ZArena *a, const ZArray *x) {
  char *p = zs_alloc(a, x->len);
  memcpy(p, x->data, (size_t)x->len);
  *out = (ZStr){p, x->len};
}

// ---- characters ------------------------------------------------------------

static int continues(char c) { return (c & 0xC0) == 0x80; }

int64_t zs_str_chars(const ZStr *s) {
  int64_t n = s->len && continues(s->ptr[0]);
  for (int64_t i = 0; i < s->len; i++) n += (s->ptr[i] & 0xC0) != 0x80;
  return n;
}

// Where the character that has the byte before `at` ends.
int64_t zs_char_end(const ZStr *s, int64_t at) {
  while (at < s->len && continues(s->ptr[at])) at++;
  return at;
}
static int64_t char_start(const ZStr *s, int64_t end) {
  do end--; while (end > 0 && continues(s->ptr[end]));
  return end;
}
// Where the character number `n` starts, or the end of the text.
static int64_t char_place(const ZStr *s, int64_t n) {
  int64_t at = 1;
  if (n <= 0) return 0;
  if (n-- >= s->len) return s->len;
  for (; s->len - at >= 16; at += 16) {
    int starts = 0;
    for (int i = 0; i < 16; i++) starts += (s->ptr[at + i] & 0xC0) != 0x80;
    if (starts > n) break;
    n -= starts;
  }
  for (; at < s->len; at++)
    if (!continues(s->ptr[at]) && n-- == 0) return at;
  return s->len;
}
static ZStr part(const ZStr *s, int64_t from, int64_t to) { return (ZStr){s->ptr + from, to - from}; }

ZArray *zs_str_list(ZArena *a, const ZStr *s) {
  ZArray *x = zs_array_new(a, zs_str_chars(s), sizeof(ZStr), 0, 0);
  ZStr *out = (ZStr *)x->data;
  for (int64_t at = 0, end; at < s->len; at = end) *out++ = part(s, at, end = zs_char_end(s, at + 1));
  return x;
}
void zs_str_from(ZStr *out, const ZStr *s, int64_t from) {
  int64_t at = s->len;
  if (from >= 0) at = char_place(s, from);
  else while (at > 0 && from++) at = char_start(s, at);
  *out = part(s, at, s->len);
}
void zs_str_between(ZStr *out, const ZStr *s, int64_t from, int64_t to) {
  if (from < 0) from = 0;
  if (to < from) to = from;
  ZStr rest;
  zs_str_from(&rest, s, from);
  *out = part(&rest, 0, char_place(&rest, to - from));
}
void zs_str_quote(ZStr *out, ZArena *a, const ZStr *s) {
  static const char digits[] = "0123456789abcdef";
  char *p = zs_alloc(a, s->len * 6 + 2), *w = p;
  *w++ = '"';
  for (int64_t i = 0; i < s->len; i++) {
    uint8_t c = (uint8_t)s->ptr[i];
    char named = c == '\n' ? 'n' : c == '\t' ? 't' : c == '\r' ? 'r' : c == 0 ? '0' : c == '"' || c == '\\' ? (char)c : 0;
    if (c == '#' && i + 1 < s->len && s->ptr[i + 1] == '{') named = '#';
    if (named) {
      *w++ = '\\', *w++ = named;
    } else if (c < 32 || c == 127) {
      memcpy(w, "\\u{", 3);
      w += 3;
      if (c > 15) *w++ = digits[c >> 4];
      *w++ = digits[c & 15], *w++ = '}';
    } else {
      *w++ = (char)c;
    }
  }
  *w++ = '"';
  *out = (ZStr){p, w - p};
}
void zs_str_reverse(ZStr *out, ZArena *a, const ZStr *s) {
  char *p = zs_alloc(a, s->len), *w = p;
  for (int64_t end = s->len, at; end > 0; end = at) {
    at = char_start(s, end);
    for (int64_t i = at; i < end; i++) *w++ = s->ptr[i];
  }
  *out = (ZStr){p, s->len};
}

// The number of a character, and how many bytes it has. A number past all the
// characters stands for bytes that make none.
enum { NONE = 0x110000 };
static uint32_t decode(const ZStr *s, int64_t at, int *size) {
  const uint8_t *p = (const uint8_t *)s->ptr + at;
  int64_t n = zs_char_end(s, at + 1) - at;
  *size = n > 4 ? 4 : (int)n; // the rest comes next, and is as wrong
  if (n == 1 && p[0] < 0x80) return p[0];
  if (n == 2 && p[0] >= 0xC2 && p[0] < 0xE0) return (p[0] & 31u) << 6 | (p[1] & 63);
  if (n == 3 && p[0] >= 0xE0 && p[0] < 0xF0) {
    uint32_t c = (p[0] & 15u) << 12 | (p[1] & 63u) << 6 | (p[2] & 63);
    if (c >= 0x800 && c - 0xD800 >= 0x800) return c;
  }
  if (n == 4 && p[0] >= 0xF0 && p[0] < 0xF5) {
    uint32_t c = (p[0] & 7u) << 18 | (p[1] & 63u) << 12 | (p[2] & 63u) << 6 | (p[3] & 63);
    if (c >= 0x10000 && c < NONE) return c;
  }
  return NONE;
}
static int encode(char *w, uint32_t c) {
  if (c < 0x80) return w[0] = (char)c, 1;
  if (c < 0x800) return w[0] = (char)(0xC0 | c >> 6), w[1] = (char)(0x80 | (c & 63)), 2;
  if (c < 0x10000)
    return w[0] = (char)(0xE0 | c >> 12), w[1] = (char)(0x80 | (c >> 6 & 63)), w[2] = (char)(0x80 | (c & 63)), 3;
  w[0] = (char)(0xF0 | c >> 18), w[1] = (char)(0x80 | (c >> 12 & 63)), w[2] = (char)(0x80 | (c >> 6 & 63));
  return w[3] = (char)(0x80 | (c & 63)), 4;
}

int64_t zs_str_ord(const ZStr *s, int32_t line, int32_t col) {
  int size;
  if (!s->len) zs_fail(line, col, "`ord` needs a character, and this text is empty");
  uint32_t c = decode(s, 0, &size);
  if (c == NONE) zs_fail(line, col, "`ord` needs a character, and this text starts with bytes that make none");
  return c;
}
void zs_int_chr(ZStr *out, ZArena *a, int64_t c, int32_t line, int32_t col) {
  if (c < 0 || c >= NONE || (c >= 0xD800 && c < 0xE000)) {
    ZMessage m = {.len = 0};
    say_int(&m, c), SAY(&m, " is not the number of a character");
    zs_fail(line, col, m.text);
  }
  char *p = zs_alloc(a, 4);
  *out = (ZStr){p, encode(p, (uint32_t)c)};
}

// ---- searching -------------------------------------------------------------

typedef uint8_t ZBytes __attribute__((vector_size(16), aligned(1), may_alias));

// Compares only where a number made of all the bytes is the same one: a text
// made to be slow for the other way cannot be for this one.
__attribute__((noinline, cold)) static int64_t find_steady(const char *s, int64_t len, const char *what, int64_t n, int64_t at) {
  const uint64_t P = 2147483629, B = 1000003;
  uint64_t want = 0, have = 0, out = 1;
  for (int64_t i = 0; i < n; i++) {
    want = (want * B + (uint8_t)what[i]) % P;
    have = (have * B + (uint8_t)s[at + i]) % P;
    if (i) out = out * B % P;
  }
  for (;; at++) {
    if (want == have && !memcmp(s + at, what, (size_t)n)) return at;
    if (at + n >= len) return -1;
    have = ((have + (P - out) * (uint8_t)s[at] % P) * B + (uint8_t)s[at + n]) % P;
  }
}
// The first place of `what` from `at`, or -1: where both its first byte and its
// last one are, 16 places at a time.
static int64_t find(const char *s, int64_t len, const char *what, int64_t n, int64_t at) {
  int64_t past = len - n + 1, start = at, wasted = 0;
  if (n == 0) return at;
  const ZBytes first = (uint8_t)what[0] - (ZBytes){0}, last = (uint8_t)what[n - 1] - (ZBytes){0};
  for (; past - at >= 16; at += 16) {
    ZBytes same = (ZBytes)(*(const ZBytes *)(s + at) == first) & (ZBytes)(*(const ZBytes *)(s + at + n - 1) == last);
    uint64_t hits[2];
    memcpy(hits, &same, 16);
    for (int half = 0; half < 2; half++) {
      for (uint64_t h = hits[half] & 0x8080808080808080; h; h &= h - 1) {
        int64_t place = at + 8 * half + __builtin_ctzll(h) / 8;
        if (n < 3 || !memcmp(s + place + 1, what + 1, (size_t)n - 2)) return place;
        wasted += n;
      }
    }
    if (wasted > 4096 + 16 * (at - start)) return find_steady(s, len, what, n, at + 16 < past ? at + 16 : past - 1);
  }
  for (; at < past; at++)
    if (s[at] == what[0] && !memcmp(s + at, what, (size_t)n)) return at;
  return -1;
}
static int64_t find_in(const ZStr *s, const ZStr *what, int64_t at) { return find(s->ptr, s->len, what->ptr, what->len, at); }

_Bool zs_str_has(const ZStr *s, const ZStr *what) { return find_in(s, what, 0) >= 0; }
_Bool zs_str_starts(const ZStr *s, const ZStr *with) {
  return s->len >= with->len && !memcmp(s->ptr, with->ptr, (size_t)with->len);
}
_Bool zs_str_ends(const ZStr *s, const ZStr *with) {
  return s->len >= with->len && !memcmp(s->ptr + s->len - with->len, with->ptr, (size_t)with->len);
}
int64_t zs_str_index(const ZStr *s, const ZStr *what) {
  int64_t at = find_in(s, what, 0);
  if (at <= 0) return at;
  ZStr before = part(s, 0, at);
  return zs_str_chars(&before);
}
static int64_t count_byte(const ZStr *s, char c) {
  const ZBytes all = (uint8_t)c - (ZBytes){0};
  int64_t n = 0, at = 0;
  while (s->len - at >= 16) {
    ZBytes counts = {0}; // each goes up to 255
    for (int i = 0; i < 255 && s->len - at >= 16; i++, at += 16) counts -= (ZBytes)(*(const ZBytes *)(s->ptr + at) == all);
    for (int i = 0; i < 16; i++) n += counts[i];
  }
  for (; at < s->len; at++) n += s->ptr[at] == c;
  return n;
}
// An empty text is between all the characters, and at both ends.
int64_t zs_str_count(const ZStr *s, const ZStr *what) {
  int64_t n = 0;
  if (!what->len) return zs_str_chars(s) + 1;
  if (what->len == 1) return count_byte(s, what->ptr[0]);
  for (int64_t at = 0; (at = find_in(s, what, at)) >= 0; at += what->len) n++;
  return n;
}

// ---- parts -----------------------------------------------------------------

// Writes the parts of a text and says how many there are. A line can end with
// \r\n, and the last one is only there if something is in it.
static int64_t separate(ZStr *out, const ZStr *s, const ZStr *by, int lines) {
  const char *p = s->ptr;
  int64_t n = 0, from = 0, at = 0;
#define PART(end) (out[n] = part(s, from, end), out[n].len -= lines && out[n].len && p[(end) - 1] == '\r', n++)
  if (by->len > 1) {
    for (; (at = find_in(s, by, from)) >= 0; from = at + by->len) PART(at);
  } else {
    const char c = by->ptr[0];
    const ZBytes all = (uint8_t)c - (ZBytes){0};
    for (; s->len - at >= 16; at += 16) {
      ZBytes same = (ZBytes)(*(const ZBytes *)(p + at) == all);
      uint64_t hits[2];
      memcpy(hits, &same, 16);
      for (int half = 0; half < 2; half++)
        for (uint64_t h = hits[half] & 0x8080808080808080; h; h &= h - 1) {
          int64_t end = at + 8 * half + __builtin_ctzll(h) / 8;
          PART(end), from = end + 1;
        }
    }
    for (; at < s->len; at++)
      if (p[at] == c) PART(at), from = at + 1;
  }
#undef PART
  if (!lines || from < s->len) out[n++] = part(s, from, s->len);
  return n;
}
// The parts of a short text are written first, and then counted.
static ZArray *parts_of(ZArena *a, const ZStr *s, const ZStr *by, int lines) {
  enum { SHORT = 256 };
  ZStr few[SHORT + 1];
  int64_t n = s->len <= SHORT ? separate(few, s, by, lines) : zs_str_count(s, by) + (!lines || s->ptr[s->len - 1] != '\n');
  ZArray *x = zs_array_new(a, n, sizeof(ZStr), 0, 0);
  if (s->len <= SHORT) memcpy(x->data, few, (size_t)n * sizeof(ZStr));
  else separate((ZStr *)x->data, s, by, lines);
  return x;
}
ZArray *zs_str_split(ZArena *a, const ZStr *s, const ZStr *by) {
  const ZStr space = {" ", 1};
  if (!by) by = &space;
  return by->len ? parts_of(a, s, by, 0) : zs_str_list(a, s);
}
ZArray *zs_str_lines(ZArena *a, const ZStr *s) { return parts_of(a, s, &(ZStr){"\n", 1}, 1); }

static int is_space(uint32_t c) {
  return c == ' ' || c - 9 < 5 || c == 0x85 || c == 0xA0 || c == 0x1680 || c - 0x2000 < 11 || c == 0x2028 ||
         c == 0x2029 || c == 0x202F || c == 0x205F || c == 0x3000;
}
static ZStr trim(const ZStr *s, int left, int right) {
  int64_t from = 0, to = s->len;
  int size;
#define PLAIN(c) ((c) > ' ' && (c) < 127) // most of the characters at the end of a text
  while (left && from < to && !PLAIN(s->ptr[from]) && is_space(decode(s, from, &size))) from += size;
  while (right && from < to && !PLAIN(s->ptr[to - 1]) && is_space(decode(s, char_start(s, to), &size))) to -= size;
  return part(s, from, to);
}
void zs_str_trim(ZStr *out, const ZStr *s) { *out = trim(s, 1, 1); }
void zs_str_ltrim(ZStr *out, const ZStr *s) { *out = trim(s, 1, 0); }
void zs_str_rtrim(ZStr *out, const ZStr *s) { *out = trim(s, 0, 1); }
void zs_str_without_start(ZStr *out, const ZStr *s, const ZStr *start) {
  *out = part(s, zs_str_starts(s, start) ? start->len : 0, s->len);
}
void zs_str_without_end(ZStr *out, const ZStr *s, const ZStr *end) {
  *out = part(s, 0, s->len - (zs_str_ends(s, end) ? end->len : 0));
}

// ---- new texts -------------------------------------------------------------

void zs_str_replace(ZStr *out, ZArena *a, const ZStr *s, const ZStr *what, const ZStr *with) {
  int64_t n = zs_str_count(s, what), at = 0;
  char *p = room(a, n, with->len, s->len - n * what->len), *w = p;
  for (int64_t i = 0; i < n; i++) {
    int64_t next = what->len ? find_in(s, what, at) : i ? zs_char_end(s, at + 1) : 0;
    memcpy(w, s->ptr + at, (size_t)(next - at)), w += next - at;
    memcpy(w, with->ptr, (size_t)with->len), w += with->len;
    at = next + what->len;
  }
  memcpy(w, s->ptr + at, (size_t)(s->len - at)), w += s->len - at;
  *out = (ZStr){p, w - p};
}
// The first copy, then as many as there are already.
static void fill(char *w, const char *text, int64_t n, int64_t whole) {
  if (whole <= 0) return;
  memcpy(w, text, (size_t)n);
  for (int64_t done = n; done < whole; done *= 2) memcpy(w + done, w, (size_t)(done < whole - done ? done : whole - done));
}
void zs_str_repeat(ZStr *out, ZArena *a, const ZStr *s, int64_t n, int32_t line, int32_t col) {
  if (n < 0) {
    ZMessage m = {.len = 0};
    SAY(&m, "a text cannot be repeated "), say_int(&m, n), SAY(&m, " times");
    zs_fail(line, col, m.text);
  }
  char *p = room(a, n, s->len, 0);
  fill(p, s->ptr, s->len, n * s->len);
  *out = (ZStr){p, n * s->len};
}
// Only the first character of `with` is used, as in Soli.
static void pad(ZStr *out, ZArena *a, const ZStr *s, int64_t width, const ZStr *with, int left, int32_t line, int32_t col) {
  if (width < 0) zs_fail(line, col, left ? "`lpad` needs a width of 0 or more" : "`rpad` needs a width of 0 or more");
  ZStr one = {" ", 1};
  if (with && with->len) one = part(with, 0, zs_char_end(with, 1));
  int64_t more = width - zs_str_chars(s);
  if (more < 0) more = 0;
  char *p = room(a, more, one.len, s->len);
  fill(left ? p : p + s->len, one.ptr, one.len, more * one.len);
  memcpy(left ? p + more * one.len : p, s->ptr, (size_t)s->len);
  *out = (ZStr){p, more * one.len + s->len};
}
void zs_str_lpad(ZStr *out, ZArena *a, const ZStr *s, int64_t width, const ZStr *with, int32_t line, int32_t col) {
  pad(out, a, s, width, with, 1, line, col);
}
void zs_str_rpad(ZStr *out, ZArena *a, const ZStr *s, int64_t width, const ZStr *with, int32_t line, int32_t col) {
  pad(out, a, s, width, with, 0, line, col);
}

// ---- capitals and small letters --------------------------------------------

static uint32_t other_case(const ZLetters *table, int n, uint32_t c) {
  int from = 0;
  for (; n > 1; n -= n / 2)
    if (table[from + n / 2].from >> 8 <= c) from += n / 2;
  uint32_t first = table[from].from >> 8, step = table[from].from >> 7 & 1, past = c - first;
  if (c < first || past >> step >= (table[from].from & 127) || past & step) return c;
  return (uint32_t)((int32_t)c + table[from].add);
}
#define OTHER_CASE(table, c) other_case(table, sizeof table / sizeof *table, c)
static const uint16_t *several(uint32_t c) {
  for (size_t i = 0; i < sizeof to_several / sizeof *to_several; i++)
    if (to_several[i][0] == c) return to_several[i];
  return NULL;
}

// The letters that have a case, and what can be between two of them.
static int has_case(uint32_t c) {
  if (c < 128) return (c | 32) - 'a' < 26;
  return OTHER_CASE(to_upper, c) != c || OTHER_CASE(to_lower, c) != c || several(c) || c == 0x130;
}
static int is_between(uint32_t c) {
  return c == '\'' || c == '.' || c == ':' || c == '^' || c == '`' || c == 0xA8 || c == 0xAD || c == 0xAF ||
         c == 0xB4 || c == 0xB7 || c == 0xB8 || c - 0x2B0 < 0xC0 || c - 0x200B < 5 || c == 0x2018 || c == 0x2019;
}
// A sigma has its own form at the end of a word.
static int ends_word(const ZStr *s, int64_t at, int size) {
  uint32_t before = '.', after = '.';
  int64_t next = at + size;
  while (at > 0 && is_between(before)) before = decode(s, at = char_start(s, at), &size);
  for (; next < s->len && is_between(after); next += size) after = decode(s, next, &size);
  return has_case(before) && !has_case(after);
}

enum { UP, DOWN };
// Writes the letters in the other case, or only says how long that is.
static int64_t write_case(char *w, const ZStr *s, int64_t at, int64_t end, int to) {
  int64_t whole = 0;
  char b[4];
  for (int size; at < end; at += size) {
    uint32_t c = decode(s, at, &size), more[2] = {0, 0};
    if (c == NONE) {
      if (w) memcpy(w + whole, s->ptr + at, (size_t)size);
      whole += size;
      continue;
    }
    if (c < 128) {
      c ^= c - (to == UP ? 'a' : 'A') < 26 ? 32 : 0;
    } else if (to == UP) {
      uint32_t one = OTHER_CASE(to_upper, c);
      const uint16_t *all = one == c ? several(c) : NULL;
      c = all ? all[1] : one;
      if (all) more[0] = all[2], more[1] = all[3];
    } else if (c == 0x130) {
      c = 'i', more[0] = 0x307;
    } else if (c == 0x3A3 && ends_word(s, at, size)) {
      c = 0x3C2;
    } else {
      c = OTHER_CASE(to_lower, c);
    }
    whole += encode(w ? w + whole : b, c);
    for (int i = 0; i < 2 && more[i]; i++) whole += encode(w ? w + whole : b, more[i]);
  }
  return whole;
}
static int is_ascii(const ZStr *s) {
  uint8_t all = 0;
  for (int64_t i = 0; i < s->len; i++) all |= (uint8_t)s->ptr[i];
  return all < 128;
}
static void change_case(ZStr *out, ZArena *a, const ZStr *s, int64_t up) {
  ZStr rest = part(s, up, s->len); // where a word ends is about the small letters only
  if (is_ascii(s)) {
    char *p = zs_alloc(a, s->len);
    for (int64_t i = 0; i < up; i++) p[i] = (char)(s->ptr[i] ^ ((uint8_t)(s->ptr[i] - 'a') < 26) << 5);
    for (int64_t i = up; i < s->len; i++) p[i] = (char)(s->ptr[i] ^ ((uint8_t)(s->ptr[i] - 'A') < 26) << 5);
    *out = (ZStr){p, s->len};
    return;
  }
  int64_t first = write_case(NULL, s, 0, up, UP), whole = first + write_case(NULL, &rest, 0, rest.len, DOWN);
  char *p = zs_alloc(a, whole);
  write_case(p, s, 0, up, UP);
  write_case(p + first, &rest, 0, rest.len, DOWN);
  *out = (ZStr){p, whole};
}
void zs_str_upcase(ZStr *out, ZArena *a, const ZStr *s) { change_case(out, a, s, s->len); }
void zs_str_downcase(ZStr *out, ZArena *a, const ZStr *s) { change_case(out, a, s, 0); }
void zs_str_capitalize(ZStr *out, ZArena *a, const ZStr *s) { change_case(out, a, s, s->len ? zs_char_end(s, 1) : 0); }

// ---- numbers in a text -----------------------------------------------------

// The double below a number that is written, and the middle between it and the
// next one: `odd` times 2 to the `exp`.
typedef struct { uint64_t below, odd; int exp; } ZMiddle;

// The bits of the double nearest to `w` times 10 to the `e`. The power of ten
// is right or a little more, by less than 1 in its last bit. So the product is
// too large by less than 1 in the last of the 128 bits kept here, and that only
// matters when it seems to be right in the middle of two doubles: `*sure` is
// then 0.
static uint64_t nearest(uint64_t w, int e, ZMiddle *middle, int *sure) {
  const uint64_t *g = powers[e + 345];
  int zeros = __builtin_clzll(w);
  uint64_t unused, low, carry = wide(g[1], w << zeros, &unused), high = wide(g[0], w << zeros, &low);
  low += carry;
  high += low < carry;
  int top = high >> 63 ? 63 : 62;
  int power = ((e * 1741647) >> 19) - zeros + top + 1; // the power of 2 of its first bit
  int small = power < -1022;                           // it has fewer than 53 bits
  int cut = small ? top - power - 1074 : top - 52;     // how many bits of `high` are too many
  if (power > 1023) return 0x7ffull << 52;
  if (cut > 64) return 0;
  uint64_t kept = cut == 64 ? 0 : high >> cut, rest = cut == 64 ? high : high << (64 - cut) | low >> cut;
  uint64_t last = cut == 64 ? low : low << (64 - cut);
  middle->below = kept + (small ? 0 : (uint64_t)(power + 1022) << 52);
  middle->odd = 2 * kept + 1;
  middle->exp = (small ? -1074 : power - 52) - 1;
  if (rest == 1ull << 63 && !last) *sure = 0;
  return middle->below + (rest >> 63);
}

// A whole number of any size, by pieces of 32 bits from the lowest. The largest
// here is 5 to the 1116 with some more bits.
typedef struct { uint32_t part[140]; int n; } ZBig;
static void times(ZBig *x, uint32_t by, uint32_t plus) {
  uint64_t carry = plus;
  for (int i = 0; i < x->n; i++) {
    carry += (uint64_t)x->part[i] * by;
    x->part[i] = (uint32_t)carry;
    carry >>= 32;
  }
  if (carry) x->part[x->n++] = (uint32_t)carry;
}
static void times_power(ZBig *x, uint32_t by, int64_t power) {
  while (power > 0) {
    uint32_t many = 1; // as many at once as 32 bits hold
    for (; power > 0 && many <= UINT32_MAX / by; power--) many *= by;
    times(x, many, 0);
  }
}

// What is written: the number `w` made of the first 19 digits, or of all of
// them if there are fewer, times 10 to the `e`.
typedef struct { uint64_t w; int64_t e, digits; const char *first; } ZWritten;

// Is it over the middle, or on it with an odd number below? All the digits
// count, but past the 770th one only whether there is something else than 0.
__attribute__((noinline, cold)) static int is_over(const ZWritten *x, const ZMiddle *m) {
  ZBig a = {{(uint32_t)x->w, (uint32_t)(x->w >> 32)}, 2}, b = {{(uint32_t)m->odd, (uint32_t)(m->odd >> 32)}, 2};
  int64_t e = x->e, taken = 0;
  if (x->digits > 19) {
    a.n = 0;
    e += 19;
    for (const char *p = x->first; taken < x->digits; p++) {
      uint32_t d = (uint8_t)*p - '0';
      if (d > 9 || (++taken > 770 && !d)) continue; // the point, or a 0 too far
      times(&a, 10, taken > 770 ? 1 : d);
      e--;
      if (taken > 770) break;
    }
  }
  // Twos on both sides cancel, so tens become fives.
  int64_t twos = e - m->exp;
  times_power(e > 0 ? &a : &b, 5, e > 0 ? e : -e);
  times_power(twos > 0 ? &a : &b, 2, twos > 0 ? twos : -twos);
  while (a.n && !a.part[a.n - 1]) a.n--;
  while (b.n && !b.part[b.n - 1]) b.n--;
  if (a.n != b.n) return a.n > b.n;
  for (int i = a.n - 1; i >= 0; i--)
    if (a.part[i] != b.part[i]) return a.part[i] > b.part[i];
  return m->below & 1;
}

static double value_of(const ZWritten *x) {
  static const double tens[] = {1e0,  1e1,  1e2,  1e3,  1e4,  1e5,  1e6,  1e7,  1e8,  1e9,  1e10, 1e11,
                                1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22};
  // Both are exact, and so there is only one rounding.
  if (x->digits <= 19 && x->w < 1ull << 53 && x->e >= -22 && x->e <= 22)
    return x->e < 0 ? (double)x->w / tens[-x->e] : (double)x->w * tens[x->e];
  uint64_t bits = 0;
  if (x->w && x->e > 310) {
    bits = 0x7ffull << 52;
  } else if (x->w && x->e >= -345) {
    ZMiddle middle = {0}, other;
    int sure = 1;
    bits = nearest(x->w, (int)x->e, &middle, &sure);
    if (x->digits > 19 && sure) sure = nearest(x->w + 1, (int)x->e, &other, &sure) == bits && sure;
    if (!sure) bits = middle.below + (uint64_t)is_over(x, &middle);
  }
  double v;
  memcpy(&v, &bits, 8);
  return v;
}

static int is_word(const char *p, const char *end, const char *word) {
  while (p < end && (*p | 32) == *word) p++, word++;
  return p == end && !*word;
}
enum { NO_NUMBER, NUMBER, WORD };
static int read_float(ZStr s, int comma, double *out) {
  const char *p = s.ptr, *end = p + s.len;
  ZWritten x = {0};
  int minus = p < end && *p == '-', point = 0, any = 0;
  if (p < end && (*p == '-' || *p == '+')) p++;
  int letter = p < end && (*p | 32) >= 'a';
  if (letter && is_word(p, end, "nan")) return *out = __builtin_nan(""), WORD;
  if (letter && (is_word(p, end, "inf") || is_word(p, end, "infinity"))) return *out = minus ? -__builtin_inf() : __builtin_inf(), WORD;
  for (; p < end; p++) {
    uint32_t d = (uint8_t)*p - '0';
    if (*p == '.' || (comma && *p == ',')) {
      if (point++) return NO_NUMBER;
      continue;
    }
    if (d > 9) break;
    any = 1;
    x.e -= point;
    if (!x.digits && !d) continue;
    if (!x.digits) x.first = p;
    if (x.digits++ < 19) x.w = x.w * 10 + d;
    else x.e++;
  }
  if (!any) return NO_NUMBER;
  if (p < end && (*p | 32) == 'e') {
    int64_t e = 0;
    int less = ++p < end && *p == '-';
    if (p < end && (*p == '-' || *p == '+')) p++;
    if (p == end) return NO_NUMBER;
    for (; p < end && (uint8_t)(*p - '0') <= 9; p++)
      if (e < INT64_MAX / 100) e = e * 10 + (*p - '0');
    x.e += less ? -e : e;
  }
  if (p != end) return NO_NUMBER;
  *out = minus ? -value_of(&x) : value_of(&x);
  return NUMBER;
}
static int read_int(ZStr s, int64_t *out) {
  int minus = s.len && s.ptr[0] == '-';
  int64_t i = s.len && (minus || s.ptr[0] == '+'), v = 0;
  if (i == s.len) return 0;
  for (; i < s.len; i++) {
    int d = (uint8_t)(s.ptr[i] - '0');
    if (d > 9 || __builtin_mul_overflow(v, 10, &v) || __builtin_sub_overflow(v, d, &v)) return 0;
  }
  if (!minus && v == INT64_MIN) return 0;
  *out = minus ? v : -v;
  return 1;
}

// As Soli reads them: 0 for what is no number, and a comma can be the point.
double zs_str_to_f(const ZStr *s) {
  double v;
  return read_float(trim(s, 1, 1), 1, &v) ? v : 0;
}
int64_t zs_str_to_i(const ZStr *s) {
  ZStr t = trim(s, 1, 1);
  int64_t v;
  double x;
  if (read_int(t, &v)) return v;
  if (read_float(t, 1, &x) != NUMBER) return 0;
  return x >= 0x1p63 ? INT64_MAX : x < -0x1p63 ? INT64_MIN : (int64_t)x;
}
_Noreturn __attribute__((cold)) static void fail_base(const char *what, int64_t base, int32_t line, int32_t col) {
  ZMessage m = {.len = 0};
  SAY(&m, "the base of `"), say(&m, what, 4), SAY(&m, "` goes from 2 to 36, and this one is "), say_int(&m, base);
  zs_fail(line, col, m.text);
}
int64_t zs_str_to_i_base(const ZStr *s, int64_t base, int32_t line, int32_t col) {
  if (base < 2 || base > 36) fail_base("to_i", base, line, col);
  if (base == 10) return zs_str_to_i(s);
  ZStr t = trim(s, 1, 1);
  int minus = t.len && t.ptr[0] == '-', large = 0;
  int64_t i = t.len && (minus || t.ptr[0] == '+'), v = 0;
  int mark = base == 16 ? 'x' : base == 8 ? 'o' : base == 2 ? 'b' : 0;
  if (mark && t.len - i >= 2 && t.ptr[i] == '0' && (t.ptr[i + 1] | 32) == mark) i += 2;
  if (i == t.len) return 0;
  for (; i < t.len; i++) {
    uint32_t c = (uint8_t)t.ptr[i], letter = (c | 32) - 'a', d = c - '0' < 10 ? c - '0' : letter < 26 ? letter + 10 : 36;
    if (d >= (uint64_t)base) return 0;
    large |= __builtin_mul_overflow(v, base, &v) || __builtin_sub_overflow(v, d, &v);
  }
  if (large || (!minus && v == INT64_MIN)) zs_fail_overflow(line, col);
  return minus ? v : -v;
}

_Noreturn __attribute__((cold)) static void fail_read(const ZStr *s, const char *to, int32_t line, int32_t col) {
  ZMessage m = {.len = 0};
  ZStr start = part(s, 0, char_place(s, 60));
  SAY(&m, "cannot convert '"), say(&m, start.ptr, (size_t)start.len);
  if (start.len < s->len) SAY(&m, "…");
  SAY(&m, "' to "), say(&m, to, length(to));
  zs_fail(line, col, m.text);
}
int64_t zs_str_int(const ZStr *s, int32_t line, int32_t col) {
  int64_t v;
  if (!read_int(*s, &v)) fail_read(s, "int", line, col);
  return v;
}
double zs_str_float(const ZStr *s, int32_t line, int32_t col) {
  double v;
  if (!read_float(*s, 0, &v)) fail_read(s, "float", line, col);
  return v;
}

// ---- numbers to texts ------------------------------------------------------

// The shortest digits that read back as `v`, which is not 0, and among those the
// closest: Raffaello Giulietti's Schubfach. The value is c times 2 to the q, and
// `near` says that the number below is twice as close as the one above.
typedef struct { uint64_t digits; int exp; } ZDigits;
static uint64_t times_odd(const uint64_t *g, uint64_t c) {
  uint64_t rest, low, carry = wide(g[1], c, &rest), high = wide(g[0], c, &low);
  low += carry;
  return (high + (low < carry)) | (low > 1);
}
static ZDigits shortest(uint64_t c, int q, int near) {
  int k = (q * 1262611 - (near ? 524031 : 0)) >> 22; // the power of ten below
  int h = q + ((-k * 1741647) >> 19) + 1;
  const uint64_t *g = powers[345 - k];
  uint64_t odd = c & 1;
  uint64_t low = times_odd(g, (4 * c - 2 + (uint64_t)near) << h) + odd;
  uint64_t mid = times_odd(g, 4 * c << h), high = times_odd(g, (4 * c + 2) << h) - odd;
  uint64_t s = mid / 4, t = s / 10;
  if (t) {
    int below = low <= 40 * t, above = 40 * t + 40 <= high;
    if (below != above) return (ZDigits){t + (uint64_t)above, k + 1};
  }
  int below = low <= 4 * s, above = 4 * s + 4 <= high;
  if (below != above) return (ZDigits){s + (uint64_t)above, k};
  return (ZDigits){s + (mid > 4 * s + 2 || (mid == 4 * s + 2 && s & 1)), k};
}

// The same for a double or, if `single`, for a Float32, which needs fewer. It is
// more than 0, and the last digit is not a 0.
static ZDigits digits_of(double v, int single) {
  uint64_t bits, c;
  uint32_t half;
  float f = (float)v;
  memcpy(&bits, &v, 8);
  memcpy(&half, &f, 4);
  int e = single ? (int)(half >> 23) : (int)(bits >> 52), one = single ? 23 : 52;
  c = single ? half & 0x7fffff : bits & 0xfffffffffffff;
  int near = !c && e > 1;
  if (e) c |= 1ull << one;
  ZDigits d = shortest(c, (e ? e : 1) - (single ? 150 : 1075), near);
  while (d.digits % 10 == 0) d.digits /= 10, d.exp++;
  return d;
}

// Never with an exponent: what Soli prints.
static int fmt_float(char *out, double v, int single) {
  char *w = out;
  if (v != v) return memcpy(out, "NaN", 3), 3;
  if (__builtin_signbit(v)) *w++ = '-', v = -v;
  if (v > (single ? 0x1.fffffep127 : 0x1.fffffffffffffp1023)) return memcpy(w, "inf", 3), (int)(w - out) + 3;
  if (v < (single ? 1e7 : 1e15) && v == (double)(int64_t)v) {
    char b[24], *p = fmt_int(b + 24, (int64_t)v);
    memcpy(w, p, (size_t)(b + 24 - p));
    return (int)(w - out + (b + 24 - p));
  }
  ZDigits d = digits_of(v, single);
  char b[24], *p = fmt_int(b + 24, (int64_t)d.digits);
  int n = (int)(b + 24 - p), whole = n + d.exp; // the digits before the point
  if (whole <= 0) {
    *w++ = '0';
    *w++ = '.';
    for (; whole < 0; whole++) *w++ = '0';
    memcpy(w, p, (size_t)n);
    return (int)(w - out) + n;
  }
  for (int i = 0; i < n || i < whole; i++) {
    if (i == whole) *w++ = '.';
    *w++ = i < n ? p[i] : '0';
  }
  return (int)(w - out);
}

// Rounds the digits that are shown, so 1.005 gives 1.01, though the number
// itself is a little less than that.
double zs_round_to(double v, int64_t places, _Bool single) {
  if (v != v || v == 0 || v - v != 0) return v;
  double plain = __builtin_fabs(v);
  ZDigits d = digits_of(plain, single);
  int64_t drop = places > 1000 ? 0 : places < -1000 ? 1000 : -d.exp - places;
  uint64_t size = 1;
  if (drop <= 0) return v;
  if (drop > 17) return __builtin_copysign(0, v);
  for (int64_t i = 1; i < drop; i++) size *= 10;
  ZWritten x = {d.digits / size / 10 + (d.digits / size % 10 >= 5), -places, 1, NULL};
  return __builtin_copysign(value_of(&x), v);
}

static ZStr copy(ZArena *a, const char *s, int n) {
  char *p = zs_alloc(a, n);
  memcpy(p, s, (size_t)n);
  return (ZStr){p, n};
}
void zs_int_str(ZStr *out, ZArena *a, int64_t v) {
  char b[24], *p = fmt_int(b + 24, v);
  *out = copy(a, p, (int)(b + 24 - p));
}
void zs_float_str(ZStr *out, ZArena *a, double v) {
  char b[400];
  *out = copy(a, b, fmt_float(b, v, 0));
}
void zs_float32_str(ZStr *out, ZArena *a, float v) {
  char b[400];
  *out = copy(a, b, fmt_float(b, v, 1));
}
void zs_int_base(ZStr *out, ZArena *a, int64_t v, int64_t base, int32_t line, int32_t col) {
  if (base < 2 || base > 36) fail_base("to_s", base, line, col);
  char b[65], *end = b + 65, *p = end;
  uint64_t u = v < 0 ? 0 - (uint64_t)v : (uint64_t)v;
  do *--p = "0123456789abcdefghijklmnopqrstuvwxyz"[u % (uint64_t)base]; while (u /= (uint64_t)base);
  if (v < 0) *--p = '-';
  *out = copy(a, p, (int)(end - p));
}

// The items of an array in one text. The numbers are written twice: first to
// know how long they are.
static int item_text(char *b, const ZArray *x, int64_t i, int kind, const char **p) {
  char *end = b + 400;
  switch (kind) {
    case KIND_BOOL: return *p = x->data[i] ? "true" : "false", x->data[i] ? 4 : 5;
    case KIND_FLOAT: return *p = b, fmt_float(b, ((const double *)x->data)[i], 0);
    case KIND_FLOAT32: return *p = b, fmt_float(b, ((const float *)x->data)[i], 1);
    case KIND_FLOAT16: return *p = b, fmt_float(b, half_to_float(((const uint16_t *)x->data)[i]), 1);
    default: return (int)(end - (*p = fmt_int(end, whole_item(x->data, i, kind))));
  }
}
_Bool zs_array_same(const ZArray *a, const ZArray *b, int64_t size) {
  return a->len == b->len && (a->len == 0 || memcmp(a->data, b->data, (size_t)(a->len * size)) == 0);
}
void zs_array_text(ZStr *out, ZArena *a, const ZArray *x, const ZStr *by, int64_t kind) {
  const ZStr nothing = {"", 0};
  char b[400], *w = NULL;
  const char *p;
  int64_t len = 0;
  if (!by) by = &nothing;
  for (int pass = 0; pass < 2; pass++) {
    if (pass) w = room(a, x->len ? x->len - 1 : 0, by->len, len), *out = (ZStr){w, x->len ? len + (x->len - 1) * by->len : 0};
    for (int64_t i = 0; i < x->len; i++) {
      ZStr s = kind == KIND_STR ? ((const ZStr *)x->data)[i] : (ZStr){NULL, 0};
      if (kind != KIND_STR) s.len = item_text(b, x, i, (int)kind, &p), s.ptr = p;
      if (!pass) {
        len += s.len;
        continue;
      }
      if (i) memcpy(w, by->ptr, (size_t)by->len), w += by->len;
      memcpy(w, s.ptr, (size_t)s.len), w += s.len;
    }
  }
}

// ---- parts of arrays -------------------------------------------------------

static ZArray *array_part(ZArena *a, const ZArray *x, int64_t from, int64_t to, int64_t size) {
  ZArray *y = zs_array_new(a, to - from, size, 0, 0);
  memcpy(y->data, x->data + from * size, (size_t)((to - from) * size));
  return y;
}
ZArray *zs_array_take(ZArena *a, const ZArray *x, int64_t n, int64_t size, int32_t line, int32_t col) {
  if (n < 0) zs_fail(line, col, "`take` needs a count of 0 or more");
  return array_part(a, x, 0, n < x->len ? n : x->len, size);
}
ZArray *zs_array_drop(ZArena *a, const ZArray *x, int64_t n, int64_t size, int32_t line, int32_t col) {
  if (n < 0) zs_fail(line, col, "`drop` needs a count of 0 or more");
  return array_part(a, x, n < x->len ? n : x->len, x->len, size);
}
// The same bytes, as items of another size.
ZArray *zs_array_recast(ZArena *a, const ZArray *x, int64_t from, int64_t to, int32_t line, int32_t col) {
  int64_t bytes = x->len * from;
  if (bytes % to != 0) {
    ZMessage m = {.len = 0};
    say_int(&m, bytes), SAY(&m, " bytes do not make a whole count of numbers of "), say_int(&m, to), SAY(&m, " bytes");
    zs_fail(line, col, m.text);
  }
  ZArray *z = zs_array_new(a, bytes / to, to, line, col);
  if (bytes > 0) memcpy(z->data, x->data, (size_t)bytes);
  return z;
}
// A negative place counts from the end.
ZArray *zs_array_slice(ZArena *a, const ZArray *x, int64_t from, int64_t to, int64_t size) {
  int64_t *ends[] = {&from, &to};
  for (int i = 0; i < 2; i++) {
    int64_t *at = ends[i];
    if (*at < 0) *at += x->len;
    *at = *at < 0 ? 0 : *at > x->len ? x->len : *at;
  }
  return array_part(a, x, from, to < from ? from : to, size);
}
ZArray *zs_array_add(ZArena *a, const ZArray *x, const ZArray *y, int64_t size) {
  ZArray *z = zs_array_new(a, x->len + y->len, size, 0, 0);
  memcpy(z->data, x->data, (size_t)(x->len * size));
  memcpy(z->data + x->len * size, y->data, (size_t)(y->len * size));
  return z;
}
ZArray *zs_array_reverse(ZArena *a, const ZArray *x, int64_t size) {
  ZArray *y = zs_array_new(a, x->len, size, 0, 0);
  const char *from = x->data + x->len * size;
  switch (size) {
    case 1: for (int64_t i = 0; i < x->len; i++) y->data[i] = *--from; break;
    case 8: for (int64_t i = 0; i < x->len; i++) memcpy(y->data + i * 8, from -= 8, 8); break;
    default: for (int64_t i = 0; i < x->len; i++) memcpy(y->data + i * size, from -= size, (size_t)size);
  }
  return y;
}

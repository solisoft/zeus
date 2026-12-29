// The same model as `write.zs`, in C.
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
enum { WIDTH = 192, HEADS = 6, PART = WIDTH / HEADS, INNER = WIDTH * 4, LAYERS = 4, SEEN = 256, LETTERS = 128 };
typedef struct { float *letters, *places, *of[LAYERS][6], *out; } Model;
typedef struct { float answers[LAYERS][WIDTH * SEEN], carried[LAYERS][SEEN * WIDTH]; int count; } Memory;

static void through(float *restrict out, const float *restrict x, int k, const float *restrict b, int m) {
  memset(out, 0, m * sizeof(float));
  for (int r = 0; r < k; r += 4) {
    float x0 = x[r], x1 = x[r + 1], x2 = x[r + 2], x3 = x[r + 3];
    const float *a = b + r * m;
    for (int j = 0; j < m; j++) out[j] += a[j] * x0 + a[m + j] * x1 + a[2 * m + j] * x2 + a[3 * m + j] * x3;
  }
}
static void level(float *restrict out, const float *restrict x) {
  double s = 0;
  for (int j = 0; j < WIDTH; j++) s += (double)x[j] * x[j];
  float by = (float)(1.0 / sqrt(s / WIDTH + 0.00001));
  for (int j = 0; j < WIDTH; j++) out[j] = x[j] * by;
}
static void chances(float *row, int n) {
  float best = row[0];
  for (int i = 1; i < n; i++) if (row[i] > best) best = row[i];
  double sum = 0;
  for (int i = 0; i < n; i++) row[i] = expf(row[i] - best);
  for (int i = 0; i < n; i++) sum += row[i];
  float by = (float)(1.0 / sum);
  for (int i = 0; i < n; i++) row[i] *= by;
}
static void read_one(const Model *m, Memory *mem, int letter, float *out) {
  int t = mem->count++;
  float x[WIDTH], before[WIDTH], asked[WIDTH], answers[WIDTH], carried[WIDTH], looked[WIDTH], more[WIDTH], inner[INNER], row[SEEN];
  for (int j = 0; j < WIDTH; j++) x[j] = m->letters[letter * WIDTH + j] + m->places[t * WIDTH + j];
  for (int l = 0; l < LAYERS; l++) {
    level(before, x);
    through(asked, before, WIDTH, m->of[l][0], WIDTH);
    through(answers, before, WIDTH, m->of[l][1], WIDTH);
    through(carried, before, WIDTH, m->of[l][2], WIDTH);
    for (int j = 0; j < WIDTH; j++) mem->answers[l][j * SEEN + t] = answers[j];
    memcpy(&mem->carried[l][t * WIDTH], carried, sizeof carried);
    memset(looked, 0, sizeof looked);
    float scale = (float)(1.0 / sqrt(PART));
    for (int h = 0; h < HEADS; h++) {
      memset(row, 0, sizeof row);
      for (int r = 0; r < PART; r++) {
        float by = asked[h * PART + r] * scale;
        const float *k = &mem->answers[l][(h * PART + r) * SEEN];
        for (int u = 0; u <= t; u++) row[u] += k[u] * by;
      }
      chances(row, t + 1);
      for (int u = 0; u <= t; u++)
        for (int r = 0; r < PART; r++) looked[h * PART + r] += mem->carried[l][u * WIDTH + h * PART + r] * row[u];
    }
    through(more, looked, WIDTH, m->of[l][3], WIDTH);
    for (int j = 0; j < WIDTH; j++) x[j] += more[j];
    level(before, x);
    through(inner, before, WIDTH, m->of[l][4], INNER);
    for (int i = 0; i < INNER; i++) { float up = inner[i] > 0 ? inner[i] : 0; inner[i] = up * up; }
    through(more, inner, INNER, m->of[l][5], WIDTH);
    for (int j = 0; j < WIDTH; j++) x[j] += more[j];
  }
  level(before, x);
  through(out, before, WIDTH, m->out, LETTERS);
}
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
int main(int argc, char **argv) {
  if (argc != 4) return 1;
  FILE *f = fopen(argv[1], "rb"); fseek(f, 0, SEEK_END); long size = ftell(f); rewind(f);
  float *all = malloc(size), *p = all; if (fread(all, 1, size, f) != (size_t)size) return 1;
  Model m; m.letters = p; p += LETTERS * WIDTH; m.places = p; p += SEEN * WIDTH;
  for (int l = 0; l < LAYERS; l++) for (int k = 0; k < 6; k++) { m.of[l][k] = p; p += k < 4 ? WIDTH * WIDTH : WIDTH * INNER; }
  m.out = p;
  int count = atoi(argv[3]), n = strlen(argv[2]);
  char *text = malloc(n + count + 1); memcpy(text, argv[2], n);
  static Memory mem; float next[LETTERS]; int new = n;
  double sum = 0, start = now();
  for (int i = 0; i < count; i++) {
    if (mem.count + new > SEEN) { mem.count = 0; new = SEEN / 2; }
    for (int k = n - new; k < n; k++) read_one(&m, &mem, text[k], next);
    new = 1;
    // The best one, so that both programs write the same.
    int best = 0; for (int j = 1; j < LETTERS; j++) if (next[j] > next[best]) best = j;
    sum += next[best];
    text[n++] = best;
  }
  double took = now() - start;
  text[n] = 0; puts(text);
  printf("%.0f characters in a second, %.4f\n", count / took, sum);
}

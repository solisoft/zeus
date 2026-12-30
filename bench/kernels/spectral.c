#include "kernel.h"

static F A(I i, I j) { return 1.0 / ((i + j) * (i + j + 1) / 2 + i + 1); }
static void mulAv(I n, const F *v, F *out) {
  for (I i = 0; i < n; i++) {
    F s = 0;
    for (I j = 0; j < n; j++) s += A(i, j) * v[j];
    out[i] = s;
  }
}
static void mulAtv(I n, const F *v, F *out) {
  for (I i = 0; i < n; i++) {
    F s = 0;
    for (I j = 0; j < n; j++) s += A(j, i) * v[j];
    out[i] = s;
  }
}
static I spectral(I n) {
  F *u = malloc(n * 8), *v = malloc(n * 8), *t = malloc(n * 8);
  for (I i = 0; i < n; i++) u[i] = 1;
  for (I i = 0; i < 5; i++) {
    mulAv(n, u, t);
    mulAtv(n, t, v);
    mulAv(n, v, t);
    mulAtv(n, t, u);
  }
  F a = 0, b = 0;
  for (I i = 0; i < n; i++) {
    a += u[i] * v[i];
    b += v[i] * v[i];
  }
  free(u);
  free(v);
  free(t);
  return (I)(sqrt(a / b) * 1e9);
}
RUN(spectral(700))

#include "kernel.h"

static I fannkuch(I n) {
  I *p = malloc(n * 8), *q = malloc(n * 8), *s = malloc(n * 8);
  I sign = 1, maxflips = 0, sum = 0;
  for (I i = 0; i < n; i++) {
    p[i] = i;
    q[i] = i;
    s[i] = i;
  }
  for (;;) {
    I q0 = p[0];
    if (q0 != 0) {
      for (I i = 1; i < n; i++) q[i] = p[i];
      I flips = 1;
      for (;;) {
        I qq = q[q0];
        if (qq == 0) {
          sum += sign * flips;
          if (flips > maxflips) maxflips = flips;
          break;
        }
        q[q0] = q0;
        if (q0 >= 3) {
          I i = 1, j = q0 - 1;
          do {
            I t = q[i];
            q[i] = q[j];
            q[j] = t;
            i++;
            j--;
          } while (i < j);
        }
        q0 = qq;
        flips++;
      }
    }
    if (sign == 1) {
      I t = p[0];
      p[0] = p[1];
      p[1] = t;
      sign = -1;
    } else {
      I t = p[1];
      p[1] = p[2];
      p[2] = t;
      sign = 1;
      for (I i = 2; i < n; i++) {
        I sx = s[i];
        if (sx != 0) {
          s[i] = sx - 1;
          break;
        }
        if (i == n - 1) {
          free(p);
          free(q);
          free(s);
          return sum * 1000 + maxflips;
        }
        s[i] = i;
        t = p[0];
        for (I j = 0; j <= i; j++) p[j] = p[j + 1];
        p[i + 1] = t;
      }
    }
  }
}
RUN(fannkuch(9))

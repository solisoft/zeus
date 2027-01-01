// The functions of `crossing.zs` that say what a call costs, as a C extension.
#include <ruby.h>

static VALUE nothing(VALUE self, VALUE n) { return LL2NUM(NUM2LL(n)); }

static VALUE total(VALUE self, VALUE xs) {
  Check_Type(xs, T_ARRAY);
  double sum = 0;
  for (long i = 0; i < RARRAY_LEN(xs); i++) {
    // `NUM2DBL` alone takes any number, and almost twice as long.
    VALUE x = RARRAY_AREF(xs, i);
    sum += RB_FLOAT_TYPE_P(x) ? RFLOAT_VALUE(x) : NUM2DBL(x);
  }
  return DBL2NUM(sum);
}

void Init_crossing_ext(void) {
  VALUE m = rb_define_module("InC");
  rb_define_singleton_method(m, "nothing", nothing, 1);
  rb_define_singleton_method(m, "total", total, 1);
}

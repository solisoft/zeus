// A call from Ruby to a library of Zeus. `lib/zeus.rb` does the same with Fiddle
// where this is not compiled, ten to twenty times as slowly.
//
// While the library runs, other threads of Ruby do too. So it gets nothing that
// they can move: a copy of an array, a frozen twin of a string, or the string
// itself, locked, when it writes in it.
#include <ruby.h>
#include <ruby/encoding.h>
#include <ruby/thread.h>
#include <ruby/util.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

// Windows has other meanings for `INT`, `BYTE` and `near`.
typedef enum { K_INT, K_INT32, K_INT16, K_INT8, K_BYTE, K_BOOL, K_FLOAT, K_FLOAT32, K_STRING, KINDS } Kind;
static const char *const NAMES[KINDS] = {"Int", "Int32", "Int16", "Int8", "Byte", "Bool", "Float", "Float32", "String"};
static const size_t WIDTHS[KINDS] = {8, 4, 2, 1, 1, 1, 8, 4, 1};
// What an integer has to fit in.
static const int64_t LOW[KINDS] = {INT64_MIN, INT32_MIN, INT16_MIN, INT8_MIN, 0};
static const int64_t HIGH[KINDS] = {INT64_MAX, INT32_MAX, INT16_MAX, INT8_MAX, UINT8_MAX};

typedef struct {
  char *name;
  Kind kind;
  bool array, writes;
} Param;

typedef struct {
  char *name;
  int32_t index;
  int count;
  Param *params;
  // What it gives back, if it does.
  bool gives, array;
  Kind kind;
} Function;

// ZSlot in src/build.rs: a number of 64 bits, or an address and a length.
typedef struct {
  union {
    int64_t i;
    double f;
    void *p;
  } v;
  int64_t len;
} Slot;

typedef struct {
  int32_t (*call)(int32_t, const Slot *, Slot *);
  const char *(*error)(void);
  void (*free)(void *);
  char *module;
  long count;
  Function *functions;
  st_table *by_id;
} Library;

static void forget(void *p) {
  Library *l = p;
  for (long i = 0; i < l->count; i++) {
    Function *f = &l->functions[i];
    for (int k = 0; k < f->count; k++) xfree(f->params[k].name);
    xfree(f->params);
    xfree(f->name);
  }
  xfree(l->functions);
  xfree(l->module);
  if (l->by_id) st_free_table(l->by_id);
  xfree(l);
}

static const rb_data_type_t TYPE = {"Zeus::Native", {NULL, forget, NULL}, 0, 0, RUBY_TYPED_FREE_IMMEDIATELY};

static _Noreturn void refuse(const Param *p, VALUE value) {
  rb_raise(rb_eTypeError, "`%s` expected %s, got %" PRIsVALUE, p->name, NAMES[p->kind], rb_obj_class(value));
}

static inline int64_t integer(const Param *p, VALUE value) {
  int64_t n = 0;
  bool fits = true;
  if (FIXNUM_P(value)) {
    n = FIX2LONG(value);
  } else if (RB_TYPE_P(value, T_BIGNUM)) {
    int sign = rb_integer_pack(value, &n, 1, sizeof n, 0, INTEGER_PACK_NATIVE_BYTE_ORDER | INTEGER_PACK_2COMP);
    fits = sign == (n < 0 ? -1 : 1);
  } else {
    refuse(p, value);
  }
  if (!fits || n < LOW[p->kind] || n > HIGH[p->kind])
    rb_raise(rb_eRangeError, "`%s` does not fit in %s", p->name, NAMES[p->kind]);
  return n;
}

static inline double real(const Param *p, VALUE value) {
  if (RB_FLOAT_TYPE_P(value)) return RFLOAT_VALUE(value);
  if (FIXNUM_P(value)) return (double)FIX2LONG(value);
  if (!RB_TYPE_P(value, T_BIGNUM)) refuse(p, value);
  return rb_big2dbl(value);
}

static inline bool truth(const Param *p, VALUE value) {
  if (value != Qtrue && value != Qfalse) refuse(p, value);
  return value == Qtrue;
}

// One element. A warning for an integer too large for a `Float` runs Ruby, which can
// change the array.
static inline VALUE at(VALUE xs, long i) {
  if (i >= RARRAY_LEN(xs)) rb_raise(rb_eRuntimeError, "an array has changed during the call");
  return RARRAY_AREF(xs, i);
}

// The `n` elements of `xs` as they are in memory.
static void pack(const Param *p, VALUE xs, long n, void *to) {
#define EACH(type, how)                                                 \
  for (long i = 0; i < n; i++) ((type *)to)[i] = (type)how(p, at(xs, i)); \
  break
  switch (p->kind) {
  case K_INT: EACH(int64_t, integer);
  case K_INT32: EACH(int32_t, integer);
  case K_INT16: EACH(int16_t, integer);
  case K_INT8: EACH(int8_t, integer);
  case K_BYTE: EACH(uint8_t, integer);
  case K_BOOL: EACH(uint8_t, truth);
  case K_FLOAT: EACH(double, real);
  default: EACH(float, real);
  }
#undef EACH
}

static inline VALUE element(Kind kind, const void *from, long i) {
  switch (kind) {
  case K_INT: return LL2NUM(((const int64_t *)from)[i]);
  case K_INT32: return LONG2NUM(((const int32_t *)from)[i]);
  case K_INT16: return INT2FIX(((const int16_t *)from)[i]);
  case K_INT8: return INT2FIX(((const int8_t *)from)[i]);
  case K_BYTE: return INT2FIX(((const uint8_t *)from)[i]);
  case K_BOOL: return ((const uint8_t *)from)[i] ? Qtrue : Qfalse;
  case K_FLOAT: return DBL2NUM(((const double *)from)[i]);
  default: return DBL2NUM(((const float *)from)[i]);
  }
}

static VALUE unpack(Kind kind, const void *from, long n) {
  VALUE all = rb_ary_new_capa(n), some[64];
  for (long i = 0; i < n;) {
    int k = 0;
    while (i < n && k < 64) some[k++] = element(kind, from, i++);
    rb_ary_cat(all, some, k);
  }
  return all;
}

// Puts what the library wrote back in the array that it came from.
static void give_back(VALUE xs, Kind kind, const void *from, long n) {
  // Another thread can have changed its length.
  if (RARRAY_LEN(xs) != n) {
    rb_ary_replace(xs, unpack(kind, from, n));
    return;
  }
  rb_ary_modify(xs);
  for (long i = 0; i < n; i++) {
    VALUE now = element(kind, from, i);
    if (RARRAY_AREF(xs, i) != now) RARRAY_ASET(xs, i, now);
  }
}

// One call, for the time when other threads run.
typedef struct {
  const Library *library;
  int32_t index, status;
  const Slot *slots;
  Slot result;
  bool done;
  char *error;
} Call;

static void *run(void *p) {
  Call *c = p;
  c->status = c->library->call(c->index, c->slots, &c->result);
  // Another call of this thread would write over it.
  if (c->status) c->error = strdup(c->library->error());
  c->done = true;
  return NULL;
}

static VALUE text(const Param *p, VALUE value) {
  if (!RB_TYPE_P(value, T_STRING)) rb_raise(rb_eTypeError, "`%s` expected String", p->name);
  if (rb_enc_get_index(value) != rb_utf8_encindex() && !rb_enc_str_asciionly_p(value))
    value = rb_funcall(value, rb_intern("encode"), 1, rb_enc_from_encoding(rb_utf8_encoding()));
  if (rb_enc_str_coderange(value) == ENC_CODERANGE_BROKEN)
    rb_raise(rb_eEncodingError, "`%s` is not valid UTF-8", p->name);
  return rb_str_new_frozen(value);
}

static VALUE received(const Library *l, const Function *f, const Slot *r) {
  if (!f->gives) return Qnil;
  if (!f->array && f->kind != K_STRING) {
    if (f->kind == K_FLOAT || f->kind == K_FLOAT32) return DBL2NUM(r->v.f);
    return f->kind == K_BOOL ? (r->v.i ? Qtrue : Qfalse) : LL2NUM(r->v.i);
  }
  VALUE all;
  if (f->kind == K_STRING) all = rb_utf8_str_new(r->v.p, (long)r->len);
  else if (f->kind == K_BYTE) all = rb_str_new(r->v.p, (long)r->len);
  else all = unpack(f->kind, r->v.p, (long)r->len);
  l->free(r->v.p);
  if (f->kind == K_STRING && rb_enc_str_coderange(all) == ENC_CODERANGE_BROKEN)
    all = rb_funcall(all, rb_intern("scrub"), 0);
  return all;
}

// What an argument needs during the call, and after it.
typedef struct {
  // The first argument that is the same array or string, perhaps this one.
  int first;
  bool writes;
  // Keeps the memory: a twin of a string, or a buffer of Ruby.
  volatile VALUE held;
} Use;

// The library writes in this string itself: until it has finished, any other change
// is an error.
static VALUE lock(VALUE text) {
  rb_str_modify(text);
  return rb_str_locktmp(text);
}
#define LOCKED(i) (uses[i].writes && uses[i].first == (i) && RB_TYPE_P(argv[i], T_STRING))

static VALUE invoke(int argc, VALUE *argv, VALUE self) {
  const Library *l = rb_check_typeddata(self, &TYPE);
  st_data_t found;
  if (!st_lookup(l->by_id, (st_data_t)rb_frame_this_func(), &found)) rb_raise(rb_eNoMethodError, "no such function");
  const Function *f = (const Function *)found;
  if (argc != f->count)
    rb_raise(rb_eArgError, "%s.%s takes %d arguments, got %d", l->module, f->name, f->count, argc);

  Slot *slots = ALLOCA_N(Slot, argc + 1);
  Use *uses = ALLOCA_N(Use, argc + 1);
  for (int i = 0; i < argc; i++) {
    const Param *p = &f->params[i];
    uses[i] = (Use){i, p->array && p->writes, Qnil};
    if (!p->array) continue;
    bool binary = p->kind == K_BYTE && RB_TYPE_P(argv[i], T_STRING);
    if (!binary && !RB_TYPE_P(argv[i], T_ARRAY)) rb_raise(rb_eTypeError, "`%s` expected %s[]", p->name, NAMES[p->kind]);
    if (p->writes && OBJ_FROZEN(argv[i])) rb_raise(rb_eFrozenError, "`%s` must be writable", p->name);
    for (int j = 0; j < i; j++) {
      if (argv[j] != argv[i] || !f->params[j].array) continue;
      if (f->params[j].kind != p->kind)
        rb_raise(rb_eTypeError, "same array passed as %s[] and %s[]", NAMES[f->params[j].kind], NAMES[p->kind]);
      uses[i].first = j;
      uses[j].writes |= p->writes;
      break;
    }
  }

  // Small arrays go here, one after the other.
  int64_t nearby[256];
  size_t used = 0;
  for (int i = 0; i < argc; i++) {
    const Param *p = &f->params[i];
    Slot *s = &slots[i];
    *s = (Slot){{0}, 0};
    if (uses[i].first != i) {
      *s = slots[uses[i].first];
    } else if (p->array && RB_TYPE_P(argv[i], T_ARRAY)) {
      size_t n = (size_t)RARRAY_LEN(argv[i]), words = (n * WIDTHS[p->kind] + 7) / 8;
      if (words <= sizeof nearby / sizeof *nearby - used) {
        s->v.p = nearby + used;
        used += words;
      } else {
        s->v.p = rb_alloc_tmp_buffer(&uses[i].held, (long)(words * 8));
      }
      pack(p, argv[i], (long)n, s->v.p);
      s->len = (int64_t)n;
    } else if (p->array && uses[i].writes) {
      continue; // `lock` says where it is
    } else if (p->array || p->kind == K_STRING) {
      uses[i].held = p->array ? rb_str_new_frozen(argv[i]) : text(p, argv[i]);
      s->v.p = RSTRING_PTR(uses[i].held);
      s->len = RSTRING_LEN(uses[i].held);
    } else if (p->kind == K_FLOAT || p->kind == K_FLOAT32) {
      s->v.f = real(p, argv[i]);
    } else {
      s->v.i = p->kind == K_BOOL ? truth(p, argv[i]) : integer(p, argv[i]);
    }
  }

  // A signal or `Thread#raise` can stop it before it starts, and never with a
  // string still locked.
  Call call = {l, f->index, 0, slots, {{0}, 0}, false, NULL};
  while (!call.done) {
    rb_thread_check_ints();
    int locked = 0, failed = 0;
    for (; locked < argc && !failed; locked++)
      if (LOCKED(locked)) rb_protect(lock, argv[locked], &failed);
    for (int i = 0; i < argc && !failed; i++) {
      if (!LOCKED(uses[i].first) || !f->params[i].array) continue;
      slots[i].v.p = RSTRING_PTR(argv[i]);
      slots[i].len = RSTRING_LEN(argv[i]);
    }
    if (!failed) rb_thread_call_without_gvl2(run, &call, NULL, NULL);
    for (int i = 0; i < locked - !!failed; i++)
      if (LOCKED(i)) rb_str_unlocktmp(argv[i]);
    if (failed) rb_jump_tag(failed);
  }

  VALUE result = Qnil;
  if (call.status) {
    result = rb_utf8_str_new_cstr(call.error ? call.error : "");
    free(call.error);
  } else {
    result = received(l, f, &call.result);
  }
  // A call that fails can have changed some elements before.
  for (int i = 0; i < argc; i++) {
    if (uses[i].writes && uses[i].first == i) {
      if (LOCKED(i)) ENC_CODERANGE_CLEAR(argv[i]);
      else give_back(argv[i], f->params[i].kind, slots[i].v.p, (long)slots[i].len);
    }
    if (uses[i].held != Qnil && RB_TYPE_P(argv[i], T_ARRAY)) rb_free_tmp_buffer(&uses[i].held);
  }
  if (!call.status) return result;

  result = rb_sprintf("%s.%s: %" PRIsVALUE, l->module, f->name, rb_funcall(result, rb_intern("scrub"), 0));
  rb_exc_raise(rb_exc_new_str(rb_path2class("Zeus::Error"), result));
}
#undef LOCKED

static VALUE member(VALUE hash, const char *name) { return rb_hash_aref(hash, rb_str_new_cstr(name)); }

static char *kept(VALUE text) { return ruby_strdup(StringValueCStr(text)); }

static void type_of(VALUE text, Kind *kind, bool *array) {
  const char *name = StringValueCStr(text);
  size_t n = strlen(name);
  *array = n > 2 && !strcmp(name + n - 2, "[]");
  if (*array) n -= 2;
  for (int k = 0; k < KINDS; k++) {
    if (strlen(NAMES[k]) != n || memcmp(NAMES[k], name, n)) continue;
    *kind = (Kind)k;
    return;
  }
  rb_raise(rb_eLoadError, "a type that this version does not know: %s", name);
}

// An object with a method for each function of the manifest. The addresses are
// those of `zeus_call`, `zeus_error` and `zeus_free`.
static VALUE open_library(VALUE class, VALUE call, VALUE error, VALUE release, VALUE manifest) {
  Library *l;
  VALUE self = TypedData_Make_Struct(class, Library, &TYPE, l);
  l->by_id = st_init_numtable();
  l->call = (int32_t (*)(int32_t, const Slot *, Slot *))(uintptr_t)NUM2ULL(call);
  l->error = (const char *(*)(void))(uintptr_t)NUM2ULL(error);
  l->free = (void (*)(void *))(uintptr_t)NUM2ULL(release);
  l->module = kept(member(manifest, "module"));
  VALUE functions = member(manifest, "functions");
  Check_Type(functions, T_ARRAY);
  long count = RARRAY_LEN(functions);
  l->functions = ZALLOC_N(Function, count);
  l->count = count;
  for (long i = 0; i < count; i++) {
    Function *f = &l->functions[i];
    VALUE one = rb_ary_entry(functions, i), params = member(one, "params"), gives = member(one, "returns");
    Check_Type(params, T_ARRAY);
    f->name = kept(member(one, "name"));
    f->index = (int32_t)i;
    f->params = ZALLOC_N(Param, RARRAY_LEN(params));
    f->count = (int)RARRAY_LEN(params);
    for (int k = 0; k < f->count; k++) {
      VALUE p = rb_ary_entry(params, k);
      f->params[k].name = kept(member(p, "name"));
      // An older library does not say what it writes.
      f->params[k].writes = member(p, "writes") != Qfalse;
      type_of(member(p, "type"), &f->params[k].kind, &f->params[k].array);
    }
    if ((f->gives = !NIL_P(gives))) type_of(gives, &f->kind, &f->array);
    st_insert(l->by_id, (st_data_t)rb_intern(f->name), (st_data_t)f);
    rb_define_singleton_method(self, f->name, invoke, -1);
  }
  return self;
}

void Init_native(void) {
  VALUE class = rb_define_class_under(rb_define_module("Zeus"), "Native", rb_cObject);
  rb_undef_alloc_func(class);
  rb_define_singleton_method(class, "open", open_library, 4);
}

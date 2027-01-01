# The parts of the LLVM IR that are the same for every program.

# The types, and what the runtime has. An object from the cache would show its old
# number without a `source_filename`, which is the same for every unit.
const HEADER = "source_filename = \"zeus\"
%str = type { ptr, i64 }
%arr = type { ptr, i64, i64, ptr }
%arena = type { ptr, ptr, ptr, ptr, ptr }
%fn = type { ptr, ptr }
%failure = type { %str, i64, i32 }
%hash = type { ptr, i64, i64, ptr, ptr, i64, i64, i64 }

declare void @zs_arena_open(ptr) nounwind
declare void @zs_arena_close(ptr) nounwind
declare noalias nonnull ptr @zs_array_new(ptr, i64, i64, i64) nounwind
declare i64 @zs_small_dot(ptr, ptr, i64, i64) nounwind memory(argmem: read)
declare void @zs_array_grow(ptr, i64) nounwind
declare void @zs_array_room(ptr, i64, i64) nounwind
declare void @zs_concat(ptr, ptr, ptr, i64) nounwind
declare i32 @zs_str_cmp(ptr, ptr) nounwind memory(read)
declare i16 @llvm.cttz.i16(i16, i1)
declare i32 @memcmp(ptr nocapture, ptr nocapture, i64) nounwind willreturn memory(argmem: read)
declare i64 @zs_str_chars(ptr) nounwind memory(read)
declare i64 @zs_char_end(ptr, i64) cold nounwind memory(read)
declare noalias nonnull ptr @zs_str_bytes(ptr, ptr) nounwind
declare void @zs_bytes_str(ptr, ptr, ptr) nounwind
declare void @zs_int_str(ptr, ptr, i64) nounwind
declare void @zs_float_str(ptr, ptr, double) nounwind
declare void @zs_print_str(ptr) nounwind
declare void @zs_print_int(i64) nounwind
declare void @zs_print_float(double) nounwind
declare void @zs_print_float32(float) nounwind
declare void @zs_float32_str(ptr, ptr, float) nounwind
declare void @zs_print_char(i32) nounwind
declare double @zs_clock() nounwind
declare double @zs_sum_float(ptr) nounwind memory(read)
declare double @zs_min_float(ptr) nounwind memory(read)
declare double @zs_max_float(ptr) nounwind memory(read)
declare float @zs_min_float32(ptr) nounwind memory(read)
declare float @zs_max_float32(ptr) nounwind memory(read)
declare i64 @zs_min_int(ptr) nounwind memory(read)
declare i64 @llvm.smax.i64(i64, i64)
declare i64 @llvm.smin.i64(i64, i64)
declare i64 @zs_max_int(ptr) nounwind memory(read)
declare double @zs_sum_float32(ptr) nounwind memory(read)
declare i64 @zs_sum_byte(ptr) nounwind memory(read)
declare i64 @zs_sum_int(ptr, i1 zeroext, i64) nounwind
declare double @zs_dot_float(ptr, ptr, i64) nounwind
declare double @zs_dot_float32(ptr, ptr, i64) nounwind
declare i64 @zs_dot_int(ptr, ptr, i1 zeroext, i64) nounwind
declare noalias nonnull ptr @zs_hash_new(ptr) nounwind
declare ptr @zs_hash_find_int(ptr, i64, i64) nounwind memory(read)
declare ptr @zs_hash_find_str(ptr, ptr, i64) nounwind memory(read)
declare nonnull ptr @zs_hash_add_int(ptr, i64, i64) nounwind
declare nonnull ptr @zs_hash_add_str(ptr, ptr, i64, i1 zeroext) nounwind
declare void @zs_hash_delete(ptr, ptr) nounwind
declare void @llvm.memcpy.p0.p0.i64(ptr nocapture writeonly, ptr nocapture readonly, i64, i1)
declare i1 @zs_overlap(ptr, ptr, i64) nounwind memory(read)
declare i32 @zs_try(ptr, ptr, ptr, ptr, i32) nounwind
declare void @zs_fail_again(ptr) cold noreturn nounwind
declare void @zs_parallel(ptr, ptr, i64, i64, i32) nounwind
declare i32 @zs_card(i32, ptr, ptr, i32, i32) nounwind
declare void @zs_card_touch(ptr, i64, i32) nounwind
declare void @zs_card_back() nounwind
declare void @zs_card_leave() nounwind
declare i32 @zs_keep_open(ptr) nounwind
declare void @zs_keep_done(ptr) nounwind
declare void @zs_keep_enter() nounwind
declare void @zs_card_look() nounwind
declare void @zs_card_start(ptr, i32) nounwind
declare noalias nonnull ptr @zs_sort(ptr, ptr, i64, ptr, i32) nounwind
declare noalias nonnull ptr @zs_hash_list(ptr, ptr, i64, i64, i64) nounwind
declare void @zs_fail_key_int(i64, i64) cold noreturn nounwind
declare void @zs_fail_key_str(ptr, i64) cold noreturn nounwind
declare void @zs_fail_walk(i64) cold noreturn nounwind
declare void @zs_fail_index(i64, i64, i64) cold noreturn nounwind
declare void @zs_fail_slice(i64, i64, i64) cold noreturn nounwind
declare void @zs_fail_overflow(i64) cold noreturn nounwind
declare void @zs_fail_added(ptr, i64, i64) cold noreturn nounwind
declare void @zs_fail_zero(i64) cold noreturn nounwind
declare void @zs_fail_empty(i64) cold noreturn nounwind
declare preserve_mostcc void @zs_deep(i64) cold nounwind
declare void @zs_fail_assert(i64) cold noreturn nounwind
declare void @zs_fail_user(ptr, i64) cold noreturn nounwind
declare void @zs_fail_text(ptr, i64) cold noreturn nounwind
declare void @zs_exit(i64, i64) cold noreturn nounwind
declare {i64, i1} @llvm.sadd.with.overflow.i64(i64, i64)
declare {i64, i1} @llvm.ssub.with.overflow.i64(i64, i64)
declare {i64, i1} @llvm.smul.with.overflow.i64(i64, i64)
declare i32 @llvm.fshr.i32(i32, i32, i32)
declare void @llvm.assume(i1)
declare ptr @llvm.stacksave()
declare i64 @llvm.fptosi.sat.i64.f32(float)
declare i64 @llvm.fptosi.sat.i64.f64(double)
declare i64 @llvm.abs.i64(i64, i1)
declare double @llvm.fabs.f64(double)
declare double @llvm.floor.f64(double)
declare float @llvm.floor.f32(float)
declare double @llvm.ceil.f64(double)
declare float @llvm.ceil.f32(float)
declare float @llvm.fabs.f32(float)
declare double @llvm.sqrt.f64(double)
declare float @llvm.sqrt.f32(float)
declare <8 x float> @llvm.sqrt.v8f32(<8 x float>)
declare <4 x double> @llvm.sqrt.v4f64(<4 x double>)
declare <8 x float> @llvm.fabs.v8f32(<8 x float>)
declare <4 x double> @llvm.fabs.v4f64(<4 x double>)
declare i64 @llvm.usub.sat.i64(i64, i64)
declare ptr @zs_array_recast(ptr, ptr, i64, i64, i64)
declare void @zs_fail_lanes(i64, i64, i64, i64) cold noreturn
declare double @llvm.sin.f64(double)
declare double @llvm.cos.f64(double)
declare double @llvm.exp.f64(double)
declare double @llvm.log.f64(double)
declare double @llvm.log2.f64(double)
declare double @llvm.log10.f64(double)
declare double @llvm.pow.f64(double, double)
declare float @llvm.sin.f32(float)
declare float @llvm.cos.f32(float)
declare float @llvm.exp.f32(float)
declare float @llvm.log.f32(float)
declare float @llvm.log2.f32(float)
declare float @llvm.log10.f32(float)
declare float @llvm.pow.f32(float, float)
declare i64 @zs_sum_int8(ptr) nounwind memory(read)
declare i64 @zs_sum_int16(ptr) nounwind memory(read)
declare i64 @zs_sum_int32(ptr) nounwind memory(read)
declare double @zs_sum_float16(ptr) nounwind memory(read)
declare i64 @zs_dot_byte(ptr, ptr, i64) nounwind
declare i64 @zs_dot_int8(ptr, ptr, i64) nounwind
declare i64 @zs_dot_int16(ptr, ptr, i64) nounwind
declare i64 @zs_dot_int32(ptr, ptr, i1 zeroext, i64) nounwind
declare double @zs_dot_float16(ptr, ptr, i64) nounwind
declare void @zs_fail_fit(i64, i32, i64) cold noreturn nounwind
declare i64 @zs_power(i64, i64, i1 zeroext, i64) nounwind
declare double @llvm.copysign.f64(double, double)
declare float @llvm.copysign.f32(float, float)
declare i64 @llvm.ssub.sat.i64(i64, i64)
declare i64 @llvm.sadd.sat.i64(i64, i64)
"

# Between `Float16` and the others, with whole numbers only: the same everywhere,
# and LLVM does several at once.
const HALF = "
define internal float @half.to.float(i16 %h) alwaysinline nounwind {
  %w = zext i16 %h to i32
  %rest = and i32 %w, 32767
  %minus = and i32 %w, 32768
  %sign = shl i32 %minus, 16
  %wide = shl i32 %rest, 13
  %usual = add i32 %wide, 939524096
  %endless = add i32 %wide, 1879048192
  %tiny = add i32 %wide, 947912704
  %tiny.f = bitcast i32 %tiny to float
  %tiny.g = fsub float %tiny.f, 0x3F10000000000000
  %tiny.i = bitcast float %tiny.g to i32
  %is.endless = icmp uge i32 %rest, 31744
  %is.tiny = icmp ult i32 %rest, 1024
  %a = select i1 %is.endless, i32 %endless, i32 %usual
  %b = select i1 %is.tiny, i32 %tiny.i, i32 %a
  %c = or i32 %b, %sign
  %f = bitcast i32 %c to float
  ret float %f
}
define internal i16 @half.of.float(float %f) alwaysinline nounwind {
  %w = bitcast float %f to i32
  %rest = and i32 %w, 2147483647
  %high = lshr i32 %w, 16
  %sign = and i32 %high, 32768
  %no.number = icmp ugt i32 %rest, 2139095040
  %endless = select i1 %no.number, i32 32256, i32 31744
  %rest.f = bitcast i32 %rest to float
  %tiny.f = fadd float %rest.f, 5.0e-1
  %tiny.i = bitcast float %tiny.f to i32
  %tiny = sub i32 %tiny.i, 1056964608
  %last = lshr i32 %rest, 13
  %odd = and i32 %last, 1
  %moved = add i32 %rest, -939520001
  %even = add i32 %moved, %odd
  %usual = lshr i32 %even, 13
  %is.endless = icmp uge i32 %rest, 1199570944
  %is.tiny = icmp ult i32 %rest, 947912704
  %a = select i1 %is.endless, i32 %endless, i32 %usual
  %b = select i1 %is.tiny, i32 %tiny, i32 %a
  %c = or i32 %b, %sign
  %h = trunc i32 %c to i16
  ret i16 %h
}
; A float between the two would be rounded twice, unless its last bit says that
; something was lost.
define internal i16 @half.of.double(double %d) alwaysinline nounwind {
  %f = fptrunc double %d to float
  %back = fpext float %f to double
  %lost = fcmp one double %back, %d
  %size = call double @llvm.fabs.f64(double %d)
  %size.f = call double @llvm.fabs.f64(double %back)
  %more = fcmp ogt double %size.f, %size
  %bits = bitcast float %f to i32
  %less = add i32 %bits, -1
  %cut = select i1 %more, i32 %less, i32 %bits
  %odd = or i32 %cut, 1
  %all = select i1 %lost, i32 %odd, i32 %bits
  %g = bitcast i32 %all to float
  %h = call i16 @half.of.float(float %g)
  ret i16 %h
}
"

# An array's header is never written by a write to its elements. Telling LLVM so
# lets it keep the length and the data pointer in registers inside a loop.
const TBAA = "
!0 = !{!\"zeus\"}
!1 = !{!\"header\", !0, i64 0}
!2 = !{!\"data\", !0, i64 0}
!3 = !{!\"int\", !2, i64 0}
!4 = !{!\"float\", !2, i64 0}
!5 = !{!\"byte\", !2, i64 0}
!6 = !{!\"float32\", !2, i64 0}
!11 = !{!1, !1, i64 0}
!12 = !{!2, !2, i64 0}
!13 = !{!3, !3, i64 0}
!14 = !{!4, !4, i64 0}
!15 = !{!5, !5, i64 0}
!16 = !{!6, !6, i64 0}
!21 = !{!\"int16\", !2, i64 0}
!22 = !{!21, !21, i64 0}
!23 = !{!\"int32\", !2, i64 0}
!24 = !{!23, !23, i64 0}
!25 = !{!\"float16\", !2, i64 0}
!26 = !{!25, !25, i64 0}
"
const HDR = ", !tbaa !11"

# What stands for a `ZKeep` of the runtime.
const ROOM = "{ [6 x ptr], i64 }"

# `exp`, `log` and `tanh` on `Float32` and `Float32x8`, written with sums and
# products only. LLVM can then compute several at once in a loop, and the digits
# are the same on every machine.
#
# `T` is the float or the vector, `I` the integers of the same size, and `B` one
# `i1` for each. `~2.5` is the float in every lane, and `^23` the integer.
#
# `e^x` is `2^n * e^r` with `r` close to 0, for which a polynomial does. Adding a
# large number and taking it away rounds to `n`, and leaves `n` in its bits.
# `@part` gives `e^r - 1`, which keeps the digits of a small `x`.
const MATHS = "
define internal T @part.S(T %x, ptr %times) alwaysinline nounwind {
  %a = fmul T %x, ~1.44269504088896341
  %b = fadd T %a, ~12582912.0
  %n = fsub T %b, ~12582912.0
  %c = fmul T %n, ~0.693145751953125
  %d = fmul T %n, ~1.428606765330187e-06
  %e = fsub T %x, %c
  %r = fsub T %e, %d
  %z = fmul T %r, %r
  %p1 = fmul T %r, ~0.0013814768753945827
  %p2 = fadd T %p1, ~0.008368737995624542
  %p3 = fmul T %p2, %r
  %p4 = fadd T %p3, ~0.04166838526725769
  %p5 = fmul T %p4, %r
  %p6 = fadd T %p5, ~0.1666652113199234
  %p7 = fmul T %p6, %r
  %p8 = fadd T %p7, ~0.4999999403953552
  %p9 = fmul T %p8, %z
  %y = fadd T %p9, %r
  %bits = bitcast T %b to I
  %k = sub I %bits, ^1262485504
  store I %k, ptr %times
  ret T %y
}
define internal T @power.S(I %k) alwaysinline nounwind {
  %a = add I %k, ^127
  %b = shl I %a, ^23
  %f = bitcast I %b to T
  ret T %f
}
define internal T @math.exp.S(T %x) alwaysinline nounwind {
  %times = alloca I
  %high = fcmp ogt T %x, ~89.0
  %a = select B %high, T ~89.0, T %x
  %low = fcmp olt T %a, ~-104.0
  %b = select B %low, T ~-104.0, T %a
  %e = call T @part.S(T %b, ptr %times)
  %y = fadd T %e, ~1.0
  %k = load I, ptr %times
  %half = ashr I %k, ^1
  %rest = sub I %k, %half
  %p = call T @power.S(I %half)
  %q = call T @power.S(I %rest)
  %z = fmul T %y, %p
  %out = fmul T %z, %q
  ret T %out
}
define internal T @math.tanh.S(T %x) alwaysinline nounwind {
  %times = alloca I
  %bits = bitcast T %x to I
  %sign = and I %bits, ^-2147483648
  %size.i = and I %bits, ^2147483647
  %size = bitcast I %size.i to T
  %high = fcmp ogt T %size, ~10.0
  %a = select B %high, T ~10.0, T %size
  %two = fadd T %a, %a
  %e = call T @part.S(T %two, ptr %times)
  %k = load I, ptr %times
  %p = call T @power.S(I %k)
  %b = fmul T %e, %p
  %c = fsub T %p, ~1.0
  %up = fadd T %b, %c
  %down = fadd T %up, ~2.0
  %y = fdiv T %up, %down
  %y.i = bitcast T %y to I
  %out.i = or I %y.i, %sign
  %out = bitcast I %out.i to T
  ret T %out
}
; `x` is `2^n * m`, with `m` between 0.7 and 1.4.
define internal T @math.log.S(T %x) alwaysinline nounwind {
  %tiny = fcmp olt T %x, ~1.1754943508222875e-38
  %more = fmul T %x, ~8388608.0
  %v = select B %tiny, T %more, T %x
  %less = select B %tiny, I ^-23, I ^0
  %bits = bitcast T %v to I
  %a = sub I %bits, ^1060439283
  %b = ashr I %a, ^23
  %k = add I %b, %less
  %c = and I %a, ^8388607
  %d = add I %c, ^1060439283
  %m = bitcast I %d to T
  %n = sitofp I %k to T
  %f = fsub T %m, ~1.0
  %g = fadd T %f, ~2.0
  %s = fdiv T %f, %g
  %z = fmul T %s, %s
  %p1 = fmul T %z, ~0.29872819781303406
  %p2 = fadd T %p1, ~0.39977505803108215
  %p3 = fmul T %p2, %z
  %p4 = fadd T %p3, ~0.6666677594184875
  %p = fmul T %p4, %z
  %ff = fmul T %f, %f
  %h = fmul T %ff, ~0.5
  %q1 = fadd T %h, %p
  %q2 = fmul T %s, %q1
  %l = fmul T %n, ~1.428606765330187e-06
  %q3 = fadd T %q2, %l
  %q4 = fsub T %q3, %h
  %q5 = fadd T %q4, %f
  %u = fmul T %n, ~0.693145751953125
  %y = fadd T %q5, %u
  %usual = fcmp olt T %v, ~inf
  %y1 = select B %usual, T %y, T %v
  %none = fcmp oeq T %x, ~0.0
  %y2 = select B %none, T ~-inf, T %y1
  %under = fcmp olt T %x, ~0.0
  %out = select B %under, T ~nan, T %y2
  ret T %out
}
"

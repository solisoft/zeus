# A constant can use those below it, but not itself.
const FIRST = SECOND + 1
const SECOND = THIRD
const THIRD = SECOND  #! E0210
const ALONE = ALONE * 2  #! E0210
const LATE = clock()  #! E0210
const ZERO = 0
const HALF = 1 / ZERO  #! E0210
const HUGE = 9223372036854775807 + 1  #! E0210
const GOOD = 1 + LAST
const LAST = 5
print(FIRST, SECOND, ALONE, LATE + 1, GOOD, LAST)
n = 3
match n
  n => print(n)  #! E0207
end
x = 3
match n
  x => print(x)  #! E0207
end

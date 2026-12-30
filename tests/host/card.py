"""A library that uses the graphics card, called as other programs do: arrays of
the host, a call that fails, several threads, and a process that is a copy.

    python3 card.py LIBRARY         it prints the same with a card and without
"""

import os
import sys
import threading
from array import array

import zeus

lib = zeus.load(sys.argv[1])


def floats(count, value):
    return array("f", [value]) * count


def stops(xs, at):
    try:
        return lib.then_stops(xs, at)
    except zeus.Error as error:
        return str(error).splitlines()[0]


some = floats(5000, 1.0)
print(lib.turns(some, 9), some[0], some[1], some[4999])
same = floats(3000, 3.0)
print(stops(same, 9), same[0], same[2999])
for i in range(3000):  # the same place, with other numbers
    same[i] = 5.0
print(stops(same, 1), same[0], same[2999])

wrong = []


def work(number):
    for turn in range(60):
        xs, at = floats(2000 + number * 50, number + 1.0), 7 if turn % 2 else 0
        said = lib.twice(xs) if number % 2 else stops(xs, at)
        if {xs[0], xs[7], xs[len(xs) - 1]} != {2.0 * (number + 1)} or (said == 1) != (number % 2 == 0 and at == 0):
            wrong.append((number, turn, xs[7], said))


threads = [threading.Thread(target=work, args=(number,)) for number in range(6)]
for thread in threads:
    thread.start()
for thread in threads:
    thread.join()
print("threads", wrong[:5])

if sys.platform == "linux":
    sys.stdout.flush()
    child = os.fork()
    if not child:
        lib.twice(same)
        print("child", same[9])
        sys.stdout.flush()
        os._exit(0)
    print(os.waitpid(child, 0)[1])
lib.twice(same)
print(same[9])

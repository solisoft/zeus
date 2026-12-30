"""A library that keeps values from one call to the next, called as other programs
do: from several threads, after a failure, and by a process that is a copy.

    python3 kept.py LIBRARY         it prints the same with a card and without
"""

import os
import sys
import threading
import warnings
from array import array

import zeus

lib = zeus.load(sys.argv[1])
warnings.simplefilter("ignore")  # about threads and fork, which is what this tests


def floats(count, value):
    return array("f", [value]) * count


def fails(call, *args):
    try:
        return call(*args)
    except zeus.Error as error:
        return str(error).splitlines()[0]


def show(*what):
    print(*what)
    sys.stdout.flush()


# What cannot be made fails the call, and the next one tries again.
show(fails(lib.level_up), "|", fails(lib.level_up))
os.environ["ZEUS_TEST_LEVEL"] = "41"
show(lib.level_up(), lib.level_up())

given = floats(3000, 2.0)
show(lib.step(given), given[1], given[6], given[2999], lib.look(5), lib.look(19999))
lib.change(5, 100.0)
show(lib.step(given), given[5], given[6], lib.look(5))
show(fails(lib.stops, given, 3), given[5], lib.look(19996))
whole = lib.memory()
show(len(whole), sum(whole))

# The library keeps copies of the texts, and counts them.
show(lib.add("one", 0.5), lib.add("two", 1.0), lib.add("on" + "e", 0.25), lib.said())

wrong = []


def work(number):
    for turn in range(40):
        xs = floats(1000 + 100 * number, 1.0)
        if number % 2:
            lib.step(xs)
            lib.look(number)
            lib.add("one", 1.0)
        else:
            lib.twice(xs)
            if {xs[0], xs[len(xs) - 1]} != {2.0}:
                wrong.append((number, turn, xs[0]))


threads = [threading.Thread(target=work, args=(number,)) for number in range(6)]
for thread in threads:
    thread.start()
for thread in threads:
    thread.join()
show("threads", wrong[:5], lib.step(floats(10, 1.0)), lib.said())

# The memory is what the same calls give one after the other.
show(lib.look(0), lib.look(6), lib.look(19999))

if hasattr(os, "fork") and sys.platform == "linux":
    lib.change(3, 9.0)
    lib.step(floats(10, 1.0))
    child = os.fork()
    if not child:
        show("child", lib.look(3), lib.step(floats(10, 1.0)), lib.look(3), lib.said())
        os._exit(0)
    os.waitpid(child, 0)
    show("parent", lib.look(3), lib.step(floats(10, 1.0)), lib.look(3))

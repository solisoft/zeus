"""python3 python/test_zeus.py FOLDER, where the suite of the compiler has built
`examples/stats.zs`, `examples/diff.zs` and the ones of `tests/lib`."""

import random
import sys
import tempfile
import threading
import unittest
from array import array
from concurrent.futures import ThreadPoolExecutor
from difflib import SequenceMatcher
from pathlib import Path

import zeus

SUFFIX = {"darwin": ".dylib", "win32": ".dll"}.get(sys.platform, ".so")
FOLDER = Path(sys.argv.pop(1))


def library(name):
    return zeus.load(FOLDER / f"lib{name}{SUFFIX}")


class Calls(unittest.TestCase):
    def setUp(self):
        self.stats = library("stats")

    def test_an_array_is_lent_and_written_in_place(self):
        out = array("d", [0, 0])
        self.assertIs(self.stats.summary(array("d", [2, 4, 4, 4, 5, 5, 7, 9]), out), True)
        self.assertEqual(list(out), [5.0, 2.0])
        self.assertIs(self.stats.summary(array("d"), out), False)

    def test_a_list_is_accepted_where_it_is_only_read(self):
        out = array("d", [0, 0])
        self.stats.summary([1, 3.0], out)
        self.assertEqual(list(out), [2.0, 1.0])
        with self.assertRaisesRegex(TypeError, r'`out` is written .* array\.array\("d"\)'):
            self.stats.summary([1.0], [0.0, 0.0])

    def test_bytes_and_any_view_of_them(self):
        for data in (b"abca", bytearray(b"abca"), memoryview(b"xabca")[1:]):
            counts = array("q", bytes(8 * 256))
            self.stats.histogram(data, counts)
            self.assertEqual([counts[ord(c)] for c in "abcd"], [2, 1, 1, 0])

    def test_text_and_numbers(self):
        self.assertEqual(self.stats.shout("Zoé ", 2), "ZOé ZOé !")
        self.assertEqual(self.stats.shout("", 0), "!")
        self.assertEqual(self.stats.checked_div(-(2**63), 1), -(2**63))
        self.assertEqual((self.stats.flip(True, 0), self.stats.flip(False, 7)), (255, 7))

    def test_a_failure_is_an_exception_and_the_library_goes_on(self):
        with self.assertRaisesRegex(zeus.Error, r"stats\.checked_div: .*zero.* at .*stats\.zs:\d+"):
            self.stats.checked_div(1, 0)
        with self.assertRaisesRegex(zeus.Error, "out of bounds"):
            self.stats.summary([1.0], array("d", [0]))
        self.assertEqual(self.stats.checked_div(6, 3), 2)

    def test_a_wrong_argument_is_named(self):
        out = array("d", [0, 0])
        for wanted, call in (
            (r"stats\.summary\(\) takes 2 arguments, got 1", lambda: self.stats.summary(out)),
            (r"`xs` must hold Float items .* got format 'q'", lambda: self.stats.summary(array("q", [1]), out)),
            ("`xs` must be an array of Float, got int", lambda: self.stats.summary(3, out)),
            ("`xs` must be one block", lambda: self.stats.summary(memoryview(array("d", [1, 2, 3, 4]))[::2], out)),
            ("`out` is written .* read-only", lambda: self.stats.summary(out, memoryview(out).toreadonly())),
            ("`a` must be an Int, got float", lambda: self.stats.checked_div(1.5, 1)),
            ("`b` must be a Bool, got int", lambda: self.stats.flip(1, 1)),
            ("`text` must be a String, got bytes", lambda: self.stats.shout(b"a", 1)),
        ):
            with self.subTest(wanted), self.assertRaisesRegex(TypeError, wanted):
                call()
        for call in (lambda: self.stats.flip(False, 256), lambda: self.stats.checked_div(2**63, 1)):
            self.assertRaises(OverflowError, call)

    def test_what_is_not_there(self):
        with self.assertRaisesRegex(AttributeError, "`stats` has no function `nope`"):
            self.stats.nope()
        self.assertRaises(OSError, zeus.load, FOLDER / "libnope.so")
        self.assertEqual(self.stats.flip.__doc__, "flip(b: Bool, low: Byte) -> Byte")

    def test_a_struct_or_an_array_kept_by_the_library_changes_nothing_here(self):
        a, b = array("q", [1, 2]), array("q", [5, 6])
        library("writes").direct_rw(a, b)
        self.assertEqual((list(a), list(b)), ([1, 2], [1, 6]))
        self.assertRaises(TypeError, library("writes").direct_rw, b, (1, 2))

    def test_threads_get_their_own_errors(self):
        def one(n):
            try:
                self.stats.summary([1.0] * n, array("d", [0] * (n % 2)))
            except zeus.Error as e:
                return str(e)

        with ThreadPoolExecutor(8) as pool:
            for n, message in enumerate(pool.map(one, range(1, 400)), 1):
                self.assertIn(f"index {n % 2} is out of bounds (length {n % 2})", message)


class Difference(unittest.TestCase):
    """`examples/diff.zs` finds what `difflib` finds."""

    def common(self, a, b):
        numbers = {}
        x, y = (array("q", [numbers.setdefault(w, len(numbers)) for w in words]) for words in (a, b))
        out = array("q", bytes(24 * min(len(a), len(b))))
        count = library("diff").common(x, y, len(numbers), out)
        runs = []
        for i, j, size in sorted(tuple(out[3 * k : 3 * k + 3]) for k in range(count)):
            if runs and runs[-1][0] + runs[-1][2] == i and runs[-1][1] + runs[-1][2] == j:
                runs[-1] = (runs[-1][0], runs[-1][1], runs[-1][2] + size)
            else:
                runs.append((i, j, size))
        return runs

    def test_against_difflib(self):
        chance = random.Random(7)
        for _ in range(2000):
            kinds = chance.choice([1, 2, 3, 8, 40])
            a = [chance.randrange(kinds) for _ in range(chance.randrange(40))]
            b = [w for w in a if chance.random() < 0.9] if chance.random() < 0.5 else list(a[::-1])
            for _ in range(chance.randrange(4)):
                b.insert(chance.randrange(len(b) + 1), chance.randrange(kinds + 1))
            wanted = SequenceMatcher(None, a, b, autojunk=False).get_matching_blocks()[:-1]
            self.assertEqual(self.common(a, b), [tuple(m) for m in wanted], (a, b))

    def test_floats_of_32_bits(self):
        singles = library("singles")
        xs = array("f", [1.5, 2.5, 0.1])
        self.assertEqual(singles.scale(xs, 2), 8.200000002980232)
        self.assertEqual(list(xs), [3.0, 5.0, 0.20000000298023224])
        self.assertEqual(singles.half(0.2), 0.10000000149011612)
        self.assertEqual(singles.similarity([1, 0], (1.0, 1.0)), 1.0)
        with self.assertRaisesRegex(TypeError, r"`xs` must hold Float32 items \(format 'f'\), got format 'd'"):
            singles.scale(array("d", [1.0]), 2)
        with self.assertRaisesRegex(TypeError, "`x` must be a Float32, got str"):
            singles.half("0.2")

    def test_whole_numbers_of_8_to_32_bits(self):
        compact = library("compact")
        self.assertEqual(compact.add(-3, -200, -50), -3200050)
        self.assertEqual((compact.low(-128), compact.middle(-300), compact.high(-(2**31))), (-128, -300, -(2**31)))
        with self.assertRaisesRegex(zeus.Error, "128 does not fit in Int8 at .*compact.zs:7:3"):
            compact.low(128)
        with self.assertRaisesRegex(OverflowError, "`b`: 32768 does not fit in a Zeus Int16"):
            compact.add(1, 32768, 1)
        with self.assertRaisesRegex(TypeError, "`c` must be an Int32, got float"):
            compact.add(1, 2, 3.0)
        self.assertEqual(compact.score(array("b", [1, -2, 3]), [4, 5, 6]), 12)
        xs = array("h", [1, -2])
        compact.move(xs, -5)
        self.assertEqual(xs, array("h", [-4, -7]))
        self.assertEqual(compact.places(3), array("i", [0, -100000, -200000]))
        self.assertEqual(compact.quantized([0.5, -1.0, 9.0], 127.0), array("b", [64, -127, 127]))
        with self.assertRaisesRegex(TypeError, r"`xs` must hold Int16 items \(format 'h'\), got format 'i'"):
            compact.move(array("i", [1]), 1)

    def test_arrays_come_back(self):
        results = library("results")
        self.assertEqual(results.squares(4), array("q", [0, 1, 4, 9]))
        self.assertEqual(results.squares(0), array("q"))
        self.assertEqual(results.halves([1, 5]), array("d", [0.5, 2.5]))
        self.assertEqual(results.singles([0.1]), array("f", [0.1]))
        self.assertEqual(results.letters("é"), "é".encode())
        self.assertEqual(results.positive([3, -1]), [True, False])
        # What came back is a copy: the library keeps nothing of it.
        xs = array("q", [1, 2])
        ys = results.same(xs)
        xs[1] = 5
        self.assertEqual((list(xs), list(ys)), ([7, 5], [7, 2]))

    def test_an_endless_recursion_is_an_error(self):
        down = library("deep").down

        def deep():
            for _ in range(2):
                self.assertEqual(down(1000), 1000)
                with self.assertRaisesRegex(zeus.Error, r"too many nested calls.* at .*deep\.zs:2:1"):
                    down(1 << 60)

        deep()
        # A thread has a smaller stack, and here a very small one.
        former = threading.stack_size(256 * 1024)
        try:
            with ThreadPoolExecutor(2) as pool:
                for done in [pool.submit(deep) for _ in range(4)]:
                    done.result()
        finally:
            threading.stack_size(former)

    def test_an_error_that_the_function_catches_stays_there(self):
        errors = library("errors")

        def all_of_them():
            self.assertEqual(errors.count_over([1, 5, 9, 9], 5), 2)
            with self.assertRaisesRegex(zeus.Error, r"4 are over 5 at .*errors\.zs:15:3"):
                errors.count_over([9, 9, 9, 9], 5)
            self.assertEqual(errors.depth(5), "5")
            self.assertRegex(errors.depth(10**9), r"^too many nested calls: .* at .*errors\.zs:20:1, and then 3$")
            self.assertEqual(errors.room(10**14), -1)
            self.assertEqual(errors.room(5), 5)

        all_of_them()
        with ThreadPoolExecutor(4) as pool:
            for done in [pool.submit(all_of_them) for _ in range(8)]:
                done.result()

    def test_a_loop_on_several_cores(self):
        cores = library("cores")

        def rounds(k):
            for j in range(400):
                k = (k * 31 + j) % 1000003
            return k

        want = [rounds(i) for i in range(3000)]
        with ThreadPoolExecutor(4) as pool:
            for got in pool.map(cores.rounds, [3000] * 40):
                self.assertEqual(list(got), want)
        xs = array("q", range(3000))
        by = array("q", [1] * 3000)
        cores.divide(xs, by)
        self.assertEqual(list(xs), want)
        by[2900] = by[1234] = 0
        for _ in range(50):
            with self.assertRaisesRegex(zeus.Error, r"division by zero at .*cores\.zs:21:13"):
                cores.divide(xs, by[:2901])

    def test_a_parallel_loop_sees_that_two_arrays_share_memory(self):
        shift = library("cores").shift
        xs = array("d", range(10))
        out = array("d", bytes(80))
        shift(xs, out)
        self.assertEqual(list(out[1:]), list(xs[:-1]))
        view = memoryview(xs)
        for a, b in [(xs, xs), (view[:5], view[4:9]), (view[4:9], view[:5])]:
            with self.assertRaisesRegex(zeus.Error, "are the same array"):
                shift(a, b)
        shift(view[:5], view[5:])
        self.assertEqual(list(xs), [0, 1, 2, 3, 4, 5, 0, 1, 2, 3])

    def test_files(self):
        system = library("system")
        with tempfile.TemporaryDirectory() as folder:
            path = str(Path(folder) / "a.txt")
            system.save(path, "three words here")
            self.assertEqual(Path(path).read_text(), "three words here")
            self.assertEqual(system.words(path), 3)
        with self.assertRaisesRegex(zeus.Error, r"cannot read '.*a\.txt': No such file or directory at .*:2:3"):
            system.words(path)
        with self.assertRaisesRegex(zeus.Error, "a library cannot end the program that uses it"):
            system.stop()
        self.assertEqual(system.arguments(), 0)


if __name__ == "__main__":
    unittest.main()

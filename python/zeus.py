"""Call a library built by `zeus build FILE.zs --lib`.

    import zeus

    stats = zeus.load("libstats.so")
    stats.summary(samples, out)

The library lists its own functions and their types, so there is nothing to
declare. Arrays are lent, not copied: pass an `array.array`, a NumPy array, or
anything else with the buffer protocol.
"""

from __future__ import annotations

import ctypes
import json
import operator
import os
from array import array
from collections.abc import Callable
from typing import Any

__all__ = ["Error", "Library", "load"]

# The versions of the calling convention that this module knows. The second one
# adds arrays as results.
ABI = (1, 2)
# The items of an array: what `array.array` calls them, and the formats a buffer
# may announce for the same bytes.
ITEMS = {
    "Float": ("d", "d"),
    "Float32": ("f", "f"),
    "Int": ("q", "ql"),
    "Int32": ("i", "il"),
    "Int16": ("h", "h"),
    "Int8": ("b", "b"),
    "Byte": ("B", "B"),
    "Bool": ("B", "?"),
}
# The lowest and the highest whole numbers.
ENDS = {"Byte": (0, 255)} | {f"Int{n}" if n < 64 else "Int": (-(2 ** (n - 1)), 2 ** (n - 1) - 1) for n in (8, 16, 32, 64)}


class Error(RuntimeError):
    """The library stopped: an index out of bounds, a division by zero, a `throw`…"""


class _Slot(ctypes.Structure):
    """One argument or result: a number, or an address and a length."""

    _fields_ = [("bits", ctypes.c_uint64), ("len", ctypes.c_int64)]


def _wrong(name: str, wanted: str, got: object) -> TypeError:
    return TypeError(f"`{name}` must be {wanted}, got {type(got).__name__}")


def _number(name: str, kind: str, value: Any) -> int:
    """The 64 bits of a number."""
    if kind == "Bool":
        if type(value).__name__ not in ("bool", "bool_"):
            raise _wrong(name, "a Bool", value)
        return int(value)
    if kind in ("Float", "Float32"):  # both cross as 64 bits
        try:
            return ctypes.c_uint64.from_buffer_copy(ctypes.c_double(value)).value
        except TypeError:
            raise _wrong(name, f"a {kind}", value) from None
    try:
        number = operator.index(value)
    except TypeError:
        raise _wrong(name, f"a {kind}" if kind == "Byte" else f"an {kind}", value) from None
    low, high = ENDS[kind]
    if not low <= number <= high:
        raise OverflowError(f"`{name}`: {number} does not fit in a Zeus {kind}")
    return number & 0xFFFF_FFFF_FFFF_FFFF


def _lend(name: str, kind: str, writes: bool, value: Any) -> tuple[int, int, object]:
    """The address and the length of an array, and what keeps it in place during the call."""
    code, formats = ITEMS[kind]
    if isinstance(value, (list, tuple)):
        if writes:
            raise TypeError(f'`{name}` is written by the function: pass an array.array("{code}"), not a copy of a list')
        value = array(code, value)
    try:
        view = memoryview(value)
    except TypeError:
        raise _wrong(name, f"an array of {kind}", value) from None
    if view.format.lstrip("@=<") not in tuple(formats) or view.itemsize != array(code).itemsize:
        raise TypeError(f"`{name}` must hold {kind} items (format {formats[0]!r}), got format {view.format!r}")
    if view.ndim != 1 or not view.c_contiguous:
        raise TypeError(f"`{name}` must be one block of memory with one dimension")
    if view.nbytes == 0:
        return 0, 0, view
    if not view.readonly:
        lent: Any = (ctypes.c_char * view.nbytes).from_buffer(view)
        return ctypes.addressof(lent), len(view), lent
    if writes:
        raise TypeError(f"`{name}` is written by the function, and this {type(value).__name__} is read-only")
    # `ctypes` gives the address of read-only memory for `bytes` alone.
    fixed = value if type(value) is bytes else view.tobytes()
    return ctypes.cast(ctypes.c_char_p(fixed), ctypes.c_void_p).value or 0, len(view), fixed


def _received(kind: str, result: _Slot) -> Any:
    """A copy of the text or the array that the library made for its caller."""
    if kind in ("String", "Byte[]"):
        data = ctypes.string_at(result.bits, result.len)
        return data.decode(errors="replace") if kind == "String" else data
    items = array(ITEMS[kind.removesuffix("[]")][0])
    # Read where they are: `string_at` would be one more copy.
    items.frombytes((ctypes.c_char * (result.len * items.itemsize)).from_address(result.bits))
    return list(map(bool, items)) if kind == "Bool[]" else items


class Library:
    """An open library: one method for each function it exports."""

    def __init__(self, path: str | os.PathLike[str]) -> None:
        # The absolute path: a bare name is looked up in the system's folders.
        full = os.path.abspath(path)
        lib = ctypes.CDLL(full)
        try:
            lib.zeus_manifest.restype = lib.zeus_error.restype = ctypes.c_char_p
            lib.zeus_free.argtypes = [ctypes.c_void_p]
            lib.zeus_free.restype = None
            lib.zeus_call.argtypes = [ctypes.c_int32, ctypes.c_void_p, ctypes.c_void_p]
            lib.zeus_call.restype = ctypes.c_int32
        except AttributeError:
            raise ImportError(f"{full} is not a Zeus library: build it with `zeus build FILE.zs --lib`") from None
        manifest = json.loads(lib.zeus_manifest())
        if manifest["abi"] not in ABI:
            known = " and ".join(map(str, ABI))
            raise ImportError(f"{full} uses version {manifest['abi']} of the calling convention, and this module {known}")
        self._module: str = manifest["module"]
        for index, function in enumerate(manifest["functions"]):
            setattr(self, function["name"], _function(lib, self._module, index, function))

    def __getattr__(self, name: str) -> Callable[..., Any]:
        raise AttributeError(f"the library `{self.__dict__.get('_module')}` has no function `{name}`")

    def __repr__(self) -> str:
        return f"<zeus library {self._module}>"


def _function(lib: ctypes.CDLL, module: str, index: int, about: dict[str, Any]) -> Callable[..., Any]:
    params = [
        (p["name"], p["type"].removesuffix("[]"), p["type"].endswith("[]"), p.get("writes", True))
        for p in about["params"]
    ]
    returns: str | None = about["returns"]
    name = f"{module}.{about['name']}"

    def call(*args: Any) -> Any:
        if len(args) != len(params):
            raise TypeError(f"{name}() takes {len(params)} arguments, got {len(args)}")
        slots = (_Slot * max(1, len(args)))()
        kept = []  # what the slots point at, until the call is over
        for slot, (param, kind, is_array, writes), value in zip(slots, params, args):
            if is_array:
                slot.bits, slot.len, lent = _lend(param, kind, writes, value)
                kept.append(lent)
            elif kind == "String":
                if not isinstance(value, str):
                    raise _wrong(param, "a String", value)
                encoded = value.encode()
                kept.append(encoded)
                slot.bits = ctypes.cast(ctypes.c_char_p(encoded), ctypes.c_void_p).value or 0
                slot.len = len(encoded)
            else:
                slot.bits = _number(param, kind, value)
        result = _Slot()
        # The interpreter is released during the call: other threads go on.
        if lib.zeus_call(index, slots, ctypes.byref(result)) != 0:
            raise Error(f"{name}: {lib.zeus_error().decode(errors='replace')}")
        if returns is None:
            return None
        if returns == "String" or returns.endswith("[]"):
            try:
                return _received(returns, result)
            finally:
                lib.zeus_free(result.bits)
        if returns in ("Float", "Float32"):
            return ctypes.c_double.from_buffer(result).value
        return bool(result.bits) if returns == "Bool" else ctypes.c_int64(result.bits).value

    call.__name__ = about["name"]
    call.__qualname__ = name
    shown = ", ".join(f"{p['name']}: {p['type']}" for p in about["params"])
    call.__doc__ = f"{about['name']}({shown})" + (f" -> {returns}" if returns else "")
    return call


def load(path: str | os.PathLike[str]) -> Library:
    """Open a library. This runs native code: the path must never come from a user."""
    return Library(path)

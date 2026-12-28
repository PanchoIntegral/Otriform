"""Looks for async functions that write past the end of their own frame.

    python3 tests/async_frames.py <executable> [...]

Swift 6.4 can give an async function that keeps a SIMD3 across an `await` a frame 8 or 16 bytes short, with and
without optimization. It then writes over the memory of its caller, and the program ends far from there or not at all.
This is not part of the suite: run it by hand on the application, the helper or the tests after a change of compiler,
or when a program ends with a damaged heap. The executable needs its symbols, on arm64.

The compiler writes down the size of each frame in a record whose symbol ends in `Tu`. The frame is in x22, so this
reads the machine code of the function and of the parts it resumes in, follows the copies of x22, and compares the
last byte they reach with that size. It only sees direct accesses: a frame that passes is not proved to be right.

Ends with 1 if it finds any, and with 2 if it could not measure.
"""
import re
import struct
import subprocess
import sys

ACCESS = re.compile(r"\[(x\d+), #(0x[0-9a-f]+|\d+)\]")
WIDTH = {"x": 8, "w": 4, "q": 16, "d": 8, "s": 4, "h": 2, "b": 1}


def run(*command):
    return subprocess.run(command, capture_output=True, text=True, check=True).stdout


def frame_sizes(path):
    """The declared size for the symbol of each async function, and the symbol at each address."""
    symbols = [(int(a, 16), name) for a, _, name in
               (line.split(None, 2) for line in run("nm", "-n", path).splitlines() if re.match(r"[0-9a-f]{16} ", line))]
    segments = [(int(m[1], 16), int(m[2], 16), int(m[3])) for m in re.finditer(
        r"segname __\w+\n\s+vmaddr (0x\w+)\n\s+vmsize (0x\w+)\n\s+fileoff (\d+)", run("otool", "-l", path))]
    with open(path, "rb") as file:
        data = file.read()
    names, sizes = dict(symbols), {}
    for address, name in symbols:
        if name.endswith("Tu"):
            start, offset = next((s, o) for s, size, o in segments if s <= address < s + size)
            _, size = struct.unpack_from("<iI", data, offset + address - start)  # relative address of the code, size
            sizes[name[:-2]] = size
    return sizes, names


def owner(symbol, sizes):
    """The async function a piece of code belongs to. What comes after each await has a suffix such as TY0_ or TQ1_."""
    symbol = re.sub(r"(T[YQ]\d*_)+$", "", symbol)
    return symbol if symbol in sizes else None


def width(instruction, register):
    if instruction.startswith(("ldrb", "strb", "ldrsb")):
        return 1
    if instruction.startswith(("ldrh", "strh", "ldrsh")):
        return 2
    if instruction == "ldrsw":
        return 4
    return WIDTH[register[0]] * (2 if instruction.startswith(("ldp", "stp")) else 1)


def reached(path, sizes, names):
    """The last byte of its frame that each function touches, with the instruction."""
    result, function, frame = {}, None, set()
    code = subprocess.Popen(["objdump", "-d", "--no-show-raw-insn", path], stdout=subprocess.PIPE, text=True)
    for line in code.stdout:
        if start := re.match(r"([0-9a-f]+) <(.*)>:", line):
            function = owner(start[2], sizes) or owner(names.get(int(start[1], 16), ""), sizes)
            frame = {"x22"}  # the registers that hold the frame now
            continue
        parts = [part.strip() for part in line.split("\t")]
        if not function or len(parts) < 3:
            continue
        instruction, operands = parts[-2:]
        if instruction.startswith(("ld", "st")):
            for register, offset in ACCESS.findall(operands):
                end = int(offset, 0) + width(instruction, operands)
                if register in frame and end > result.get(function, (0, ""))[0]:
                    result[function] = (end, f"{instruction} {operands}")
        if copy := re.fullmatch(r"(x\d+), (x\d+)", operands) if instruction == "mov" else None:
            (frame.add if copy[2] in frame else frame.discard)(copy[1])
        elif instruction in ("bl", "blr"):
            frame -= {f"x{i}" for i in range(19)}  # a call does not keep these
        elif not instruction.startswith(("st", "b", "cb", "tb", "cmp", "ret")):
            written = re.findall(r"x\d+", operands.split("[")[0])[:2 if instruction.startswith("ldp") else 1]
            frame -= set(written)
    if code.wait():
        raise subprocess.CalledProcessError(code.returncode, ["objdump"])
    return result


def main(paths):
    if not paths:
        print(__doc__)
        return 2
    status = 0
    for path in paths:
        try:
            sizes, names = frame_sizes(path)
            ends = reached(path, sizes, names)
        except subprocess.CalledProcessError as error:
            print(f"{path}: {error.cmd[0]} cannot read it")
            status = 2
            continue
        short = {name: end for name, end in ends.items() if end[0] > sizes[name]}
        print(f"{path}: {len(sizes)} async functions, {len(ends)} measured, {len(short)} past their frame")
        for name, (end, access) in short.items():
            readable = run("xcrun", "swift-demangle", "-simplified", "-compact", name).strip()
            print(f"  {readable}: has {sizes[name]} bytes and reaches {end} ({access})")
        status = max(status, 2 if not ends else 1 if short else 0)
    return status


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

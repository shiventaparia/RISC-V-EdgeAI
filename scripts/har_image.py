"""Emit a self-contained DOT4 program and data for a 24 -> 16 -> 6 MLP."""
from pathlib import Path
from random import Random
import argparse

ROOT = Path(__file__).resolve().parents[1]
# Byte addresses. Input and hidden activations are signed bytes.
INPUT, HIDDEN, SCORES, PREDICTION, MODEL = 0, 24, 40, 64, 68
WIDTHS = (24, 16, 6)
SHIFT = 7
TEST_BASE = 640
TEST_COUNT = 12
TEST_STRIDE = 68  # 24 input bytes, 16 hidden bytes, 6 logits and a class word


def program(*, reuse=False, selftest=False):
    if selftest and not reuse:
        raise ValueError("Self-test uses the register-reuse firmware")
    code, labels, fixups = [], {}, []

    def addi(rd, rs, num):
        assert -2048 <= num <= 2047
        code.append((num & 4095) << 20 | rs << 15 | rd << 7 | 0x13)

    def lw(rd, base, offset):
        code.append(offset << 20 | base << 15 | 2 << 12 | rd << 7 | 3)

    def dot(rd, a, b):
        code.append(b << 20 | a << 15 | rd << 7 | 0x0b)

    def accumulate(rs):
        code.append(rs << 20 | 4 << 15 | 4 << 7 | 0x33)

    def store(rs, base, width):
        code.append(rs << 20 | base << 15 | width << 12 | 0x23)

    def branch(fn, a, b, target):
        fixups.append((len(code), target))
        code.append(b << 20 | a << 15 | fn << 12 | 0x63)

    def dense(name, inputs, outputs, end, size, hidden):
        # x1 advances through [bias, packed weights...] for each neuron.
        # x8 advances through the output buffer. x4 is the signed accumulator.
        addi(8, 0, outputs)
        addi(9, 0, end)
        words = range(size // 4)
        if reuse:
            # One immutable vector per layer. Reload x14..x19 only after the
            # previous layer has stored all its hidden activations.
            assert len(words) <= 6
            for k in words:
                lw(14+k, 2 if selftest and hidden else 0, inputs + 4*k)
        labels[name] = len(code)
        lw(4, 1, 0)
        if reuse:
            # Each weight and DOT4 result has its own register. Interleave
            # independent reductions to avoid consecutive writes to x4.
            for k in words:
                lw(20+k, 1, 4 + 4*k)
            for k in words:
                dot(26+k, 14+k, 20+k)
                if k:
                    accumulate(26+k-1)
            addi(1, 1, size + 4)
            accumulate(26+len(words)-1)
        else:
            for offset in range(0, size, 4):
                lw(5, 0, inputs + offset)
                lw(6, 1, 4 + offset)
                dot(7, 5, 6)
                accumulate(7)
            addi(1, 1, size + 4)
        if hidden:
            code.append((0x400 + SHIFT) << 20 | 4 << 15 | 5 << 12 | 4 << 7 | 0x13)
            branch(5, 4, 0, "nonnegative")
            addi(4, 0, 0)
            labels["nonnegative"] = len(code)
            branch(5, 3, 4, "clipped")
            addi(4, 0, 127)
            labels["clipped"] = len(code)
            store(4, 8, 0)  # sb
            addi(8, 8, 1)
        else:
            store(4, 8, 2)  # sw
            branch(5, 10, 4, "skip")  # first maximum wins
            addi(10, 4, 0)
            addi(11, 12, 0)
            labels["skip"] = len(code)
            addi(12, 12, 1)
            addi(8, 8, 4)
        branch(1, 8, 9, name)

    if selftest:
        # x2 walks the packed test records. x13 is the exclusive end.
        addi(2, 0, TEST_BASE)
        addi(13, 0, TEST_BASE + TEST_COUNT*TEST_STRIDE)
        labels["window"] = len(code)
    addi(1, 0, MODEL)
    addi(3, 0, 127)
    dense("hidden", INPUT, HIDDEN, SCORES, WIDTHS[0], True)
    code.append(0x80000537)  # lui x10,0x80000
    addi(11, 0, 0)
    addi(12, 0, 0)
    dense("scores", HIDDEN, SCORES, PREDICTION, WIDTHS[1], False)
    store(11, 8, 2)
    if selftest:
        # Compare hidden activations, logits and prediction to the reference.
        addi(5, 0, HIDDEN)
        addi(6, 2, HIDDEN)
        addi(7, 0, MODEL)
        labels["check"] = len(code)
        lw(14, 5, 0)
        lw(15, 6, 0)
        branch(1, 14, 15, "failure")
        addi(5, 5, 4)
        addi(6, 6, 4)
        branch(1, 5, 7, "check")
        addi(2, 2, TEST_STRIDE)
        branch(1, 2, 13, "window")
        addi(11, 0, 6)  # distinct from all six classes
        store(11, 8, 2)
    code.append(0x00100073)
    if selftest:
        labels["failure"] = len(code)
        code.append(0x00000073)  # ECALL raises fault and displays 1111
    for index, target in fixups:
        delta = (labels[target] - index) * 4
        assert -4096 <= delta < 4096
        code[index] |= ((delta >> 12 & 1) << 31 | (delta >> 5 & 63) << 25 |
                        (delta >> 1 & 15) << 8 | (delta >> 11 & 1) << 7)
    return code


def packed(values):
    assert len(values) % 4 == 0 and all(-128 <= v <= 127 for v in values)
    return [int.from_bytes(bytes(v & 255 for v in values[i:i+4]), "little")
            for i in range(0, len(values), 4)]


def reference(x, layers):
    def affine(row):
        bias, weights = row
        assert len(weights) == len(x)
        y = bias + sum(a*b for a, b in zip(x, weights))
        if not -(1 << 31) <= y < (1 << 31):
            raise OverflowError("INT32 accumulation overflow")
        return y

    x = [max(0, min(127, affine(row) >> SHIFT)) for row in layers[0]]
    scores = [affine(row) for row in layers[1]]
    return x, scores, scores.index(max(scores))


def program_words(*, reuse=False, selftest=False):
    code = program(reuse=reuse, selftest=selftest)
    if len(code) > 128:
        raise ValueError("Instruction image exceeds board ROM")
    return code + [0x00100073] * (128 - len(code))


def write_image(directory, layers, vectors):
    directory.mkdir(parents=True, exist_ok=True)
    code = program()
    model = []
    for layer in layers:
        for bias, weights in layer:
            model.extend([bias, *packed(weights)])
    assert len(code) <= 128 and len(model) + MODEL // 4 <= 256

    def hexfile(name, words):
        (directory / name).write_text("".join(f"{v & 0xffffffff:08x}\n" for v in words),
                                     encoding="ascii")

    hexfile("program.hex", program_words())
    data = packed(vectors[0]) + [0] * ((MODEL-HIDDEN)//4) + model
    hexfile("data.hex", data + [0] * (256 - len(data)))
    tests = []
    for x in vectors:
        hidden, scores, pred = reference(x, layers)
        tests.extend([*packed(x), *packed(hidden), *scores, pred])
    hexfile("tests.hex", tests)
    print(f"Generated {len(code)} instructions, {len(data)*4} data bytes, {len(vectors)} vectors")


def fixture():
    rng = Random(6050)
    layers = [[(rng.randint(-2000, 2000), [rng.randrange(-128, 128) for _ in range(n)])
               for _ in range(m)] for n, m in zip(WIDTHS, WIDTHS[1:])]
    vectors = [[v]*24 for v in (0, -128, 127)]
    vectors += [[rng.randrange(-128, 128) for _ in range(24)] for _ in range(9)]
    return layers, vectors


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", type=Path, default=ROOT / "build/fixture")
    write_image(parser.parse_args().out, *fixture())

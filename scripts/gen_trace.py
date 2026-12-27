"""Emit instruction, expected next PC, register write, destination and value."""
from random import Random
from pathlib import Path

rng = Random(20261227)
mask = 0xffffffff
regs = [0] * 32
rows = []
pc = 0


def signed(x):
    return (x ^ 0x80000000) - 0x80000000


def emit(word, dest=0, value=0, target=None):
    global pc
    pc = ((pc + 4) if target is None else target) & mask
    if dest:
        regs[dest] = value & mask
    rows.append(f"{word:08x} {pc:08x} {int(bool(dest))} {dest:02x} {regs[dest]:08x}")


def branch(f, a, b, delta, take):
    bits = delta & 8191
    enc = ((bits >> 12) << 31 | ((bits >> 5) & 63) << 25 |
           b << 20 | a << 15 | f << 12 | ((bits >> 1) & 15) << 8 |
           ((bits >> 11) & 1) << 7 | 0x63)
    emit(enc, target=pc + (delta if take else 4))


for rd in range(1, 32):
    high = rng.randrange(1 << 20) << 12
    emit(high | rd << 7 | 0x37, rd, high)
emit(0xfff00013)  # discard write to x0

for i in range(2048):
    a, b, rd = (rng.randrange(32) for _ in range(3))
    x = regs[a]
    f = i % 8
    immediate = bool(i & 8)
    alt = bool(i & 16) and (f == 5 or (f == 0 and not immediate))
    if immediate:
        field = rng.randrange(32 if f in (1, 5) else 4096)
        y = (field if field < 2048 else field - 4096) & mask
    else:
        field, y = b, regs[b]
    sh = y % 32
    results = [x - y if alt else x + y, x << sh, int(signed(x) < signed(y)),
               int(x < y), x ^ y, (signed(x) if alt else x) >> sh, x | y, x & y]
    word = (int(alt) << 30 | field << 20 | a << 15 | f << 12 |
            rd << 7 | (0x13 if immediate else 0x33))
    emit(word, rd, results[f])
    if i % 16 == 0:
        u = rng.randrange(1 << 20) << 12
        emit(u | 31 << 7 | 0x17, 31, pc + u)
        x, y = regs[31], regs[0]
        for fn, cond in [(0, x == y), (1, x != y), (4, signed(x) < signed(y)),
                         (5, signed(x) >= signed(y)), (6, x < y), (7, x >= y)]:
            branch(fn, 31, 0, rng.choice([-4096, -4, 8, 4092]), cond)
            branch(fn, 0, 0, 8, fn in (0, 5, 7))
        emit(0x008000ef, 1, pc + 4, pc + 8)  # jal x1,+8
        emit(0xffd08167, 2, pc + 4, (regs[1] - 3) & ~1)  # jalr x2,-3(x1)
        emit(0x0ff0000f)  # fence

out = Path("build/trace.txt")
out.parent.mkdir(exist_ok=True)
out.write_text("\n".join(rows) + "\n", encoding="ascii")
print(f"Generated {len(rows)} steps")

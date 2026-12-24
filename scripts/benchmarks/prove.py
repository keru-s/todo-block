# /// script
# dependencies = ["z3-solver==5.5.0"]
# ///
"""Check arithmetic obligations of the Swift list algorithms with unbounded integers."""
from z3 import And, Bool, Bools, If, Implies, Ints, Not, Or, Solver, sat, unsat


def prove(name, assumptions, conclusion):
    solver = Solver()
    solver.add(assumptions)
    if solver.check() != sat:
        raise RuntimeError(f"{name}: invalid premises")
    solver.add(Not(conclusion))
    result = solver.check()
    if result != unsat:
        raise RuntimeError(f"{name}: {result} {solver.model()}")
    print("UNSAT", name)


# TodoInsertionOrder fallback: zero-based positions, before multiplying by 1000.
n, pos, length, i, j, k = Ints("n pos length i j k")
insert = And(n >= 0, pos >= 0, pos <= n, length >= 1, n + length < 2**42)


def old(index):
    return index + If(index < pos, 0, length)


prove("existing order", And(insert, 0 <= i, i < j, j < n),
      And(0 <= old(i), old(i) < old(j), old(j) < n + length))
prove("no overlap", And(insert, 0 <= i, i < n, 0 <= k, k < length),
      If(i < pos, old(i) < pos + k, pos + k < old(i)))
prove("no holes", And(insert, 0 <= k, k < n + length),
      If(And(pos <= k, k < pos + length), And(0 <= k - pos, k - pos < length),
         Or(And(k < n, old(k) == k), And(0 <= k - length, k - length < n, old(k - length) == k))))
prove("integer exactly representable", And(insert, 0 <= k, k < n + length),
      And(0 < (k + 1) * 1000, (k + 1) * 1000 < 2**53))

# Stable partition after completion. Counts before i, between i and j, and after j.
a, b, c, d, e, f = Ints("pendingLeft doneLeft pendingMiddle doneMiddle pendingRight doneRight")
done_i, done_j = Bools("done_i done_j")
parts = And(a >= 0, b >= 0, c >= 0, d >= 0, e >= 0, f >= 0)
size = a + b + c + d + e + f + 2
pending = a + c + e + If(done_i, 0, 1) + If(done_j, 0, 1)
ri = If(done_i, pending + b, a)
rj = If(done_j, pending + b + d + If(done_i, 1, 0), a + c + If(done_i, 0, 1))
prove("two ranks in bounds", parts, And(0 <= ri, ri < size, 0 <= rj, rj < size))
prove("partition is injective", parts, ri != rj)
prove("only completed before pending is reversed", parts, (ri > rj) == And(done_i, Not(done_j)))

# Reverse visibility scan. -1 represents an all-complete suffix.
level, suffix, limit = Ints("level suffix limit")
complete = Bool("complete")
legal = And(limit >= 0, 0 <= level, level <= limit, -1 <= suffix, suffix <= limit)
hidden = And(complete, suffix <= level)
state = If(hidden, suffix, level)
summary = If(Not(complete), level, If(suffix == -1, -1, If(level < suffix, level, suffix)))
prove("suffix remains in domain", legal, And(-1 <= state, state <= limit))
prove("first pending path minimum", legal, state == summary)
prove("zero depth always closed to siblings", legal, Implies(And(level == 0, complete, suffix == 0), hidden))

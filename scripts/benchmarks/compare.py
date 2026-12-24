"""Read pairs of selection.sh logs, keeping both first calls and every timed sample."""
import csv
import math
import statistics
import sys
from pathlib import Path

ACTIONS = ("click", "dragStart", "shift", "enter", "toggle")
EXPECTED = {(n, action) for n in (100, 1000, 10000) for action in ACTIONS}
EXPECTED.update((n, action) for n in (20, 100) for action in ("renderClick", "renderToggle", "windowClick", "windowToggle", "monthClick", "monthToggle"))


def load(path):
    first, samples = {}, {}
    for line in Path(path).read_text().splitlines():
        if not line.startswith(("FIRST_NS ", "SELECTION_NS ")):
            continue
        kind, count, action, raw = line.split()
        key = int(count), action
        record = first if kind == "FIRST_NS" else samples
        if key in record:
            raise ValueError(f"{path} 重复记录 {key}")
        record[key] = [int(value) for value in raw.split(",")]
    if first.keys() != EXPECTED or samples.keys() != EXPECTED:
        raise ValueError(f"{path} 操作或规模不完整")
    for key in EXPECTED:
        if len(first[key]) != 1 or len(samples[key]) != 31 or min(first[key] + samples[key]) < 1:
            raise ValueError(f"{path} 样本不完整 {key}")
    return first, samples


def load_interactions(path):
    expected = {(kind, action): 31 for kind in ("flat", "nested") for action in ("focus", "toggle")}
    expected.update({(n, action): 11 for n in ("100", "1000", "10000") for action in ("copy", "subtrees")})
    samples = {}
    for line in Path(path).read_text().splitlines():
        if not line.startswith("INTERACTION_NS "):
            continue
        _, kind, action, raw = line.split()
        key = kind, action
        values = [int(ns) for ns in raw.split(",")]
        if key in samples or len(values) != expected.get(key) or min(values) <= 0:
            raise ValueError(f"{path} 交互样本无效 {key}")
        samples[key] = values
    if samples.keys() != expected.keys():
        raise ValueError(f"{path} 缺少交互样本")
    return {key: [] for key in samples}, samples


def p95(values):
    return sorted(values)[math.ceil(len(values) * .95) - 1]


def main(paths):
    interactions = paths[:1] == ["--interactions"]
    if interactions:
        paths = paths[1:]
    if len(paths) < 2 or len(paths) % 2:
        sys.exit("uv run scripts/benchmarks/compare.py [--interactions] baseline.log current.log [baseline2.log current2.log ...]")
    output = csv.writer(sys.stdout, delimiter="\t", lineterminator="\n")
    prefix = ["轮次", "分组或行数", "操作"] if interactions else ["轮次", "总行数", "操作", "原首次ns", "现首次ns"]
    output.writerow([*prefix, "原中位ns", "现中位ns", "中位提速倍数", "原p95ns", "现p95ns", "原样本ns", "现样本ns"])
    read = load_interactions if interactions else load
    for run, (before, after) in enumerate(zip(paths[::2], paths[1::2]), 1):
        old_first, old = read(before)
        new_first, new = read(after)
        for key in old:
            a, b = statistics.median(old[key]), statistics.median(new[key])
            output.writerow([run, *key, *old_first[key], *new_first[key], a, b, round(a / b, 1),
                             p95(old[key]), p95(new[key]), ",".join(map(str, old[key])), ",".join(map(str, new[key]))])


if __name__ == "__main__":
    main(sys.argv[1:])

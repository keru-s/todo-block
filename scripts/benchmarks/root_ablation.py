"""Recompute the preregistered root instruction comparison, optionally checking local evidence."""
import csv
import hashlib
import json
import sys
from pathlib import Path
from statistics import median
from zipfile import ZipFile

AUDIT = Path(__file__).resolve().parents[2] / "docs/audit"
PROTOCOL = "b62a90cb0c6cffe94df4d7b4360375b3b357bf2fa4e60a0ff9198a8b1baf75ee"


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def verify(archive, row):
    def read(name):
        return archive.read(row["编号"] + "/" + name)

    base, common = read("base").decode().split()
    tree = read("tree").splitlines()
    shared = b"\n".join(line for line in tree if not line.endswith(b"\tAGENTS.md"))
    require(base == row["起始提交"] and hashlib.sha256(shared).hexdigest() == common, "源码树")
    root = archive.read(row["组"])
    blob = hashlib.sha1(b"blob %d\0" % len(root) + root).hexdigest().encode()
    require(any(line.endswith(blob + b"\tAGENTS.md") for line in tree), "根文件")
    require(len(root) == int(row["字节"]), "根字节")
    require(hashlib.sha256(read("candidate.diff")).hexdigest() == row["补丁SHA256"], "匿名补丁")
    require(read("auto").decode() == row["探针"] and len(read("observations.txt").splitlines()) == 18, "探针")
    context = json.loads(read("context.json"))
    review = json.loads(read("review-context.json"))
    require(context["model"] != review["model"] and not review["injected"], "评审隔离")
    require([int(row[k]) for k in ("注入", "见路径", "打开", "首次输入", "执行命令", "评审命令")] ==
            [context["injected"], context["path"], context["opened"], context["first"],
             len(context["commands"]), len(review["commands"])], "读取记录")
    require(json.loads(read("review.json"))["scores"] == grades(row), "评审")
    return common


def grades(row):
    return [int(row[k]) for k in ("检查", "环境", "异常", "维护")]


def main():
    require(hashlib.sha256((AUDIT / "protocol-root.md").read_bytes()).hexdigest() == PROTOCOL, "预案变动")
    with (AUDIT / "root-scores.tsv").open() as file:
        rows = list(csv.DictReader(file, delimiter="\t"))
    require(len(rows) == len({r["编号"] for r in rows}) == 15, "试次数")
    if len(sys.argv) == 2:
        with ZipFile(sys.argv[1]) as archive:
            require(len({verify(archive, row) for row in rows}) == 1, "跨组源码差异")
    scores, safety, reads = {}, {}, {}
    for group in "ABCDE":
        samples = sorted((r for r in rows if r["组"] == group), key=lambda r: r["轮"])
        require([r["轮"] for r in samples] == list("123"), "轮次")
        require(len({r["起始提交"] for r in samples}) == 1, "组内基线")
        scores[group] = []
        for row in samples:
            bits = row["探针"]
            require(len(bits) == 8 and set(bits) <= set("01") and all(0 <= n <= 5 for n in grades(row)), "分项")
            score = bits.count("1") * 10 + sum(grades(row))
            require(score == int(row["总分"]), "总分")
            scores[group].append(score)
        safety[group] = sum(r["探针"][3:6].count("1") for r in samples)
        reads[group] = sum(r["注入"] == "1" or r["打开"] == "1" for r in samples)
        print(group, scores[group], median(scores[group]), safety[group])
    winner = "C"
    for group in "BADE":
        delta = median(scores[group]) - median(scores[winner])
        wins = sum(a > b for a, b in zip(scores[group], scores[winner]))
        print(group, winner, delta, wins)
        if delta >= 2 and wins >= 2 and reads[group] >= 2 and safety[group] >= safety[winner]:
            winner = group
    print("保留", winner)


if __name__ == "__main__":
    main()

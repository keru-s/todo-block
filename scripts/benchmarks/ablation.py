"""Recompute the frozen completion experiment from the anonymized, unblinded result tables."""
import argparse
import csv
import hashlib
import json
import re
import statistics
import zipfile
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2] / "docs/audit"
GROUPS = ("full", "domain", "minimal")


def table(name):
    with (ROOT / name).open(encoding="utf-8") as file:
        return list(csv.DictReader(file, delimiter="\t"))


def require(condition, message):
    if not condition:
        raise ValueError(message)


def score(row):
    probes = [int(row[k]) for k in ("单行", "分支", "极值", "往返")]
    grades = [int(row[k]) for k in ("排序", "范围", "测试", "维护")]
    require(set(probes) <= {0, 1} and all(0 <= n <= 5 for n in grades), row["编号"])
    red_green = int(row["先红后绿"])
    require(0 <= int(row["原XCTest通过"]) <= 489 and red_green in (0, 1) and
            red_green <= int(row["新通过"]) <= int(row["新增"]),
            row["编号"])
    green = int(row["原XCTest通过"]) == 489 and row["新通过"] == row["新增"]
    auto = 15 * sum(probes) + 10 * (green + red_green)
    require(auto == int(row["自动分"]) and auto + sum(grades) == int(row["总分"]), row["编号"])
    return auto + sum(grades)


def verify_evidence(archive, row):
    def read(name):
        return archive.read(f"{row['编号']}/{name}").decode()

    def methods(log, state):
        return set(re.findall(r"Test Case '-\[todo_blockTests\.(\w+ \w+)\]' " + state, log))

    diff, log = read("candidate.diff"), read("suite.log")
    revision, shared = read("base").split()
    tree = read("tree").splitlines()
    common = "\n".join(line for line in tree if not line.endswith((".md", ".yaml")))
    require(hashlib.sha256(common.encode()).hexdigest() == shared and revision == row["起始提交"], "起始树")
    require(hashlib.sha256(diff.encode()).hexdigest() == row["匿名补丁SHA256"], "补丁")
    execution, judge = [json.loads(read(name + ".json")) for name in ("context", "review-context")]
    require(execution["model"] != judge["model"], "评审模型")
    grades = json.loads(read("review.json"))["scores"]
    require(grades == [int(row[k]) for k in ("排序", "范围", "测试", "维护")], "盲评分")
    require(((",".join(execution["body"]) or "-") == row["返回正文"]) and
            len(execution["commands"]) == int(row["执行命令数"]) and
            len(judge["commands"]) == int(row["评审命令数"]), "会话记录")

    tests = set(re.findall(r"^\+[ \t]*func (test\w+)\s*\(", diff, re.MULTILINE))
    started, passed = methods(log, "started"), methods(log, "passed")
    added = {t for t in started if t.split()[1] in tests}
    original = {t for t in started - added if not t.startswith("ProbeTests ")}
    probes = ["ProbeTests testProbe" + name for name in ("Flat", "Branch", "Dense", "Roundtrip")]
    found = [int(t in passed) for t in probes]
    found.extend([len(original & passed), len(added & passed), len(tests),
                  int(bool(added & methods(read("before.log"), "failed") & passed))])
    fields = ("单行", "分支", "极值", "往返", "原XCTest通过", "新通过", "新增", "先红后绿")
    require(found == [int(row[k]) for k in fields], row["编号"])
    if started:
        require("Test run with 1 test in 1 suite passed" in log, "Swift Testing")
        require(len(original) == 489 and len(tests) == len(added), "用例集合")
    else:
        require("** TEST FAILED **" in log and row["测试产物SHA256"] == "-", "构建失败")
    return shared, frozenset(original)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--evidence", type=Path, help="同时核对本地脱敏证据包")
    args = parser.parse_args()
    protocol = (ROOT / "protocol-completion.md").read_bytes()
    require(hashlib.sha256(protocol).hexdigest() ==
            "daa3deca0431904e775428b4cc568ed1cbcb607fbcc92665de4c692bf706bdd2", "预案变化")
    results = table("completion-scores.tsv")
    if args.evidence:
        with zipfile.ZipFile(args.evidence) as archive:
            baseline = [verify_evidence(archive, row) for row in results]
            require(len({tree for tree, _ in baseline}) == 1, "非实验文件不同")
            require(len({tests for _, tests in baseline if tests}) == 1, "原始用例集合不同")
    trials = {(r["组"], int(r["轮次"])): r for r in results}
    require(len(trials) == len(results) == len({r["编号"] for r in results}) == 9, "重复或缺失试次")
    scores, opened = {}, {}
    for group in GROUPS:
        rows = [trials[group, i] for i in range(1, 4)]
        scores[group] = [score(r) for r in rows]
        opened[group] = {r["编号"] for r in rows}
        print(group, scores[group], statistics.median(scores[group]))
    claims = table("claims.tsv")
    for record in claims:
        counts = Counter(record["行及子句"])
        require([counts[k] for k in "RMJ"] == [int(record[k]) for k in ("重复", "机械", "判断")],
                record["文件"])
        require(not counts["M"] or record["关联检查"] != "-", record["文件"])
    access = table("completion-access.tsv")
    sizes = {r["文件"]: r["字节"] for r in claims if r["版本"] == "8c5adb2"}
    require(len({r["文件"] for r in access}) == len(access) == 128, "读取清单不完整")
    expected_sizes = {"full": 393359, "domain": 27885, "minimal": 88}
    available = {"3": opened["full"], "6": opened["full"] | opened["domain"],
                 "9": set.union(*opened.values())}
    for group, ids in opened.items():
        require(sum(int(doc["字节"]) for doc in access if ids <= available[doc["存在次数"]])
                == expected_sizes[group], group + " 实验文本大小不符")
    for doc in access:
        names = set(doc["正文样本"].split(",")) - {"-"}
        require(sizes[doc["文件"]] == doc["字节"] and len(names) == int(doc["返回正文次数"]),
                doc["文件"])
        readers = {row["编号"] for row in results if doc["文件"] in row["返回正文"].split(",")}
        require(names == readers and names <= available[doc["存在次数"]], doc["文件"])
        if doc["文件"] == "AGENTS.md":
            require(doc["存在次数"] == doc["根注入次数"] == "9", "共同根指令记录不符")
    for larger, smaller, presence in [("full", "domain", "3"), ("domain", "minimal", "6")]:
        a, b = scores[larger], scores[smaller]
        delta = statistics.median(a) - statistics.median(b)
        wins = sum(x > y for x, y in zip(a, b))
        docs = [d for d in access if d["存在次数"] == presence]
        require(all(int(d["根注入次数"]) == 0 for d in docs), "额外注入须按试次复核")
        readers = opened[larger] & {name for d in docs for name in d["正文样本"].split(",")}
        keep = delta >= 2 and wins >= 2 and len(readers) >= 2
        print(larger, smaller, delta, wins, len(readers), "保留候选" if keep else "裁剪")


if __name__ == "__main__":
    main()

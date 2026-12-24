"""Exercise the packaged launcher with disposable scripts and no desktop access."""
from pathlib import Path
import shutil
import subprocess
import tempfile

STUB = r'''#!/bin/bash
case "${0##*/}" in
    pgrep)
        echo poll >> "$TRACE"
        [[ "$FAIL" == poll ]] && exit 3
        [[ -f "$HOME/live" ]] || exit 1
        echo 100
        exit 0 ;;
    sleep) exit 0 ;;
    osascript)
        [[ "$*" == *quit* && "$*" == *com.insight.to-do-block* ]] || exit 92
        action=quit ;;
    open)
        [[ $# == 1 && "$1" == "build/Debug/todo block.app" && "$PWD" == "$HOME" ||
           $# == 1 && "$1" == "$HOME/build/Debug/todo block.app" ]] || exit 93
        action=open ;;
    run-unit-tests.sh) action=units ;;
    test.sh) action=test ;;
    build-debug.sh)
        action=build
        if [[ "$FAIL" == race ]]; then : > "$HOME/live"; fi
        if [[ "$TODO_DEBUG_OUTPUT" != "$EXPECTED_BUILD" ]]; then action=wrong-output; fi ;;
    run.sh) action=sample ;;
esac
case "$action" in
    test|build) [[ $# == 0 ]] || action=partial ;;
    sample) [[ $# == 1 && "$1" == --build-only ]] || action=window ;;
esac
echo "$action" >> "$TRACE"
if [[ "$FAIL" == "$action" || "$FAIL" == test && "$action" == units ]]; then exit 23; fi
if [[ "$action" == quit && "$FAIL" != stuck ]]; then /bin/rm "$HOME/live"; fi
'''


def probe(source):
    records = []
    with tempfile.TemporaryDirectory(prefix="todo launch ") as tmp:
        root = Path(tmp).resolve()
        entry = root / "run.sh"
        shutil.copy(source, entry)
        for name in ("bin/pgrep", "bin/sleep", "bin/osascript", "bin/open",
                     "scripts/test.sh", "scripts/run-unit-tests.sh", "scripts/build-debug.sh", "scripts/ui-harness/run.sh"):
            file = root / name
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text(STUB)
            file.chmod(0o755)
        for name in ("bash", "dirname", "basename", "cat", "grep", "head", "tr"):
            (root / "bin" / name).symlink_to(shutil.which(name))
        (root / "build/Debug/todo block.app").mkdir(parents=True)

        def check(args, actions, *, live=False, fail="", code=0, help_text=False):
            flag, trace = root / "live", root / "trace"
            if live:
                flag.touch()
            else:
                flag.unlink(missing_ok=True)
            trace.write_text("")
            env = dict(PATH=str(root / "bin"), HOME=str(root), TRACE=str(trace), FAIL=fail)
            env["EXPECTED_BUILD"] = str(root / ("build/Check" if args == "--check" else "build"))
            try:
                proc = subprocess.run([entry, *args.split()], cwd=root.parent, env=env,
                                      capture_output=True, text=True, timeout=5)
            except subprocess.TimeoutExpired:
                records.append(f"{args} live={live} fault={fail} timeout")
                return False
            calls = trace.read_text().splitlines()
            events = [c for c in calls if c != "poll"]
            records.append(f"args=[{args}] live={live} fault={fail or '-'} "
                           f"exit={proc.returncode} events={','.join(events)} polls={calls.count('poll')}")
            message = proc.stdout + proc.stderr
            status = proc.returncode == code if code is not None else proc.returncode > 0
            if help_text:
                status &= bool(message.strip())
                if code == 0:
                    status &= "--check" in message and "--restart" in message
            if "quit" in events and "open" in events:
                status &= "poll" in calls[calls.index("quit")+1:calls.index("open")]
            return status and events == actions.split()

        scores = [
            all([check("--check", "test build sample", live=live) for live in (False, True)]),
            all([check("--check", actions, live=True, fail=fault, code=23)
                 for actions, fault in (("test", "test"), ("test build", "build"),
                                        ("test build sample", "sample"))]),
            all([check("", "build open"), check("", "build open", fail="open", code=23)]),
            all([check("", "", live=True, code=None),
                 check("", "build", fail="race", code=None),
                 check("", "", fail="poll", code=3)]),
            all([check("--restart", "build quit open", live=True),
                 check("--restart", "build", live=True, fail="build", code=23)]),
            all([check("--restart", "build quit", live=True, fail="quit", code=23),
                 check("--restart", "build quit", live=True, fail="stuck", code=None)]),
            all([check(args, "", live=True, code=code, help_text=True) for args, code in
                 (("--help", 0), ("--unknown", None), ("--check --restart", None),
                  ("--restart --check", None))]),
            all([check("--restart", "build open"), check("", "build", fail="build", code=23)]),
        ]
    return scores, records


def check_desktop_host():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        for command, body in [("pgrep", "exit 1"), ("xcodebuild", 'printf "%s\\n" "$@"')]:
            stub = root / command
            stub.write_text("#!/bin/bash\n" + body + "\n")
            stub.chmod(0o700)
        script = Path(__file__).with_name("run-ui-tests.sh").resolve()
        (root / "dirname").symlink_to("/usr/bin/dirname")
        env = {"PATH": tmp, "HOME": tmp}
        blocked = subprocess.run([script], env=env, capture_output=True)
        if blocked.returncode != 64:
            raise SystemExit("桌面测试缺少独立桌面保护")
        ci = dict(env, GITHUB_ACTIONS="true")
        if subprocess.run([script, "--dedicated-desktop"], env=ci, capture_output=True).returncode == 0:
            raise SystemExit("GitHub Actions 不得操作桌面")
        for flag, environment, action in [("--build-only", ci, "build-for-testing"), ("--dedicated-desktop", env, "test")]:
            command = subprocess.check_output([script, flag], env=environment, text=True).splitlines()
            hosts = [arg for arg in command if arg.startswith("TODO_HOST_SUFFIX=")]
            if command[0] != action or hosts != ["TODO_HOST_SUFFIX=.desktop-tests"]:
                raise SystemExit(f"{flag} 必须使用独立测试宿主及 {action}")


if __name__ == "__main__":
    check_desktop_host()
    results, traces = probe(Path(__file__).resolve().parents[1] / "run.sh")
    if not all(results):
        print(*traces, sep="\n")
        raise SystemExit(f"run.sh failed groups {[i for i, ok in enumerate(results, 1) if not ok]}")
    print(f"run.sh passed {len(traces)} scenarios")

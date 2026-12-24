"""真实 Carbon 注册测试；使用 7/8/9，测试文件留在指定工作目录。"""
import json
import pathlib
import subprocess
import sys
import tempfile
import time

executable = pathlib.Path(sys.argv[1]).resolve()
root = pathlib.Path(tempfile.mkdtemp(prefix="registration-", dir=sys.argv[2]))
processes = []
streams = []
results = []


def config(digits, bundle="com.apple.finder"):
    return {"version": 1, "hudDelayMilliseconds": 180,
            "bindings": [{"digit": digit, "bundleID": bundle} for digit in digits]}


def write(path, value):
    path.write_text(json.dumps(value))


def wait_until(predicate, description):
    deadline = time.monotonic() + 12
    while time.monotonic() < deadline:
        if predicate():
            return
        time.sleep(0.1)
    raise AssertionError(description)


def start(name, digits):
    path = root / (name + ".json")
    write(path, config(digits))
    log = root / (name + ".log")
    stream = log.open("w")
    streams.append(stream)
    process = subprocess.Popen([str(executable), "--config", str(path)], stdout=stream, stderr=stream)
    processes.append(process)
    wait_until(lambda: "已载入配置" in log.read_text(), "应用启动/注册失败：" + log.read_text())
    return path, log


def probe(digit, expected_free):
    path = root / "probe.json"
    write(path, config([digit]))
    result = subprocess.run([str(executable), "--check", "--config", str(path)], capture_output=True, text=True, timeout=15)
    assert (result.returncode == 0) == expected_free, (digit, result.stdout, result.stderr)


try:
    main, log = start("main", [8])
    probe(8, False)
    blocker, _ = start("blocker", [9])
    # 先注册 7，随后遇到 9 冲突；应回滚 7 并保留原来的 8。
    write(main, config([7, 9]))
    wait_until(lambda: "⌥9 注册失败" in log.read_text(), "未报告热键冲突")
    probe(8, False)
    probe(7, True)
    results.append("新增热键部分失败：释放新增注册，保留旧注册")

    main.write_text("{")
    wait_until(lambda: "JSON 配置无法解析" in log.read_text(), "未报告 JSON 错误")
    probe(8, False)
    results.append("无效 JSON 不破坏旧配置")

    partial = config([8])
    partial["bindings"].append({"digit": 7, "bundleID": "invalid.opthop.uninstalled"})
    write(main, partial)
    wait_until(lambda: log.read_text().count("已载入配置") == 2, "失效项阻断了有效配置")
    probe(8, False)
    probe(7, True)
    results.append("失效目标单独跳过，有效项保持工作且未占用失效项快捷键")

    temporary = root / "replacement.json"
    write(temporary, config([7]))
    temporary.replace(main)
    wait_until(lambda: log.read_text().count("已载入配置") == 3, "原子替换配置未自动加载")
    probe(7, False)
    probe(8, True)
    results.append("原子保存后自动重载，新增键生效且旧键释放")
finally:
    for process in processes:
        process.terminate()
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
    for stream in streams:
        stream.close()

probe(7, True)
probe(9, True)
results.append("测试进程结束后热键可重新注册")
report = {"passed": results, "evidence_directory": str(root)}
(root / "result.json").write_text(json.dumps(report, ensure_ascii=False, indent=2))
print(json.dumps(report, ensure_ascii=False, indent=2))

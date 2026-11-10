#!/usr/bin/env python3
"""按优先级列出可用的模拟器 udid，一行一个。

Xcode 会为同一个设备名列出多个条目，其中一些指向没装好或没挂载的运行时，
拿它们启动会直接报错。这里只负责排序，实际能不能启动由调用方逐个尝试。
"""
import json
import subprocess
import sys


def load(args):
    return json.loads(subprocess.check_output(["xcrun", "simctl", "list", *args, "-j"]))


def main():
    name = ""
    if "--name" in sys.argv:
        name = sys.argv[sys.argv.index("--name") + 1]

    runtimes = load(["runtimes"])["runtimes"]
    version = {r["identifier"]: r.get("version", "0") for r in runtimes}
    devices = load(["devices"])["devices"]

    entries = []
    for runtime, items in devices.items():
        for device in items:
            if not device.get("isAvailable"):
                continue
            if name and name not in device.get("name", ""):
                continue
            entries.append(
                (
                    device.get("state") == "Booted",
                    version.get(runtime, "0"),
                    device.get("name") == name,
                    device["udid"],
                )
            )

    # 已开机的排最前；其余按运行时版本从新到旧，同名优先。
    def sort_key(entry):
        booted, ver, exact, _ = entry
        parts = [int(p) for p in ver.split(".") if p.isdigit()]
        return (not booted, [(-p) for p in parts], not exact)

    for entry in sorted(entries, key=sort_key):
        print(entry[3])


if __name__ == "__main__":
    main()

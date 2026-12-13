#!/usr/bin/env python3
"""Print the UDID of an available iPad simulator, creating one only if none exists."""

import json
import subprocess
import sys


def simctl_json(*args):
    output = subprocess.check_output(["xcrun", "simctl", *args], text=True)
    return json.loads(output)


def version_key(version):
    return tuple(int(part) for part in version.split("."))


def available_ipad_devices():
    devices_data = simctl_json("list", "devices", "available", "-j")
    runtimes_data = simctl_json("list", "runtimes", "-j")
    runtimes = {
        runtime["identifier"]: runtime
        for runtime in runtimes_data.get("runtimes", [])
        if runtime.get("isAvailable") and "SimRuntime.iOS-" in runtime.get("identifier", "")
    }

    candidates = []
    for runtime_identifier, devices in devices_data.get("devices", {}).items():
        runtime = runtimes.get(runtime_identifier)
        if runtime is None:
            continue
        for device in devices:
            if device.get("isAvailable") and "iPad" in device.get("name", ""):
                candidates.append((
                    version_key(runtime.get("version", "0")),
                    device["name"],
                    device["udid"],
                ))
    return candidates


def create_ipad_device():
    runtimes_data = simctl_json("list", "runtimes", "-j")
    runtimes = [
        runtime
        for runtime in runtimes_data.get("runtimes", [])
        if runtime.get("isAvailable") and "SimRuntime.iOS-" in runtime.get("identifier", "")
    ]
    runtimes.sort(key=lambda runtime: version_key(runtime.get("version", "0")), reverse=True)

    for runtime in runtimes:
        device_types = [
            device_type
            for device_type in runtime.get("supportedDeviceTypes", [])
            if device_type.get("productFamily") == "iPad" or "iPad" in device_type.get("name", "")
        ]
        if not device_types:
            continue
        device_types.sort(key=lambda device_type: device_type.get("name", ""), reverse=True)
        device_type = device_types[0]
        return subprocess.check_output(
            [
                "xcrun",
                "simctl",
                "create",
                "HOMEos iPad",
                device_type["identifier"],
                runtime["identifier"],
            ],
            text=True,
        ).strip()
    return None


def main():
    candidates = available_ipad_devices()
    if candidates:
        candidates.sort()
        print(candidates[-1][2])
        return 0

    created = create_ipad_device()
    if created:
        print(created)
        return 0

    print("error: no available iPad simulator or iPad-capable iOS runtime found", file=sys.stderr)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())

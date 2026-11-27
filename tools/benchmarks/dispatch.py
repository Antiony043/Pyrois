"""Measure sequential, fresh loopback connections against an isolated test server."""

import argparse
import http.client
import json
import math
import statistics
import time


def measure(port, version):
    path = f"/query_dispatch?version={version}&language=2&channel_id=1&sub_channel_id=1&platform=3"
    samples = []
    sizes = set()
    for i in range(330):
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
        try:
            start = time.perf_counter_ns()
            conn.request("GET", path, headers={"Connection": "close"})
            response = conn.getresponse()
            body = response.read()
            elapsed = (time.perf_counter_ns() - start) / 1000
        finally:
            conn.close()
        if response.status != 200:
            raise ValueError(f"port {port}, sample {i}: HTTP {response.status}")
        try:
            result = json.loads(body)
        except ValueError as error:
            raise ValueError(f"port {port}, sample {i}: invalid JSON in {len(body)} bytes") from error
        if result.get("retcode") != 0 or not result.get("region_list"):
            raise ValueError(f"port {port}, sample {i}: unsuccessful region list")
        if i >= 30:
            samples.append(elapsed)
            sizes.add(len(body))
    if len(sizes) != 1:
        raise ValueError("region list size changed during the run")
    return samples, sizes.pop()


def summarize(samples):
    ordered = sorted(samples)
    return statistics.median(ordered), ordered[math.ceil(len(ordered) * 0.95) - 1]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("port", type=int)
    parser.add_argument("version")
    options = parser.parse_args()
    timings, size = measure(options.port, options.version)
    median, p95 = summarize(timings)
    print(f"{len(timings)} samples, {size} bytes, median {median:.1f} us, p95 {p95:.1f} us")

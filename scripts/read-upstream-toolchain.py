#!/usr/bin/env python3
"""Read pinned toolchain versions and CA bundle metadata from upstream FlClash build.yaml."""

from __future__ import annotations

import argparse
import json
import pathlib
import re
import sys


def extract_first(text: str, pattern: str, label: str, required: bool = True, default: str = "") -> str:
    match = re.search(pattern, text, re.MULTILINE)
    if not match:
        if required:
            raise SystemExit(f"ERROR: Could not find {label} in upstream build.yaml")
        return default
    return match.group(1).strip().strip("'\"")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--upstream-dir", required=True, type=pathlib.Path)
    parser.add_argument("--github-output", type=pathlib.Path, help="Append key=value outputs to this file")
    parser.add_argument("--json", action="store_true", help="Print parsed metadata as JSON")
    args = parser.parse_args()

    build_yaml = args.upstream_dir / ".github" / "workflows" / "build.yaml"
    if not build_yaml.is_file():
        raise SystemExit(f"ERROR: Missing {build_yaml}")

    text = build_yaml.read_text(encoding="utf-8")

    data = {
        "flutter_version": extract_first(text, r"^\s*FLUTTER_VERSION:\s*([^\s#]+)", "FLUTTER_VERSION"),
        "go_version": extract_first(text, r"^\s*GO_VERSION:\s*([^\s#]+)", "GO_VERSION"),
        "ndk_version": extract_first(text, r"^\s*NDK_VERSION:\s*([^\s#]+)", "NDK_VERSION"),
        "ca_bundle": extract_first(text, r"^\s*CA_BUNDLE:\s*([^\s#]+)", "CA_BUNDLE"),
        "ca_bundle_sha256": extract_first(text, r"^\s*CA_BUNDLE_SHA256:\s*([^\s#]+)", "CA_BUNDLE_SHA256"),
        "ca_bundle_path": extract_first(
            text,
            r"^\s*bundle=([^\s]+)",
            "CA bundle target path",
            required=False,
            default="concord/assets/ca-certificates.crt",
        ),
        "go_cache_path": extract_first(
            text,
            r"^\s*cache-dependency-path:\s*([^\s#]+)",
            "Go cache-dependency-path",
            required=False,
            default="concord/crates/tsnet/go/go.sum",
        ),
    }

    if args.github_output:
        with args.github_output.open("a", encoding="utf-8") as fh:
            for key, value in data.items():
                fh.write(f"{key}={value}\n")

    if args.json or not args.github_output:
        print(json.dumps(data, indent=2))
    else:
        for key, value in data.items():
            print(f"{key}={value}")

    return 0


if __name__ == "__main__":
    sys.exit(main())

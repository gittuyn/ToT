#!/usr/bin/env python3
"""Apply ToT branding overlay, applicationId, and release version onto a clean FlClash checkout."""

from __future__ import annotations

import argparse
import datetime
import pathlib
import re
import shutil
import sys


def copy_overlay(overlay_dir: pathlib.Path, upstream_dir: pathlib.Path) -> int:
    count = 0
    for src in sorted(overlay_dir.rglob("*")):
        if src.is_dir():
            continue
        rel = src.relative_to(overlay_dir)
        dst = upstream_dir / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)
        count += 1
    return count


def patch_application_id(upstream_dir: pathlib.Path, app_id: str) -> None:
    gradle_path = upstream_dir / "android" / "app" / "build.gradle.kts"
    if not gradle_path.is_file():
        raise SystemExit(f"ERROR: Missing {gradle_path}")

    content = gradle_path.read_text(encoding="utf-8")
    pattern = re.compile(r'(applicationId\s*=\s*")com\.follow\.clash(")')
    new_content, replacements = pattern.subn(rf'\g<1>{app_id}\g<2>', content)
    if replacements != 1:
        raise SystemExit(
            f"ERROR: Expected 1 applicationId replacement in {gradle_path}, got {replacements}"
        )
    gradle_path.write_text(new_content, encoding="utf-8")


def verify_strings_xml(upstream_dir: pathlib.Path, app_name: str) -> None:
    strings_path = upstream_dir / "android" / "common" / "src" / "main" / "res" / "values" / "strings.xml"
    if not strings_path.is_file():
        raise SystemExit(f"ERROR: Missing {strings_path}")
    text = strings_path.read_text(encoding="utf-8")
    expected = f'<string name="app_name">{app_name}</string>'
    if expected not in text:
        raise SystemExit(f"ERROR: {strings_path} does not contain {expected!r}")


def apply_tag_version(upstream_dir: pathlib.Path, tag: str) -> str:
    match = re.fullmatch(r"v([0-9]+\.[0-9]+\.[0-9]+)(?:-pre\.[0-9]+(?:\+[0-9]+)?)?", tag)
    if not match:
        raise SystemExit(f"ERROR: Unsupported upstream release tag format: {tag}")
    version_name = match.group(1)

    pubspec_path = upstream_dir / "pubspec.yaml"
    if not pubspec_path.is_file():
        raise SystemExit(f"ERROR: Missing {pubspec_path}")
    text = pubspec_path.read_text(encoding="utf-8")

    committed_match = re.search(r"^version:\s*[^\s+]+\+(\d+)\s*$", text, re.MULTILINE)
    committed_build = int(committed_match.group(1)) if committed_match else 0

    now_build = int(datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%d%H"))
    build_number = now_build if now_build > committed_build else committed_build + 1
    full_version = f"{version_name}+{build_number}"

    new_text, count = re.subn(
        r"^version:\s*.*$",
        f"version: {full_version}",
        text,
        count=1,
        flags=re.MULTILINE,
    )
    if count != 1:
        raise SystemExit(f"ERROR: Could not update version line in {pubspec_path}")

    pubspec_path.write_text(new_text, encoding="utf-8")
    return full_version


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--upstream-dir", required=True, type=pathlib.Path)
    parser.add_argument("--overlay-dir", required=True, type=pathlib.Path)
    parser.add_argument("--tag", required=True, help="Upstream release tag, e.g. v0.9.7")
    parser.add_argument("--app-id", default="io.github.gittuyn.tot")
    parser.add_argument("--app-name", default="ToT")
    args = parser.parse_args()

    copied = copy_overlay(args.overlay_dir, args.upstream_dir)
    patch_application_id(args.upstream_dir, args.app_id)
    verify_strings_xml(args.upstream_dir, args.app_name)
    version = apply_tag_version(args.upstream_dir, args.tag)

    print(f"Applied ToT branding: {copied} overlay files, appId={args.app_id}, version={version}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

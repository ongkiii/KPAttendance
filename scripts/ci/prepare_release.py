#!/usr/bin/env python3
"""Resolve semantic release version, build number, and CHANGELOG.md / release notes."""

from __future__ import annotations

import datetime as dt
import os
import re
import subprocess
import sys
from pathlib import Path


def run(cmd: list[str]) -> str:
    return subprocess.check_output(cmd, text=True).strip()


def parse_semver(raw: str) -> tuple[int, int, int]:
    cleaned = raw.strip().lstrip("vV")
    cleaned = cleaned.split("-")[0].split("+")[0]
    parts = [int(p) if p.isdigit() else 0 for p in cleaned.split(".")]
    while len(parts) < 3:
        parts.append(0)
    return (parts[0], parts[1], parts[2])


def format_semver(ver: tuple[int, int, int]) -> str:
    return f"{ver[0]}.{ver[1]}.{ver[2]}"


def extract_changelog_section(changelog_text: str, version: str) -> str | None:
    pattern = re.compile(
        rf"^##\s+\[v?{re.escape(version)}\][^\n]*\n(.*?)(?=^##\s+\[|\Z)",
        re.MULTILINE | re.DOTALL,
    )
    match = pattern.search(changelog_text)
    if not match:
        return None
    body = match.group(1).strip()
    return body or None


def collect_commits_since(tag: str | None) -> list[str]:
    rev_range = f"{tag}..HEAD" if tag else "HEAD"
    raw = run(["git", "log", rev_range, "--no-merges", "--format=%s (%h)"])
    lines = []
    for line in raw.splitlines():
        line = line.strip()
        if not line or line.startswith("chore(release):"):
            continue
        lines.append(line)
    return lines


def main() -> int:
    root = Path(os.environ.get("GITHUB_WORKSPACE", ".")).resolve()
    version_file = root / "VERSION"
    changelog_file = root / "CHANGELOG.md"
    build_dir = root / "build"
    build_dir.mkdir(parents=True, exist_ok=True)

    override = os.environ.get("INPUT_VERSION", "").strip().lstrip("vV")
    file_version_raw = version_file.read_text().strip() if version_file.exists() else "1.1.0"
    file_semver = parse_semver(file_version_raw)

    tags_raw = run(["git", "tag", "-l", "v*", "--sort=-v:refname"])
    tags = [t.strip() for t in tags_raw.splitlines() if t.strip()]
    latest_tag = tags[0] if tags else None
    latest_semver = parse_semver(latest_tag) if latest_tag else None

    if override:
        target_semver = parse_semver(override)
    elif latest_semver is None:
        target_semver = file_semver
    elif file_semver > latest_semver:
        target_semver = file_semver
    else:
        target_semver = (latest_semver[0], latest_semver[1], latest_semver[2] + 1)

    target_version = format_semver(target_semver)
    tag_name = f"v{target_version}"
    mac_zip_name = f"KPAttendance-{tag_name}-macOS.zip"
    ios_ipa_name = f"KPAttendance-{tag_name}-unsigned.ipa"
    android_apk_name = f"KPAttendance-{tag_name}.apk"
    windows_setup_name = f"KPAttendance-{tag_name}-Windows-Setup.exe"

    existing_changelog = changelog_file.read_text() if changelog_file.exists() else "# Changelog\n\n"
    section_body = extract_changelog_section(existing_changelog, target_version)

    needs_commit = False
    today_iso = dt.datetime.now(dt.timezone(dt.timedelta(hours=5, minutes=30))).strftime("%Y-%m-%d")

    if section_body is None:
        commits = collect_commits_since(latest_tag)
        if not commits:
            commits = ["Synchronized macOS, iOS, Android & Windows release build"]
        bullet_lines = "\n".join(f"- {c}" for c in commits)
        section_body = f"### Changes\n{bullet_lines}"
        new_entry = f"## [{tag_name}] - {today_iso}\n\n{section_body}\n"

        marker = re.search(r"^##\s+\[", existing_changelog, re.MULTILINE)
        if marker:
            updated_changelog = (
                existing_changelog[: marker.start()]
                + new_entry
                + "\n"
                + existing_changelog[marker.start() :]
            )
        else:
            updated_changelog = existing_changelog.rstrip() + "\n\n" + new_entry
        changelog_file.write_text(updated_changelog)
        needs_commit = True

    if not version_file.exists() or version_file.read_text().strip() != target_version:
        version_file.write_text(f"{target_version}\n")
        needs_commit = True

    commit_count = int(run(["git", "rev-list", "--count", "HEAD"]) or "1")
    build_number = str(commit_count + (1 if needs_commit else 0))

    project_yml = root / "project.yml"
    if project_yml.exists():
        yml_text = project_yml.read_text()
        updated_yml = re.sub(
            r'MARKETING_VERSION:\s*"[^"]+"',
            f'MARKETING_VERSION: "{target_version}"',
            yml_text,
        )
        updated_yml = re.sub(
            r'CURRENT_PROJECT_VERSION:\s*"[^"]+"',
            f'CURRENT_PROJECT_VERSION: "{build_number}"',
            updated_yml,
        )
        if updated_yml != yml_text:
            project_yml.write_text(updated_yml)
            needs_commit = True

    compare_note = (
        f"\n---\n**Full Diff:** [`{latest_tag}...{tag_name}`](https://github.com/"
        f"{os.environ.get('GITHUB_REPOSITORY', 'ongkiii/KPAttendance')}/compare/{latest_tag}...{tag_name})\n"
        if latest_tag and latest_tag != tag_name
        else ""
    )

    release_notes = (
        f"{section_body}\n\n"
        "### Downloads & Install\n"
        f"- **macOS (`{mac_zip_name}`):** Unzip and move `KP Attendance.app` into `/Applications/` "
        "(macOS 14+ Apple Silicon). If Gatekeeper warns on first launch, right-click → Open or run "
        "`xattr -dr com.apple.quarantine \"/Applications/KP Attendance.app\"`.\n"
        f"- **iOS (`{ios_ipa_name}`):** Sideload with **Feather** (iOS 17+), or subscribe once to the "
        "[Feather Repo JSON](https://raw.githubusercontent.com/ongkiii/KPAttendance/feather-repo/feather-source.json).\n"
        f"- **Android (`{android_apk_name}`):** Install directly on Android 8.0+ (includes home screen widget, live shift progress notification & ESPro backup).\n"
        f"- **Windows (`{windows_setup_name}`):** Run the Windows 10/11 (x64) installer (includes System Tray live timer, floating desktop widget, Edge WebView2 ESPro backup & DPAPI security).\n"
        f"{compare_note}"
    )

    (build_dir / "RELEASE_NOTES.md").write_text(release_notes)

    env_path = os.environ.get("GITHUB_ENV")
    if env_path:
        with open(env_path, "a", encoding="utf-8") as fh:
            fh.write(f"APP_VERSION={target_version}\n")
            fh.write(f"RELEASE_TAG={tag_name}\n")
            fh.write(f"BUILD_NUMBER={build_number}\n")
            fh.write(f"MACOS_ZIP_NAME={mac_zip_name}\n")
            fh.write(f"IOS_IPA_NAME={ios_ipa_name}\n")
            fh.write(f"ANDROID_APK_NAME={android_apk_name}\n")
            fh.write(f"WINDOWS_SETUP_NAME={windows_setup_name}\n")
            fh.write(f"NEEDS_CHANGELOG_COMMIT={'true' if needs_commit else 'false'}\n")

    out_path = os.environ.get("GITHUB_OUTPUT")
    if out_path:
        with open(out_path, "a", encoding="utf-8") as fh:
            fh.write(f"app_version={target_version}\n")
            fh.write(f"release_tag={tag_name}\n")
            fh.write(f"build_number={build_number}\n")
            fh.write(f"macos_zip_name={mac_zip_name}\n")
            fh.write(f"ios_ipa_name={ios_ipa_name}\n")
            fh.write(f"android_apk_name={android_apk_name}\n")
            fh.write(f"windows_setup_name={windows_setup_name}\n")
            fh.write(f"needs_changelog_commit={'true' if needs_commit else 'false'}\n")

    print(f"Resolved release: {tag_name} (build {build_number}), commit_needed={needs_commit}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

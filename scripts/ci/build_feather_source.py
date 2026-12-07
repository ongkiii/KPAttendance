#!/usr/bin/env python3
"""Generate AltStore / Feather compatible feather-source.json pointing at GitHub Releases."""

from __future__ import annotations

import datetime as dt
import json
import os
import subprocess
import sys
from pathlib import Path


def fetch_past_ipa_versions(repo: str, current_tag: str) -> list[dict]:
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if not token:
        return []
    try:
        raw = subprocess.check_output(
            ["gh", "api", f"repos/{repo}/releases?per_page=10"],
            text=True,
        )
        releases = json.loads(raw)
    except Exception:
        return []

    versions: list[dict] = []
    for rel in releases:
        tag = rel.get("tag_name", "")
        if not tag or tag == current_tag:
            continue
        ipa_asset = next(
            (a for a in rel.get("assets", []) if a.get("name", "").endswith(".ipa")),
            None,
        )
        if not ipa_asset:
            continue
        versions.append(
            {
                "version": tag.lstrip("vV"),
                "date": rel.get("published_at") or rel.get("created_at"),
                "size": ipa_asset.get("size", 0),
                "downloadURL": ipa_asset.get("browser_download_url"),
                "localizedDescription": (rel.get("body") or "")[:1500],
            }
        )
    return versions


def main() -> int:
    root = Path(os.environ.get("GITHUB_WORKSPACE", ".")).resolve()
    repo = os.environ.get("GITHUB_REPOSITORY", "ongkiii/KPAttendance")
    app_version = os.environ["APP_VERSION"]
    release_tag = os.environ["RELEASE_TAG"]
    ipa_name = os.environ.get("IOS_IPA_NAME") or f"KPAttendance-{release_tag}-unsigned.ipa"
    ipa_path = root / "build" / ipa_name
    notes_path = root / "build" / "RELEASE_NOTES.md"

    if not ipa_path.exists():
        print(f"Error: {ipa_path} not found", file=sys.stderr)
        return 1

    ipa_size = ipa_path.stat().st_size
    now_iso = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    notes_text = notes_path.read_text().strip() if notes_path.exists() else f"Release {release_tag}"
    download_url = f"https://github.com/{repo}/releases/download/{release_tag}/{ipa_name}"
    icon_url = f"https://raw.githubusercontent.com/{repo}/main/assets/icon.png"

    latest_version_entry = {
        "version": app_version,
        "date": now_iso,
        "size": ipa_size,
        "downloadURL": download_url,
        "localizedDescription": notes_text[:1500],
    }

    versions = [latest_version_entry] + fetch_past_ipa_versions(repo, release_tag)

    payload = {
        "name": "KP Attendance Releases",
        "identifier": "com.angkit.kpattendance.repo",
        "subtitle": "Official macOS & iOS Attendance Tracker Releases",
        "description": "Automated builds for KP Attendance (KnowledgePro attendance tracker, 85% pay-period calculator, Home/Lock widgets & Live Activity).",
        "iconURL": icon_url,
        "website": f"https://github.com/{repo}",
        "tintColor": "#1773EB",
        "apps": [
            {
                "name": "KP Attendance",
                "bundleIdentifier": "com.angkit.KPAttendance",
                "developerName": "ongkiii",
                "subtitle": "KnowledgePro Attendance + Live Activity",
                "localizedDescription": (
                    "Track daily punch-in/out times, 7h/4h minimum duration targets, Winter Timings (+1h), "
                    "and 85% monthly pay-period compliance (28th-27th) with Home/Lock widgets and Dynamic Island Live Activity."
                ),
                "iconURL": icon_url,
                "tintColor": "1773EB",
                "version": app_version,
                "versionDate": now_iso,
                "versionDescription": notes_text[:1500],
                "downloadURL": download_url,
                "size": ipa_size,
                "versions": versions,
            }
        ],
    }

    out_path = root / "build" / "feather-source.json"
    out_path.write_text(json.dumps(payload, indent=2) + "\n")
    print(f"Wrote {out_path} ({ipa_size} bytes IPA)")
    return 0


if __name__ == "__main__":
    sys.exit(main())

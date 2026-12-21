#!/usr/bin/env python3
"""
Zero-dependency Google Play Developer API v3 uploader for OzOTV Android (.aab).

Prerequisites (one-time setup):
1. Create the app in Google Play Console and upload the FIRST .aab manually once
   (initializes package `com.ozotv.android` and enrolls Play App Signing).
2. Create a Google Cloud Service Account with Android Publisher API enabled,
   download its JSON key to `~/.googleplay/play-service-account.json` (`chmod 600`),
   and invite that service account email in Play Console -> Users and permissions
   with Release Manager permissions on OzOTV.

Usage:
  python3 OzOTVAndroid/scripts/upload_play.py \
    --aab OzOTVAndroid/app/build/outputs/bundle/release/OzOTV-Android-v2.0.0-release.aab \
    --track internal \
    --status draft \
    --notes "OzOTV v2.0.0 release"
"""

import argparse
import base64
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

TOKEN_URL = "https://oauth2.googleapis.com/token"
SCOPE = "https://www.googleapis.com/auth/androidpublisher"
API_BASE = "https://androidpublisher.googleapis.com/androidpublisher/v3/applications"
UPLOAD_BASE = "https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications"


def b64u(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def get_access_token(sa_path: str) -> str:
    with open(sa_path, "r", encoding="utf-8") as f:
        sa = json.load(f)

    now = int(time.time())
    header = b64u(json.dumps({"alg": "RS256", "typ": "JWT"}, separators=(",", ":")).encode())
    claims = b64u(json.dumps({
        "iss": sa["client_email"],
        "scope": SCOPE,
        "aud": TOKEN_URL,
        "iat": now,
        "exp": now + 3600,
    }, separators=(",", ":")).encode())
    signing_input = f"{header}.{claims}".encode("ascii")

    with tempfile.NamedTemporaryFile("w", delete=False, suffix=".pem") as key_file:
        os.chmod(key_file.name, 0o600)
        key_file.write(sa["private_key"])
        key_path = key_file.name

    try:
        sig = subprocess.check_output(
            ["openssl", "dgst", "-sha256", "-sign", key_path],
            input=signing_input,
        )
    finally:
        os.unlink(key_path)

    assertion = f"{header}.{claims}.{b64u(sig)}"
    body = urllib.parse.urlencode({
        "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
        "assertion": assertion,
    }).encode("utf-8")
    req = urllib.request.Request(TOKEN_URL, data=body, method="POST")
    req.add_header("Content-Type", "application/x-www-form-urlencoded")
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.loads(resp.read().decode("utf-8"))["access_token"]


def api_request(token: str, method: str, url: str, body=None, content_type="application/json"):
    data = json.dumps(body).encode("utf-8") if isinstance(body, (dict, list)) else body
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Authorization", f"Bearer {token}")
    if content_type:
        req.add_header("Content-Type", content_type)
    try:
        with urllib.request.urlopen(req, timeout=300) as resp:
            raw = resp.read()
            return resp.status, json.loads(raw.decode("utf-8")) if raw else {}
    except urllib.error.HTTPError as e:
        err_body = e.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"HTTP {e.code} {method} {url}: {err_body}") from e


def main() -> int:
    parser = argparse.ArgumentParser(description="Upload signed .aab to Google Play Console")
    parser.add_argument("--aab", required=True, help="Path to signed .aab file")
    parser.add_argument("--package", default="com.ozotv.android", help="Android applicationId")
    parser.add_argument("--track", default="internal", choices=["internal", "alpha", "beta", "production"])
    parser.add_argument("--status", default="draft", choices=["draft", "completed", "inProgress"])
    parser.add_argument("--notes", default="", help="en-US release notes")
    parser.add_argument(
        "--key",
        default=os.path.expanduser("~/.googleplay/play-service-account.json"),
        help="Path to Google Play service account JSON key",
    )
    args = parser.parse_args()

    if not os.path.isfile(args.aab):
        print(f"ERROR: AAB not found: {args.aab}", file=sys.stderr)
        return 1
    if not os.path.isfile(args.key):
        print(f"ERROR: Service account key not found: {args.key}", file=sys.stderr)
        return 1

    print("Authenticating with Google Play Developer API...")
    token = get_access_token(args.key)

    print(f"Opening edit for {args.package}...")
    _, edit = api_request(token, "POST", f"{API_BASE}/{args.package}/edits", {})
    edit_id = edit["id"]
    print(f"Edit ID: {edit_id}")

    with open(args.aab, "rb") as f:
        aab_bytes = f.read()
    print(f"Uploading {os.path.basename(args.aab)} ({len(aab_bytes) // 1024} KB)...")
    _, bundle = api_request(
        token,
        "POST",
        f"{UPLOAD_BASE}/{args.package}/edits/{edit_id}/bundles?uploadType=media",
        body=aab_bytes,
        content_type="application/octet-stream",
    )
    version_code = bundle["versionCode"]
    print(f"Uploaded bundle versionCode={version_code}")

    release = {
        "versionCodes": [str(version_code)],
        "status": args.status,
    }
    if args.notes.strip():
        release["releaseNotes"] = [{"language": "en-US", "text": args.notes.strip()}]

    print(f"Assigning versionCode {version_code} to track '{args.track}' (status={args.status})...")
    api_request(
        token,
        "PUT",
        f"{API_BASE}/{args.package}/edits/{edit_id}/tracks/{args.track}",
        {"track": args.track, "releases": [release]},
    )

    print("Committing edit...")
    api_request(token, "POST", f"{API_BASE}/{args.package}/edits/{edit_id}:commit", {})
    print(f"SUCCESS: Uploaded versionCode={version_code} to track '{args.track}' ({args.status}).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

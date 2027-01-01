#!/usr/bin/env python3
import hashlib
import json
import os
import pathlib
import re
import subprocess
import sys

apk, version, code, commit, output = sys.argv[1:]
apk = pathlib.Path(apk)
code = int(code)
assert re.fullmatch(r'[0-9a-f]{40}', commit), 'Invalid source commit'
assert re.fullmatch(r"\d+\.\d+\.\d+", version) and 0 < code <= 2100000000
tools = pathlib.Path(os.environ["ANDROID_HOME"]) / "build-tools"
versions = sorted((p for p in tools.iterdir() if (p / "apksigner").exists() and (p / "aapt").exists()), key=lambda p: tuple(int(x) for x in re.findall(r"\d+", p.name)))
if not versions:
    raise SystemExit("Android Build Tools unavailable")
tool = versions[-1]
verify = subprocess.check_output([str(tool / "apksigner"), "verify", "--print-certs", str(apk)], text=True)
certs = re.findall(r"certificate SHA-256 digest:\s*([a-fA-F0-9]{64})", verify)
if len(certs) != 1:
    raise SystemExit("Expected one verified signing certificate")
cert = certs[0].lower()
expected = os.getenv("EXPECTED_CERT", "").replace(":", "").strip().lower()
previous = pathlib.Path(os.environ["RUNNER_TEMP"]) / "previous-version.json"
if previous.exists():
    old = json.loads(previous.read_text()).get("signingCertificateSha256")
    if old and old.lower() != cert:
        raise SystemExit("Signing certificate differs from previous release")
if expected != "3548d0d19fa7e1061feb700281d8d96d8b2fc253d8fbfa65a84d2cdcf0c2834e":
    raise SystemExit("Missing or unexpected permanent signing certificate fingerprint")
if expected != cert:
    raise SystemExit("Signing certificate differs from configured fingerprint")
badging = subprocess.check_output([str(tool / "aapt"), "dump", "badging", str(apk)], text=True)
match = re.search(r"package: name='([^']+)' versionCode='([^']+)' versionName='([^']+)'", badging)
if not match or match.groups() != ("br.com.miau.viagens", str(code), version):
    raise SystemExit("APK package/version mismatch")
with apk.open("rb") as f:
    sha = hashlib.file_digest(f, "sha256").hexdigest()
data = {"schema": 1, "app": "miau-viagens", "packageName": "br.com.miau.viagens", "version": version,
        "versionCode": code, "apkUrl": f"https://github.com/claralimasilva/miau-viagens/releases/download/v{version}/miau-viagens.apk",
        "sha256": sha, "signingCertificateSha256": cert, "commit": commit}
pathlib.Path(output).write_text(json.dumps(data, indent=2) + "\n")

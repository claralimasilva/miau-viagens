#!/usr/bin/env bash
set -euo pipefail
# A run retains its build number when retried. A later merge always gets a greater one.
base="$(sed -nE 's/^version: ([0-9]+\.[0-9]+)\.[0-9]+\+.*/\1/p' pubspec.yaml)"
test -n "$base"
version="$base.$GITHUB_RUN_NUMBER"
code="$((1000 + GITHUB_RUN_NUMBER))"
tag="v$version"
echo "version=$version" >> "$GITHUB_OUTPUT"
echo "code=$code" >> "$GITHUB_OUTPUT"
echo "tag=$tag" >> "$GITHUB_OUTPUT"
# If this SHA has already been released, reuse its tag and recover only the feed.
git fetch origin release-feed --no-tags
git show FETCH_HEAD:version.json > "$RUNNER_TEMP/previous-version.json"
read -r previous_code previous_sha previous_version < <(python3 - "$RUNNER_TEMP/previous-version.json" <<'PY'
import json,sys
j=json.load(open(sys.argv[1]))
print(j.get("versionCode",0), j.get("commit","-"), j.get("version","-"))
PY
)
if [[ "$previous_sha" == "$GITHUB_SHA" ]]; then
  echo 'build=false' >> "$GITHUB_OUTPUT"
  echo 'publish=false' >> "$GITHUB_OUTPUT"
  echo "Already published for this commit." >> "$GITHUB_STEP_SUMMARY"
  exit 0
fi
if (( code <= previous_code )); then
  echo 'build=false' >> "$GITHUB_OUTPUT"
  echo 'publish=false' >> "$GITHUB_OUTPUT"
  echo 'Superseded by a newer published merge.' >> "$GITHUB_STEP_SUMMARY"
  exit 0
fi
if [[ "$previous_version" != "-" ]]; then
  python3 - "$previous_version" "$version" <<'PY'
import sys
assert tuple(map(int,sys.argv[2].split("."))) > tuple(map(int,sys.argv[1].split("."))), "Semantic version must advance"
PY
fi
git fetch --tags
if git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
  test "$(git rev-list -n 1 "$tag")" = "$GITHUB_SHA"
fi
# Distinguish release absence from API failure: use the list for this repo and exact tag.
gh release list --limit 100 --json tagName,isDraft > "$RUNNER_TEMP/releases.json"
if python3 - "$RUNNER_TEMP/releases.json" "$tag" <<'PY'
import json,sys
sys.exit(0 if any(x["tagName"]==sys.argv[2] for x in json.load(open(sys.argv[1]))) else 1)
PY
then
  echo 'build=false' >> "$GITHUB_OUTPUT"
else
  # Do not rebuild when another run already tagged this SHA.
  if [[ -n "$(git tag --points-at "$GITHUB_SHA" --list 'v[0-9]*' | grep -Fxv "$tag" || true)" ]]; then
    echo "::error::Existing tag on this commit requires release recovery; refusing another build"; exit 1
  fi
  echo 'build=true' >> "$GITHUB_OUTPUT"
fi
echo 'publish=true' >> "$GITHUB_OUTPUT"

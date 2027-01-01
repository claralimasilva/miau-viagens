#!/usr/bin/env bash
set -euo pipefail
# No overwrite of a published tag/assets. Reruns recover an existing release.
if [[ "$BUILD_NEW" == true ]]; then
  test -s out/miau-viagens.apk
  test -s out/version.json
  if ! git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    git tag "$TAG" "$GITHUB_SHA"
    git push origin "refs/tags/$TAG"
  fi
  test "$(git rev-list -n 1 "$TAG")" = "$GITHUB_SHA"
  gh release create "$TAG" --verify-tag --draft --title "Miau Viagens $VERSION" \
    --notes "Atualização Android do Miau Viagens. Veja as alterações do commit associado." \
    out/miau-viagens.apk out/miau-viagens.apk.sha256 out/version.json
fi
gh release view "$TAG" --json isDraft,isPrerelease,tagName,targetCommitish > "$RUNNER_TEMP/release.json"
python3 - "$RUNNER_TEMP/release.json" "$TAG" <<'PY'
import json,sys
j=json.load(open(sys.argv[1]))
assert j["tagName"]==sys.argv[2] and not j["isPrerelease"]
PY
git fetch --tags
test "$(git rev-list -n 1 "$TAG")" = "$GITHUB_SHA"
mkdir -p "$RUNNER_TEMP/release-check"
gh release download "$TAG" --pattern miau-viagens.apk --pattern version.json --dir "$RUNNER_TEMP/release-check"
python3 tool/release_manifest.py "$RUNNER_TEMP/release-check/miau-viagens.apk" "$VERSION" "$CODE" "$GITHUB_SHA" "$RUNNER_TEMP/verified.json"
cmp "$RUNNER_TEMP/verified.json" "$RUNNER_TEMP/release-check/version.json"
if [[ "$(jq -r .isDraft "$RUNNER_TEMP/release.json")" == true ]]; then
  gh release edit "$TAG" --draft=false --latest
fi
# Check anonymous download, not just authenticated asset listing.
curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --retry 2 --max-time 300 \
  "https://github.com/$GITHUB_REPOSITORY/releases/download/$TAG/miau-viagens.apk" -o "$RUNNER_TEMP/public.apk"
cmp "$RUNNER_TEMP/public.apk" "$RUNNER_TEMP/release-check/miau-viagens.apk"
# Only now advance the independent static document. No commit to main or release recursion.
git fetch origin release-feed
git worktree add --detach "$RUNNER_TEMP/feed" FETCH_HEAD
cd "$RUNNER_TEMP/feed"
python3 - version.json "$RUNNER_TEMP/verified.json" <<'PY'
import json,sys
old,new=(json.load(open(p)) for p in sys.argv[1:])
assert new["app"] == old["app"] == "miau-viagens"
assert new["packageName"] == old["packageName"] == "br.com.miau.viagens"
assert new["versionCode"] > old.get("versionCode",0), "Refusing feed rollback"
assert old.get("signingCertificateSha256",new["signingCertificateSha256"])==new["signingCertificateSha256"], "Refusing signing rotation"
PY
cp "$RUNNER_TEMP/verified.json" version.json
git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
git add version.json
git commit -m "release: $TAG [skip ci]"
git push origin HEAD:release-feed
echo "Published signed APK and static version.json for $TAG." >> "$GITHUB_STEP_SUMMARY"

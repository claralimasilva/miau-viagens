#!/usr/bin/env bash
# Run only with the pinned Flutter toolchain already prepared.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -e android ]]; then
  echo 'android/ já existe; preserve e revise manualmente.'
  exit 1
fi
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
flutter create --platforms=android --org br.com.miau --project-name viagens --no-pub "$tmp/viagens"
cp -a "$tmp/viagens/android" android
rm -f android/local.properties
cp -a android-overlay/res/. android/app/src/main/res/
python3 - <<'PY'
from pathlib import Path
p = Path('android/app/src/main/AndroidManifest.xml')
s = p.read_text()
assert 'android:label="viagens"' in s
assert '@mipmap/ic_launcher' in s
s = s.replace('android:label="viagens"', 'android:label="Miau Viagens"')
s = s.replace('@mipmap/ic_launcher', '@mipmap/miau_viagens_launcher')
p.write_text(s)
PY
echo 'Scaffold gerado. NÃO use assinatura debug como oficial. Não há release autorizado.'

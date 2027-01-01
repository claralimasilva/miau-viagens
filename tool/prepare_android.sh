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
# The official pack ships PNGs in all five legacy densities and adaptive XML.
# Remove possible same-name template alternatives only in these generated folders.
for density in mdpi hdpi xhdpi xxhdpi xxxhdpi; do
  res="android/app/src/main/res/mipmap-$density"
  for name in ic_launcher ic_launcher_round miau_viagens_launcher; do
    rm -f "$res/$name.webp" "$res/$name.xml"
  done
done
cp -a android-overlay/res/. android/app/src/main/res/
python3 - <<'PY'
from pathlib import Path
p = Path('android/app/src/main/AndroidManifest.xml')
s = p.read_text()
assert 'android:label="viagens"' in s
assert '@mipmap/ic_launcher' in s
s = s.replace('android:label="viagens"', 'android:label="Miau Viagens"')
# Preserve the template launcher name; the official overlays provide both resources.
if 'android:roundIcon=' not in s:
    s = s.replace('android:icon="@mipmap/ic_launcher"',
                  'android:icon="@mipmap/ic_launcher"\n        android:roundIcon="@mipmap/ic_launcher_round"')
else:
    assert 'android:roundIcon="@mipmap/ic_launcher_round"' in s
p.write_text(s)
PY
python3 - <<'PY'
from pathlib import Path
p = Path('android/app/build.gradle.kts')
s = p.read_text()
assert 'applicationId = "br.com.miau.viagens"' in s
assert s.count('signingConfig = signingConfigs.getByName("debug")') == 1
assert s.count('    buildTypes {') == 1
s = s.replace('    buildTypes {', '''    signingConfigs {
        create("permanent") {
            val path = System.getenv("MIAU_VIAGENS_KEYSTORE")
            if (!path.isNullOrBlank()) {
                storeFile = file(path)
                storeType = "PKCS12"
                storePassword = System.getenv("MIAU_VIAGENS_STORE_PASSWORD")
                keyAlias = System.getenv("MIAU_VIAGENS_KEY_ALIAS")
                keyPassword = System.getenv("MIAU_VIAGENS_KEY_PASSWORD")
            }
        }
    }
    buildTypes {''')
s = s.replace('signingConfig = signingConfigs.getByName("debug")',
              'signingConfig = signingConfigs.getByName("permanent")')
s = s.replace('            // Signing with the debug keys for now, so `flutter run --release` works.\n', '')
s = s.replace('            // TODO: Add your own signing config for the release build.\n', '')
p.write_text(s)
PY
python3 tool/prepare_updater.py
echo 'Scaffold gerado; release exige assinatura permanente.'

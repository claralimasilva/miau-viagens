#!/usr/bin/env python3
"""Install the updater bridge into the fresh Flutter Android scaffold."""
from pathlib import Path
import re
import shutil
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parents[1]
app = root / "android/app"
main = app / "src/main"
source = root / "android-overlay/updater"
manifest = main / "AndroidManifest.xml"
text = manifest.read_text()
assert "android.permission.REQUEST_INSTALL_PACKAGES" not in text
assert ".updates" not in text
permissions = ""
if "android.permission.INTERNET" not in text:
    permissions += '    <uses-permission android:name="android.permission.INTERNET" />\n'
permissions += '    <uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES" />\n'
# Keep the generated Flutter metadata/theme, icon references and activity configuration.
assert text.count("<application") == 1
text = text.replace("<application", permissions + "    <application", 1)
provider = """
        <provider
            android:name="androidx.core.content.FileProvider"
            android:authorities="${applicationId}.updates"
            android:exported="false"
            android:grantUriPermissions="true">
            <meta-data android:name="android.support.FILE_PROVIDER_PATHS"
                android:resource="@xml/viagens_update_paths" />
        </provider>
"""
assert text.count("</application>") == 1
text = text.replace("</application>", provider + "    </application>", 1)
ET.fromstring(text)
manifest.write_text(text)

kotlin = main / "kotlin/br/com/miau/viagens/MainActivity.kt"
original = kotlin.read_text()
assert re.fullmatch(
    r"\s*package br\.com\.miau\.viagens\s+"
    r"import io\.flutter\.embedding\.android\.FlutterActivity\s+"
    r"class MainActivity : FlutterActivity\(\)\s*(?:\{\s*\})?\s*",
    original,
), "MainActivity template changed; review before replacing it."
kotlin.write_text(
    """package br.com.miau.viagens

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var covers: CoverPicker? = null
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ApkUpdater(this, flutterEngine.dartExecutor.binaryMessenger)
        covers = CoverPicker(this, flutterEngine.dartExecutor.binaryMessenger)
    }
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (covers?.onActivityResult(requestCode, resultCode, data) != true) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }
}
"""
)

java_dir = main / "java/br/com/miau/viagens"
java_dir.mkdir(parents=True, exist_ok=True)
shutil.copy2(source / "ApkUpdater.java", java_dir / "ApkUpdater.java")
shutil.copy2(root / "android-overlay/covers/CoverPicker.java", java_dir / "CoverPicker.java")
xml_dir = main / "res/xml"
xml_dir.mkdir(parents=True, exist_ok=True)
shutil.copy2(source / "viagens_update_paths.xml", xml_dir / "viagens_update_paths.xml")

gradle = app / "build.gradle.kts"
gradle_text = gradle.read_text()
dependency = 'implementation("androidx.core:core:1.15.0")'
assert dependency not in gradle_text
if re.search(r"(?m)^dependencies\s*\{", gradle_text):
    gradle_text = re.sub(
        r"(?m)^dependencies\s*\{", "dependencies {\n    " + dependency,
        gradle_text, count=1,
    )
else:
    gradle_text += "\n\ndependencies {\n    " + dependency + "\n}\n"
gradle.write_text(gradle_text)


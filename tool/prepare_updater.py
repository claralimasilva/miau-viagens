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
permissions += '    <uses-permission android:name="android.permission.USE_BIOMETRIC" />\n'
permissions += '    <uses-permission android:name="android.permission.CAMERA" />\n'
permissions += '    <uses-permission android:name="android.permission.READ_CALENDAR" />\n'
permissions += '    <uses-permission android:name="android.permission.WRITE_CALENDAR" />\n'
permissions += '    <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />\n'
permissions += '    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />\n'
permissions += '    <uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED" />\n'
permissions += '    <uses-permission android:name="android.permission.SCHEDULE_EXACT_ALARM" />\n'
permissions += '    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />\n'
permissions += '    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />\n'
permissions += '    <uses-feature android:name="android.hardware.location.gps" android:required="false" />\n'

permissions += '    <uses-feature android:name="android.hardware.camera" android:required="false" />\n'
# Keep the generated Flutter metadata/theme, icon references and activity configuration.
assert text.count("<application") == 1
text = text.replace("<application", permissions + "    <application", 1)
provider = """
        <service android:name=".CollaborationBackgroundJob"
            android:exported="true" android:permission="android.permission.BIND_JOB_SERVICE" />
        <meta-data android:name="firebase_messaging_auto_init_enabled" android:value="false" />
        <meta-data android:name="firebase_analytics_collection_enabled" android:value="false" />
        <meta-data android:name="delivery_metrics_exported_to_big_query_enabled" android:value="false" />
        <service android:name=".CollaborationPushService" android:exported="false">
            <intent-filter>
                <action android:name="com.google.firebase.MESSAGING_EVENT" />
            </intent-filter>
        </service>
        <receiver android:name=".PassportWidget" android:exported="false" android:label="Miau Viagens — Passaporte">
            <intent-filter><action android:name="android.appwidget.action.APPWIDGET_UPDATE" /></intent-filter>
            <meta-data android:name="android.appwidget.provider" android:resource="@xml/passport_widget_info" />
        </receiver>
        <receiver android:name=".TravelReminder" android:exported="false">
            <intent-filter>
                <action android:name="android.intent.action.BOOT_COMPLETED" />
                <action android:name="android.intent.action.MY_PACKAGE_REPLACED" />
                <action android:name="android.app.action.SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED" />
                <action android:name="android.intent.action.TIME_SET" />
                <action android:name="android.intent.action.TIMEZONE_CHANGED" />
            </intent-filter>
        </receiver>
        <activity android:name=".PlacesMapActivity" android:exported="false" />
        <activity android:name=".VaultQrCaptureActivity"
            android:exported="false" android:theme="@style/zxing_CaptureTheme" />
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
assert text.count("</activity>") == 1
text = text.replace("</activity>", """
            <intent-filter android:autoVerify="true">
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.BROWSABLE" />
                <data android:scheme="https" android:host="miau-conta.vercel.app"
                    android:path="/callback/miau-viagens" />
            </intent-filter>
        </activity>""", 1)
tree = ET.fromstring(text)
app_node = tree.find('application')
assert app_node is not None
# Sensitive local records never participate in automatic OS backup/transfer.
text = re.sub(r'\s+android:(allowBackup|fullBackupContent|dataExtractionRules|usesCleartextTraffic)="[^"]*"', '', text)
text = text.replace('<application', '<application android:usesCleartextTraffic="false" android:allowBackup="false" android:fullBackupContent="false" android:dataExtractionRules="@xml/viagens_data_extraction"', 1)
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
import android.net.Uri
import io.flutter.plugin.common.MethodChannel
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var covers: CoverPicker? = null
    private var passportWidget: PassportWidgetBridge? = null
    private var portableBackup: PortableBackupBridge? = null
    private var diaryPhotos: DiaryPhotoPicker? = null
    private var diaryPdf: DiaryPdf? = null
    private var statements: StatementPicker? = null
    private var vault: VaultBridge? = null
    private var places: PlacesBridge? = null
    private var automation: AutomationBridge? = null
    private var travel: TravelBridge? = null
    private var calendarSync: CalendarSyncBridge? = null
    private var collaborationBackground: CollaborationBackgroundBridge? = null
    private var collaborationCipher: CollaborationCipherBridge? = null
    private var diaryCipher: DiaryCipherBridge? = null
    private var callback: String? = null
    private var accountChannel: MethodChannel? = null
    private fun captureCallback(intent: Intent?) {
        val uri = intent?.data ?: return
        if (uri.scheme == "https" && uri.host == "miau-conta.vercel.app" &&
            uri.path == "/callback/miau-viagens" && uri.port == -1 &&
            uri.userInfo == null && uri.fragment == null) {
            callback = uri.toString()
            accountChannel?.invokeMethod("callbackReady", null)
            intent.data = null
        }
    }
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        passportWidget?.capture(intent)
        travel?.capture(intent)
        captureCallback(intent)
    }
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ApkUpdater(this, flutterEngine.dartExecutor.binaryMessenger)
        covers = CoverPicker(this, flutterEngine.dartExecutor.binaryMessenger)
        passportWidget = PassportWidgetBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        portableBackup = PortableBackupBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        diaryPhotos = DiaryPhotoPicker(this, flutterEngine.dartExecutor.binaryMessenger)
        statements = StatementPicker(this, flutterEngine.dartExecutor.binaryMessenger)
        vault = VaultBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        places = PlacesBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        automation = AutomationBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        travel = TravelBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        calendarSync = CalendarSyncBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        collaborationCipher = CollaborationCipherBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        collaborationBackground = CollaborationBackgroundBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        DiaryShare(this, flutterEngine.dartExecutor.binaryMessenger)
        diaryPdf = DiaryPdf(this, flutterEngine.dartExecutor.binaryMessenger)
        diaryCipher = DiaryCipherBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        captureCallback(intent)
        accountChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "br.com.miau.viagens/cover-account")
        accountChannel?.setMethodCallHandler { call, result ->
            when(call.method) {
                "takeCallback" -> { val value = callback; callback = null; result.success(value) }
                "open" -> try {
                    val uri = Uri.parse(call.arguments as String)
                    require(uri.scheme == "https" && uri.host == "gpdlrimrskohvgcanuod.supabase.co" &&
                        uri.path == "/auth/v1/oauth/authorize" && uri.port == -1 && uri.userInfo == null)
                    startActivity(Intent(Intent.ACTION_VIEW, uri))
                    result.success(null)
                } catch (_: Exception) { result.error("open", "Não foi possível abrir o acesso.", null) }
                else -> result.notImplemented()
            }
        }
    }
    override fun onResume() {
        super.onResume()
        automation?.onResume()
        travel?.resume()
    }
    override fun onStop() {
        automation?.onStop()
        vault?.onStop()
        super.onStop()
    }
    override fun onDestroy() {
        portableBackup?.destroy()
        collaborationBackground?.destroy()
        collaborationCipher?.destroy()
        diaryCipher?.destroy()
        diaryPhotos?.destroy()
        diaryPdf?.destroy()
        travel?.destroy()
        calendarSync?.destroy()
        automation?.destroy()
        places?.destroy()
        vault?.destroy()
        super.onDestroy()
    }
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (collaborationBackground?.permissionResult(requestCode) == true) return
        if (calendarSync?.permissionResult(requestCode) == true) return
        if (automation?.permissionResult(requestCode) == true) return
        if (travel?.permissionResult(requestCode) == true) return
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (portableBackup?.onActivityResult(requestCode, resultCode, data) == true) return
        if (vault?.onActivityResult(requestCode, resultCode, data) == true) return
        if (statements?.onActivityResult(requestCode, resultCode, data) == true) return
        if (diaryPhotos?.onActivityResult(requestCode, resultCode, data) == true) return
        if (diaryPdf?.onActivityResult(requestCode, resultCode, data) == true) return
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
shutil.copy2(root / "android-overlay/automation/AutomationBridge.java", java_dir / "AutomationBridge.java")
shutil.copy2(root / "android-overlay/calendar/CalendarSyncBridge.java", java_dir / "CalendarSyncBridge.java")
shutil.copy2(root / "android-overlay/covers/CoverPicker.java", java_dir / "CoverPicker.java")
shutil.copy2(root / "android-overlay/finance/StatementPicker.java", java_dir / "StatementPicker.java")
for name in ("VaultBridge.java", "VaultQr.java", "VaultQrCaptureActivity.java", "VaultUrlImport.java"):
    shutil.copy2(root / "android-overlay/vault" / name, java_dir / name)
for name in ("PlacesBridge.java", "PlacesMapActivity.java", "PlacesLiveLocation.java",
             "OfflineMapBudget.java", "OfflineMapRegions.java", "PlacesRoadRoute.java", "PlacesRouteData.java"):
    shutil.copy2(root / "android-overlay/places" / name, java_dir / name)
for name in ("TravelBridge.java", "TravelReminder.java"):
    shutil.copy2(root / "android-overlay/travel" / name, java_dir / name)
for name in ("DiaryShare.java", "DiaryEnvelope.java", "DiaryCipherBridge.java", "DiaryPhotoPicker.java", "DiaryPhotoPolicy.java", "DiaryPdf.java"):
    shutil.copy2(root / "android-overlay/diary" / name, java_dir / name)
for name in ("CollaborationBackgroundBridge.java", "CollaborationBackgroundJob.java", "CollaborationCipherBridge.java", "CollaborationEnvelope.java", "CollaborationPushService.java"):
    shutil.copy2(root / "android-overlay/collaboration" / name, java_dir / name)
drawable_dir = main / "res/drawable"
drawable_dir.mkdir(parents=True, exist_ok=True)
shutil.copy2(root / "android-overlay/collaboration/ic_viagens_collab.xml", drawable_dir / "ic_viagens_collab.xml")
test_dir = app / "src/test/java/br/com/miau/viagens"
test_dir.mkdir(parents=True, exist_ok=True)
for name in ("PortableBackupBridge.java", "PortableBackupCipher.java"):
    shutil.copy2(root / "android-overlay/backup" / name, java_dir / name)
shutil.copy2(root / "android-overlay/backup-tests/PortableBackupCipherTest.java", test_dir / "PortableBackupCipherTest.java")
shutil.copy2(root / "android-overlay/collaboration-tests/CollaborationEnvelopeTest.java", test_dir / "CollaborationEnvelopeTest.java")
for name in ("DiaryEnvelopeTest.java", "DiaryPhotoPolicyTest.java"):
    shutil.copy2(root / "android-overlay/diary-tests" / name, test_dir / name)
for test_name in ("VaultUrlImportTest.java", "VaultQrTest.java"):
    shutil.copy2(root / "android-overlay/vault-tests" / test_name, test_dir / test_name)
for test_name in ("OfflineMapBudgetTest.java", "PlacesRouteDataTest.java"):
    shutil.copy2(root / "android-overlay/places-tests" / test_name, test_dir / test_name)
shutil.copy2(root / "android-overlay/travel-tests/TravelBridgeTest.java", test_dir / "TravelBridgeTest.java")
xml_dir = main / "res/xml"
xml_dir.mkdir(parents=True, exist_ok=True)
layout_dir = main / "res/layout"
layout_dir.mkdir(parents=True, exist_ok=True)
for name in ("PassportWidget.java", "PassportWidgetBridge.java"):
    shutil.copy2(root / "android-overlay/passport" / name, java_dir / name)
shutil.copy2(root / "android-overlay/passport/passport_widget.xml", layout_dir / "passport_widget.xml")
shutil.copy2(root / "android-overlay/passport/passport_widget_background.xml", drawable_dir / "passport_widget_background.xml")
shutil.copy2(root / "android-overlay/passport/passport_widget_info.xml", xml_dir / "passport_widget_info.xml")
shutil.copy2(source / "viagens_update_paths.xml", xml_dir / "viagens_update_paths.xml")
shutil.copy2(root / "android-overlay/vault/viagens_data_extraction.xml", xml_dir / "viagens_data_extraction.xml")

gradle = app / "build.gradle.kts"
gradle_text = gradle.read_text()
dependency = 'implementation("androidx.core:core:1.15.0")\n    implementation("com.google.firebase:firebase-messaging:24.1.0")\n    implementation("androidx.exifinterface:exifinterface:1.4.2")\n    implementation("com.journeyapps:zxing-android-embedded:4.3.0")\n    implementation("com.squareup.okhttp3:okhttp:4.12.0")\n    implementation("org.maplibre.gl:android-sdk:11.8.0")\n    testImplementation("junit:junit:4.13.2")\n    testImplementation("org.json:json:20240303")'
assert dependency not in gradle_text
if re.search(r"(?m)^dependencies\s*\{", gradle_text):
    gradle_text = re.sub(
        r"(?m)^dependencies\s*\{", "dependencies {\n    " + dependency,
        gradle_text, count=1,
    )
else:
    gradle_text += "\n\ndependencies {\n    " + dependency + "\n}\n"
gradle.write_text(gradle_text)


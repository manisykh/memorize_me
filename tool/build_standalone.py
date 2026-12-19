"""Build a branded standalone app in a disposable project copy."""
import argparse
import html
import json
import plistlib
import re
import shutil
import subprocess
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def prepare(folder, config, target):
    # 개인판 서명 설정과 Firebase 파일을 납품판에 섞지 않는다.
    ignore = shutil.ignore_patterns(
        "build", ".gradle", ".dart_tool", "Pods", ".symlinks", "ephemeral",
        "GoogleService-Info.plist", "google-services.json", "GoogleSignIn.xcconfig",
        "Generated.xcconfig", "local.properties", "key.properties", "*.jks", "*.keystore",
    )
    for name in ("assets", "lib", target):
        shutil.copytree(ROOT / name, folder / name, ignore=ignore)
    for name in ("pubspec.yaml", "pubspec.lock"):
        shutil.copy2(ROOT / name, folder / name)
    title = config["APP_NAME"]
    if target == "web":
        path = folder / "web/index.html"
        path.write_text(path.read_text(encoding="utf8").replace("Memorize Me", html.escape(title)), encoding="utf8")
        path = folder / "web/manifest.json"
        manifest = json.loads(path.read_text(encoding="utf8"))
        manifest.update(name=title, short_name=title)
        path.write_text(json.dumps(manifest), encoding="utf8")
    elif target == "ios":
        path = folder / "ios/Runner/Info.plist"
        plist = plistlib.loads(path.read_bytes())
        plist.update(CFBundleName=title, CFBundleDisplayName=title,
                     FirebaseAppDelegateProxyEnabled=False,
                     FIREBASE_ANALYTICS_COLLECTION_DEACTIVATED=True,
                     FirebaseCrashlyticsCollectionEnabled=False)
        plist.pop("GIDClientID", None)
        plist.pop("CFBundleURLTypes", None)
        path.write_bytes(plistlib.dumps(plist))
        path = folder / "ios/Runner.xcodeproj/project.pbxproj"
        project = path.read_text(encoding="utf8")
        project = "\n".join(line for line in project.splitlines() if "GoogleService-Info.plist" not in line)
        path.write_text(project.replace("PRODUCT_BUNDLE_IDENTIFIER = com.memorize.me",
                                        "PRODUCT_BUNDLE_IDENTIFIER = " + config["IOS_BUNDLE_ID"]), encoding="utf8")
    logo = config["LOGO_ASSET"]
    if not re.fullmatch(r"assets/icons/[\w.-]+\.png", logo) or not (folder / logo).is_file():
        raise ValueError("LOGO_ASSET must be an existing PNG in assets/icons")
    pubspec = folder / "pubspec.yaml"
    pubspec.write_text(pubspec.read_text(encoding="utf8").replace(
        '"assets/icons/icon_1.png"', json.dumps(logo)).replace(
        '"assets/icons/icon_adaptive_foreground.png"', json.dumps(logo)), encoding="utf8")
    (folder / "brand.json").write_text(json.dumps(config), encoding="utf8")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("config", type=Path)
    parser.add_argument("target", choices=["web", "android", "ios"])
    args = parser.parse_args()
    config = json.loads(args.config.read_text(encoding="utf8"))
    if config["APP_PROFILE"] not in ("basic", "standard", "premium") or config.get("GOOGLE_OAUTH"):
        parser.error("Only standalone builds without private OAuth credentials are supported")
    for key in ("ANDROID_APP_ID", "IOS_BUNDLE_ID"):
        if not re.fullmatch(r"[a-zA-Z][\w]*(?:\.[a-zA-Z]\w*)+", config[key]) or config[key] == "com.memorize.me":
            parser.error(f"Provide a distinct {key}")
    target = args.target
    with tempfile.TemporaryDirectory(prefix="memorize_") as tmp:
        folder = Path(tmp)
        prepare(folder, config, target)
        def flutter(*args):
            subprocess.run([shutil.which("flutter") or "flutter", *args], cwd=folder, check=True)
        flutter("pub", "get")
        if target != "web":
            flutter("pub", "run", "flutter_launcher_icons")
        commands = {"android": ["apk", "--debug"], "ios": ["ios", "--release", "--no-codesign"],
                    "web": ["web", "--release"]}
        flutter("build", *commands[target], "--dart-define-from-file=brand.json")
        source = {"web": "web", "android": "app/outputs/flutter-apk", "ios": "ios/iphoneos"}[target]
        output = ROOT / "build" / "brands" / config["ANDROID_APP_ID"] / target
        output.mkdir(parents=True, exist_ok=True)
        # 이전 납품본과 섞이지 않도록 매번 새 디렉터리로 복사한다.
        dest = Path(tempfile.mkdtemp(dir=output))
        shutil.copytree(folder / "build" / source, dest, dirs_exist_ok=True)
        print(dest)


if __name__ == "__main__":
    main()

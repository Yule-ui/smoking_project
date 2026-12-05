#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

# 模型检查复用已有 conda 环境，Flutter/Android 使用当前配置。
conda run -n smoking python tool/check_model.py
flutter pub get
flutter analyze --no-pub
flutter build apk --release --no-pub
printf '\nAPK: %s/build/app/outputs/flutter-apk/app-release.apk\n' "$PWD"

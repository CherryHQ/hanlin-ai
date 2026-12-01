#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift test --package-path Packages/HanlinKit
xcodebuild -project AI_HLY.xcodeproj -scheme AI_HLY \
    -destination "${HANLIN_DESTINATION:-generic/platform=iOS Simulator}" \
    CODE_SIGNING_ALLOWED=NO build

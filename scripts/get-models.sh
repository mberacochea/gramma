#!/bin/sh
# Downloads models to the Hugging Face cache (~/.cache/huggingface/hub), where Gramma,
# gramma-cli and build-app.sh --bundle-model find them.
#
# Usage: scripts/get-models.sh                 the recommended model (mlx-community/Qwen3-4B-4bit)
#        scripts/get-models.sh <hf-id> [...]   the given models
#        scripts/get-models.sh --all           all models of the app menu
#        scripts/get-models.sh --list          list the models of the app menu, and which are downloaded
#
# The script uses gramma-cli, so the files have the same layout as downloads from the app.
# It builds gramma-cli first if necessary (the full log is in build/xcodebuild-cli.log).
set -eu

cd "$(dirname "$0")/.."

CLI=build/DerivedData/Build/Products/Release/gramma-cli
LOG=build/xcodebuild-cli.log
mkdir -p build

echo "Building gramma-cli (it downloads the models)"
echo "      full log: $LOG"
xcodebuild -scheme gramma-cli -configuration Release -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath build/DerivedData -skipMacroValidation -skipPackagePluginValidation \
    build 2>&1 | tee "$LOG" | awk -v q="'" -f scripts/xcodebuild-progress.awk
if ! grep -q "BUILD SUCCEEDED" "$LOG"; then
    echo "The build of gramma-cli failed. See the errors above, or the full log: $LOG" >&2
    exit 1
fi

case "${1:-}" in
    --list)
        echo ""
        "$CLI" --list-models
        exit 0 ;;
    --all)
        set -- $("$CLI" --list-models | cut -f1) ;;
    "")
        set -- mlx-community/Qwen3-4B-4bit ;;
esac

echo ""
echo "Downloading $# model(s) to ${HF_HUB_CACHE:-${HF_HOME:-~/.cache/huggingface}/hub}"
"$CLI" --download "$@"

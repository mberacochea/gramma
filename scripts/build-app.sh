#!/bin/sh
# Builds Gramma.app in the build/ folder.
#
# Usage: scripts/build-app.sh [--bundle-model [<hf-id>]] [--install]
#   --bundle-model  copy the model into the app, so it works offline with no download
#                   (default model: mlx-community/Qwen3-4B-4bit). If the model is not in the
#                   Hugging Face cache, the script downloads it first with scripts/get-models.sh.
#   --install       copy the app to ~/Applications (needed for the Services menu)
#
# The full xcodebuild output goes to build/xcodebuild.log.
set -eu

cd "$(dirname "$0")/.."

BUNDLE_MODEL=""
INSTALL=""
while [ $# -gt 0 ]; do
    case "$1" in
        --bundle-model)
            BUNDLE_MODEL="mlx-community/Qwen3-4B-4bit"
            case "${2:-}" in ""|--*) ;; *) BUNDLE_MODEL="$2"; shift ;; esac ;;
        --install) INSTALL=1 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
    shift
done

STEPS=3
[ -n "$BUNDLE_MODEL" ] && STEPS=$((STEPS + 1))
[ -n "$INSTALL" ] && STEPS=$((STEPS + 1))
STEP=0
START=$(date +%s)
STEP_START=$START

# Prints the time of the step before, then the title of the next step.
step() {
    now=$(date +%s)
    [ "$STEP" -gt 0 ] && echo "      done in $((now - STEP_START)) s"
    STEP=$((STEP + 1))
    STEP_START=$now
    echo ""
    echo "[$STEP/$STEPS] $1"
}

APP=build/Gramma.app
LOG=build/xcodebuild.log
mkdir -p build

echo "Building Gramma.app"
[ -n "$BUNDLE_MODEL" ] && echo "  model inside the app: $BUNDLE_MODEL"
[ -n "$INSTALL" ] && echo "  install to: ~/Applications"

# The model snapshot in the Hugging Face cache, or nothing if the model is not downloaded.
model_snapshot() {
    cache="${HF_HUB_CACHE:-${HF_HOME:-$HOME/.cache/huggingface}/hub}"
    repo="$cache/models--$(echo "$BUNDLE_MODEL" | sed 's|/|--|g')"
    snapshot="$repo/snapshots/$(cat "$repo/refs/main" 2>/dev/null || true)"
    [ -f "$snapshot/config.json" ] && echo "$snapshot" || true
}

DOWNLOAD=""
if [ -n "$BUNDLE_MODEL" ] && [ -z "$(model_snapshot)" ]; then
    DOWNLOAD=1
    STEPS=$((STEPS + 1))
fi

if [ -n "$DOWNLOAD" ]; then
    step "Downloading the model $BUNDLE_MODEL (it is not in the Hugging Face cache)"
    scripts/get-models.sh "$BUNDLE_MODEL" | sed -l 's/^/      /'
    if [ -z "$(model_snapshot)" ]; then
        echo "The download of $BUNDLE_MODEL failed." >&2
        exit 1
    fi
fi

step "Compiling with xcodebuild (Release). The first build takes a few minutes."
echo "      full log: $LOG"
# xcodebuild (not `swift build`) is needed: it compiles the Metal shaders of MLX.
xcodebuild -scheme Gramma -configuration Release -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath build/DerivedData -skipMacroValidation -skipPackagePluginValidation \
    build 2>&1 | tee "$LOG" | awk -v q="'" -f scripts/xcodebuild-progress.awk

if ! grep -q "BUILD SUCCEEDED" "$LOG"; then
    echo ""
    echo "The build failed. See the errors above, or the full log: $LOG" >&2
    exit 1
fi
PRODUCTS=build/DerivedData/Build/Products/Release

step "Making $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$PRODUCTS/Gramma" "$APP/Contents/MacOS/Gramma"
echo "      Contents/MacOS/Gramma ($(du -sh "$PRODUCTS/Gramma" | cut -f1 | tr -d ' '))"
cp Resources/Info.plist "$APP/Contents/Info.plist"
echo "      Contents/Info.plist"
for bundle in "$PRODUCTS"/*.bundle; do
    cp -R "$bundle" "$APP/Contents/Resources/"
    echo "      Contents/Resources/$(basename "$bundle")"
done

if [ -n "$BUNDLE_MODEL" ]; then
    SNAPSHOT=$(model_snapshot)
    step "Copying the model $BUNDLE_MODEL into the app"
    echo "      from $SNAPSHOT"
    mkdir -p "$APP/Contents/Resources/Model"
    for file in "$SNAPSHOT"/*; do
        # -L copies the files that the cache symlinks point to.
        echo "      $(basename "$file") ($(du -shL "$file" | cut -f1 | tr -d ' '))"
        cp -RL "$file" "$APP/Contents/Resources/Model/"
    done
    echo "$BUNDLE_MODEL" > "$APP/Contents/Resources/Model/gramma-model-id"
    echo "      model size in the app: $(du -sh "$APP/Contents/Resources/Model" | cut -f1 | tr -d ' ')"
fi

step "Signing the app (ad hoc, for this Mac)"
codesign --force --deep --sign - "$APP"
codesign --verify "$APP" && echo "      signature is valid"

if [ -n "$INSTALL" ]; then
    step "Installing to ~/Applications"
    mkdir -p "$HOME/Applications"
    rm -rf "$HOME/Applications/Gramma.app"
    cp -R "$APP" "$HOME/Applications/"
    echo "      copied to ~/Applications/Gramma.app"
    /System/Library/CoreServices/pbs -update
    echo "      updated the Services menu"
fi

END=$(date +%s)
echo "      done in $((END - STEP_START)) s"
echo ""
echo "Built $APP ($(du -sh "$APP" | cut -f1 | tr -d ' ')) in $((END - START)) s."
if [ -n "$INSTALL" ]; then
    echo "Start it: open ~/Applications/Gramma.app"
else
    echo "Start it: open $APP"
fi

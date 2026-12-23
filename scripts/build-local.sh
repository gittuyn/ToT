#!/usr/bin/env bash
# Local fallback builder for ToT Android arm64 APK (Linux / macOS / WSL).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
FLCLASH_DIR="${FLCLASH_DIR:-$(cd "$REPO_ROOT/.." && pwd)/FlClash}"
SIGNING_DIR="${SIGNING_DIR:-$REPO_ROOT/../ToT-signing}"
OUT_DIR="${OUT_DIR:-$REPO_ROOT/dist}"
TAG="${1:-}"

for tool in git python3 flutter dart go cargo rustup java curl sha256sum; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "ERROR: Required tool '$tool' not found on PATH." >&2
    exit 1
  fi
done

if [[ ! -d "$FLCLASH_DIR/.git" ]]; then
  echo "ERROR: FlClash git repo not found at $FLCLASH_DIR" >&2
  exit 1
fi

JKS_FILE="$SIGNING_DIR/tot-release.jks"
INFO_FILE="$SIGNING_DIR/signing-info.txt"
if [[ ! -f "$JKS_FILE" || ! -f "$INFO_FILE" ]]; then
  echo "ERROR: Missing tot-release.jks or signing-info.txt in $SIGNING_DIR" >&2
  exit 1
fi

# shellcheck disable=SC1090
source "$INFO_FILE"

REMOTE="origin"
if git -C "$FLCLASH_DIR" remote | grep -Fxq upstream; then
  REMOTE="upstream"
fi
git -C "$FLCLASH_DIR" fetch "$REMOTE" --tags --force

if [[ -z "$TAG" ]]; then
  TAG="$(git -C "$FLCLASH_DIR" tag --list 'v*' --sort=-v:refname | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1)"
fi
echo "Target upstream tag: $TAG"

WORKTREE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tot-build-XXXXXX")"
cleanup() {
  git -C "$FLCLASH_DIR" worktree remove --force "$WORKTREE_DIR" >/dev/null 2>&1 || true
  rm -rf "$WORKTREE_DIR"
}
trap cleanup EXIT

git -C "$FLCLASH_DIR" worktree add --detach "$WORKTREE_DIR" "refs/tags/$TAG"
git -C "$WORKTREE_DIR" -c url.https://github.com/.insteadOf=git@github.com: submodule update --init --recursive --depth 1

eval "$(python3 "$REPO_ROOT/scripts/read-upstream-toolchain.py" --upstream-dir "$WORKTREE_DIR" --json | python3 -c '
import json, shlex, sys
d = json.load(sys.stdin)
for k, v in d.items():
    print(f"TC_{k.upper()}={shlex.quote(str(v))}")
')"

python3 "$REPO_ROOT/scripts/apply-tot-branding.py" \
  --upstream-dir "$WORKTREE_DIR" \
  --overlay-dir "$REPO_ROOT/overlay" \
  --tag "$TAG"

cp "$JKS_FILE" "$WORKTREE_DIR/android/app/keystore.jks"
chmod 600 "$WORKTREE_DIR/android/app/keystore.jks"
{
  printf 'keyAlias=%s\n' "$KEY_ALIAS"
  printf 'storePassword=%s\n' "$STORE_PASSWORD"
  printf 'keyPassword=%s\n' "$KEY_PASSWORD"
} >> "$WORKTREE_DIR/android/local.properties"

rustup target add aarch64-linux-android

mkdir -p "$(dirname "$WORKTREE_DIR/$TC_CA_BUNDLE_PATH")"
curl -fsSL --retry 3 -o "$WORKTREE_DIR/$TC_CA_BUNDLE_PATH" "https://curl.se/ca/$TC_CA_BUNDLE"
echo "$TC_CA_BUNDLE_SHA256  $WORKTREE_DIR/$TC_CA_BUNDLE_PATH" | sha256sum -c -

(
  cd "$WORKTREE_DIR"
  flutter pub get
  dart tool/package.dart android --arch arm64 --tag "$TAG" --env stable -v
)

APK_PATH="$(find "$WORKTREE_DIR/dist" -type f -name '*.apk' | head -n 1)"
mkdir -p "$OUT_DIR"
APK_NAME="ToT-${TAG#v}-android-arm64-v8a.apk"
cp "$APK_PATH" "$OUT_DIR/$APK_NAME"
(cd "$OUT_DIR" && sha256sum "$APK_NAME" > SHA256SUMS.txt)
echo "Built: $OUT_DIR/$APK_NAME"
cat "$OUT_DIR/SHA256SUMS.txt"

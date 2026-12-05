#!/bin/bash
# Personal fork updater. Run from any directory; never force-pushes.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: scripts/update-upstream.sh [--build] [--no-push]

Fetch origin/main and fork/main, preserve a backup branch, merge, validate,
and push main to the personal fork. Requires a clean main branch.

  --build     Also rebuild Python and package a locally signed macOS app.
              Output: panel/release/local/mac-arm64/vMLX.app
              Does not replace /Applications or interrupt running models.
  --no-push   Perform the update and checks without pushing.
  --help      Show this help.

On conflicts: resolve the listed files, git add them, git commit, then rerun
this script. Failed checks/builds never push. Backup branches are retained.

For this Mac's native MLX build:
  VMLX_BUNDLE_MLX_PLATFORM=native scripts/update-upstream.sh --build

The local build uses PyPI JANG when its source checkout is absent; it is not
the upstream signed/notarized release pipeline. Metal Toolchain is required.
EOF
}

build=0
push=1
for arg in "$@"; do
  case "$arg" in
    --build) build=1 ;;
    --no-push) push=0 ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; usage >&2; exit 2 ;;
  esac
done

root="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$root"
fail() { echo "ERROR: $*" >&2; exit 1; }
canonical_url() {
  local url="${1%.git}"
  url="${url#https://}"
  url="${url#ssh://git@}"
  url="${url#git@}"
  printf '%s\n' "${url/github.com:/github.com/}"
}
# Overrides also allow integration tests against disposable local repositories.
expected_upstream="${VMLX_SYNC_UPSTREAM_URL:-https://github.com/jjang-ai/vmlx.git}"
expected_fork="${VMLX_SYNC_FORK_URL:-https://github.com/krazyeom/vmlx.git}"
[[ "$(git branch --show-current)" == main ]] || fail 'Switch to main first.'
[[ -z "$(git status --porcelain)" ]] || fail 'Commit or stash existing changes first.'
[[ ! -f "$(git rev-parse --git-path MERGE_HEAD)" ]] || fail 'Finish the existing merge first.'
[[ "$(canonical_url "$expected_upstream")" != "$(canonical_url "$expected_fork")" ]] || fail 'Upstream and fork must differ.'
[[ "$(canonical_url "$(git remote get-url origin)")" == "$(canonical_url "$expected_upstream")" ]] || fail 'origin is not the expected upstream.'
[[ "$(canonical_url "$(git remote get-url fork)")" == "$(canonical_url "$expected_fork")" ]] || fail 'fork is not the expected personal repository.'
push_urls="$(git remote get-url --push --all fork)"
[[ "$(printf '%s\n' "$push_urls" | wc -l | tr -d ' ')" == 1 ]] || fail 'fork must have exactly one push URL.'
[[ "$(canonical_url "$push_urls")" == "$(canonical_url "$expected_fork")" ]] || fail 'fork push URL is not the expected personal repository.'

git fetch origin '+refs/heads/main:refs/remotes/origin/main'
git fetch fork '+refs/heads/main:refs/remotes/fork/main'
backup="backup/pre-upstream-$(date +%Y%m%d-%H%M%S)-$$"
git branch "$backup"
echo "Backup: $backup"
for ref in fork/main origin/main; do
  if ! git merge --no-edit "$ref"; then
    echo "Merge stopped at $ref. Resolve and commit the conflict, then rerun." >&2
    echo "To cancel this merge only: git merge --abort. Backup: $backup" >&2
    exit 1
  fi
done
merged_head="$(git rev-parse HEAD)"

echo '==> Checking Python syntax'
python3 - <<'PY'
import ast
from pathlib import Path
files = list(Path('vmlx_engine').rglob('*.py'))
if not files:
    raise SystemExit('No engine Python files found')
for path in files:
    ast.parse(path.read_bytes(), filename=str(path))
print(f'Python syntax OK: {len(files)} files')
PY
git diff --check
cd "$root/panel"
npm ci --ignore-scripts
node node_modules/electron/install.js --no
npm run typecheck
# This suite assumes the upstream release machine's pinned Git and .venv.
# Keep every application test enabled; normal verifier checks still run on build.
npm test -- --exclude tests/release-packaging.test.ts

if [[ "$build" == 1 ]]; then
  export VMLX_ALLOW_PYPI_JANG="${VMLX_ALLOW_PYPI_JANG:-1}"
  export VMLX_ALLOW_MISSING_JANG_SOURCE_HASH="${VMLX_ALLOW_MISSING_JANG_SOURCE_HASH:-1}"
  export VMLX_BUNDLE_MLX_PLATFORM="${VMLX_BUNDLE_MLX_PLATFORM:-compat}"
  case "$VMLX_BUNDLE_MLX_PLATFORM" in
    native|macosx_26_0_arm64) wheel_platform=macosx_26_0_arm64 ;;
    compat|macosx_14_0_arm64) wheel_platform=macosx_14_0_arm64 ;;
    *) fail 'Use native or compat for VMLX_BUNDLE_MLX_PLATFORM.' ;;
  esac
  npm run build
  minimum_os="$(python3 scripts/mlx-runtime.py minimum-os --platform "$wheel_platform")"
  CSC_IDENTITY_AUTO_DISCOVERY=false npx electron-builder --mac --arm64 --dir \
    --config.mac.minimumSystemVersion="$minimum_os" \
    --config.directories.output=release/local
  app="$root/panel/release/local/mac-arm64/vMLX.app"
  [[ -d "$app" ]] || fail "Packaged app missing: $app"
  # The afterPack hook signs bundled Python's native files.
  codesign --force --deep --sign - "$app"
  codesign --verify --deep --strict "$app"
  echo "Built: $app"
fi

cd "$root"
[[ -z "$(git status --porcelain)" ]] || fail 'Validation/build changed tracked or untracked files; review and commit before rerunning.'
[[ "$(git branch --show-current)" == main && "$(git rev-parse HEAD)" == "$merged_head" ]] || fail 'main changed during validation; rerun the updater.'
git merge-base --is-ancestor origin/main "$merged_head" || fail 'Latest fetched upstream is not included.'
if [[ "$push" == 1 ]]; then
  # Explicit refspec, never force: a concurrent remote update fails safely.
  git push fork "$merged_head:refs/heads/main"
else
  echo 'Push skipped (--no-push).'
fi
echo "Done: $(git rev-parse --short HEAD). Backup: $backup"

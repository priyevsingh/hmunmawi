#!/bin/zsh
# Finishes the Short in a folder (project.json plus its clips and pictures) with the real helper program: release build,
# signed the way scripts/make-app.sh signs every helper (hardened runtime), run inside its sandbox. Prints what was made.
#   SIGN_ID=<certificate hash or name> scripts/studio-trial.sh <folder>
# Without SIGN_ID it uses scripts/.sign-id, else an ad-hoc signature. Nothing is installed and no app is started.
set -euo pipefail
root=${0:A:h:h}
folder=${1:?usage: scripts/studio-trial.sh <folder with project.json>}
folder=${folder:A}
cd "$root"
pinned=""; [[ -f scripts/.sign-id ]] && pinned=$(tr -d '[:space:]' < scripts/.sign-id)
sign_id=${SIGN_ID:-${pinned:--}}
ts=(); [[ "$sign_id" != "-" ]] && ts=(--timestamp)

swift build -c release --product hmunmawi-studio-helper
mkdir -p build/studio
helper="$root/build/studio/hmunmawi-studio-helper"
cp "$(swift build -c release --show-bin-path)/hmunmawi-studio-helper" "$helper"
strip -S "$helper" 2>/dev/null || true
codesign --force --sign "$sign_id" --options runtime "${ts[@]}" "$helper"
codesign --verify --strict "$helper"
HM_STUDIO_FOLDER="$folder" HM_STUDIO_HELPER="$helper" swift test --filter StudioTrialTests
cat "$folder/result.json"

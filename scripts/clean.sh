#!/bin/sh
# Frees disk space: removes what builds, tests and installs left behind – all of it made again by
# them. Only paths git ignores are touched in the repository; outside it, only Xcode's build folder
# for the app's workspace.
#
#   sh scripts/clean.sh              the web and native builds, the downloadable Bible packs (build/),
#                                    the Android and iOS build folders, test leftovers
#   sh scripts/clean.sh --all        also node_modules
#   sh scripts/clean.sh -n [...]     lists what would go, with sizes, and removes nothing
#   sh scripts/clean.sh --force ...  runs even while processes are running out of the project
#
# Kept always: the Bible texts still in copyright (public/bibles/*.xml), public/storage and
# public/secrets.php (the local server's data and secrets), backup/ (user folders from the server),
# files/ (local scratch), sftp.env, the Android signing files.
#
# After a cleanup: `npm install` (with --all), `npm run bible:build` (the packs in build/, before
# deploy.sh), `npm run build`, and `npm run sync` before a native build.
set -eu
cd "$(dirname "$0")/.."
root=$(pwd)

dry=0 all=0 force=0
for arg in "$@"; do
  case $arg in
    -n | --dry-run) dry=1 ;;
    --all) all=1 ;;
    --force) force=1 ;;
    -h | --help) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 0 ;;
    *) echo "usage: sh scripts/clean.sh [-n] [--all] [--force]" >&2; exit 1 ;;
  esac
done

# Builds: the web and native builds, the Bible packs, the Android and iOS build folders and the web
# assets `cap sync` copies into them.
builds='dist dist-native dist-ssr build android/app/build android/build android/.gradle
android/capacitor-cordova-android-plugins/build android/app/src/main/assets/public
ios/App/App/public ios/DerivedData ios/App/build'
leftovers='test-results playwright-report blob-report playwright/.cache'
downloads=''
deps=''

# Refuse while something runs out of the project: a dev server, a build, a test run.
if [ $force = 0 ] && [ $dry = 0 ]; then
  busy=$(ps -axo pid=,command= | grep -F "$root/" | grep -v -e 'grep -F' -e '/clean.sh' || true)
  if [ -n "$busy" ]; then
    echo "Processes are running out of this project (a dev server, a build, a test run?):" >&2
    echo "$busy" | cut -c1-160 | head -10 >&2
    echo "Stop them first, or run with --force." >&2
    exit 2
  fi
fi

total=0
remove() { # path, shown as, and how to remove it if not by deleting the path
  kb=$(du -sk "$1" 2> /dev/null | cut -f1)
  total=$((total + ${kb:-0}))
  printf '%9.1f MB  %s\n' "$(echo "${kb:-0} / 1024" | bc -l)" "$2"
  [ $dry = 1 ] && return
  if [ $# -gt 2 ]; then eval "$3"; else chmod -R u+w "$1" 2> /dev/null || true; rm -rf "$1"; fi
}

# Never what git keeps, nor what it would: only what it ignores, and nothing git tracks inside it.
# Asked of the repository the path is in, so a nested repository answers for its own paths.
remove_ignored() { # path
  [ -e "$1" ] || return 0
  dir=$(dirname "$1") base=$(basename "$1")
  if ! git -C "$dir" check-ignore -q "$base" 2> /dev/null ||
    [ -n "$(git -C "$dir" ls-files -- "$base" | head -1)" ]; then
    echo "kept, not ignored by git: $1" >&2
    return 0
  fi
  remove "$1" "$1"
}

# The paths listed above; with --all also the downloads and dependencies.
patterns="$builds $leftovers"
[ $all = 1 ] && patterns="$patterns $downloads $deps"
for pattern in $patterns; do
  for path in $pattern; do remove_ignored "$path"; done
done

# Compiler caches anywhere (TypeScript's build info, Python's bytecode), and with --all every
# node_modules, wherever a package, a workspace or a nested repository keeps one.
newline='
'
found=$(find . \( -name .git -o -name node_modules -o -name '.venv*' -o -name venv \) -prune -o \
  \( -name '*.tsbuildinfo' -o -name __pycache__ \) -print)
if [ $all = 1 ]; then
  found="$found$newline$(find . -name .git -prune -o -name node_modules -type d -prune -print)"
fi
IFS=$newline
for path in $found; do remove_ignored "${path#./}"; done
unset IFS

# Xcode's build folder for the app's workspace, when Xcode built it in ~/Library rather than here.
if [ "$(uname)" = Darwin ]; then
  for folder in "$HOME"/Library/Developer/Xcode/DerivedData/*/; do
    [ -f "$folder/info.plist" ] || continue
    workspace=$(/usr/libexec/PlistBuddy -c 'Print :WorkspacePath' "$folder/info.plist" 2> /dev/null || true)
    case $workspace in "$root"/*) remove "${folder%/}" "${folder%/} (Xcode, ${workspace#"$root"/})" ;; esac
  done
fi

verb=$([ $dry = 1 ] && echo "would free" || echo "freed")
printf '%s %.1f GB\n' "$verb" "$(echo "$total / 1048576" | bc -l)"

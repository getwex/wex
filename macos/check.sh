#!/bin/bash
# The check before a merge: the tests for what this branch changed since
# main, uncommitted changes included, one build for each kind.
#   macos/check.sh         only what changed
#   macos/check.sh --all   every test: the Mac app's, the engine's, the phone package's
#
# Mac app: a changed Swift file runs the suites in test files named after it
# (VoiceWatch.swift -> VoiceWatchTests) and in the test folder named after
# its own folder (Sources/Features/Voice -> Tests/Voice). Swift that matches
# no test is still built. Engine (src/, build.zig): the engine's tests, with
# an empty filter so `zig build test` doesn't run the Mac suite again.
# Phone package (macos/LosttyRemote): its `swift test`.
# The full log of each run is kept in $TMPDIR/wex-check; the exit status is
# 1 if any part failed.
set -u
cd "$(git rev-parse --show-toplevel)" || exit 1
all=false
[ "${1:-}" = "--all" ] && all=true
logs=$(mktemp -d "${TMPDIR:-/tmp}/wex-check.XXXXXXXX") || exit 1
echo "Logs: $logs"
failed=0

xcode() {
  env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin xcodebuild -project macos/Lostty.xcodeproj \
    -scheme Lostty -configuration Debug SYMROOT="$PWD/macos/build" "$@"
}

report() { # name, log, status
  if [ "$3" -eq 0 ]; then
    echo "✓ $1"
  else
    failed=1
    echo "✘ $1 (log: $2)"
    grep -E "error:|✘ Test .* failed|Test case .* failed|failed after|error: '" "$2" | sort -u | head -15
  fi
}

if $all; then
  mac=(swift) engine=true remote=true
else
  base=$(git merge-base HEAD main)
  changed=$({ git diff --name-only "$base"; git ls-files --others --exclude-standard; } | sort -u)
  mac=() engine=false remote=false
  while IFS= read -r file; do
    case "$file" in
      macos/LosttyRemote/*) remote=true ;;
      src/* | build.zig | build.zig.zon | pkg/* | include/*) engine=true ;;
      macos/Tests/*.swift) [ -f "$file" ] && mac+=("$file") ;;
      macos/Sources/*.swift)
        mac+=(swift)
        name=$(basename "$file" .swift)
        folder=$(basename "$(dirname "$file")")
        while IFS= read -r test; do mac+=("$test"); done < <(
          find macos/Tests -name "${name}*Tests.swift"
          [ -d "macos/Tests/$folder" ] && find "macos/Tests/$folder" -maxdepth 1 -name "*.swift")
        ;;
    esac
  done <<< "$changed"
fi

if $engine; then
  macos/check-capi.py > "$logs/capi.log" 2>&1
  report "Engine functions match ghostty.h" "$logs/capi.log" $?
  zig build test -Dtest-filter="" > "$logs/engine.log" 2>&1
  report "Engine tests" "$logs/engine.log" $?
  # The Mac app links the engine this branch changed.
  [ ${#mac[@]} -gt 0 ] && macos/engine.sh > "$logs/engine-build.log" 2>&1
fi

if $remote; then
  (cd macos/LosttyRemote && swift test) > "$logs/remote.log" 2>&1
  report "Phone package tests" "$logs/remote.log" $?
fi

if [ ${#mac[@]} -gt 0 ]; then
  if $all; then
    macos/build.nu --action test > "$logs/mac.log" 2>&1
    report "Mac app tests, all" "$logs/mac.log" $?
  else
    suites=$(for file in "${mac[@]}"; do
      [ "$file" = swift ] || grep -hoE "(struct|class) [A-Za-z0-9_]+Tests\b" "$file" | awk '{print $2}'
    done | sort -u)
    if [ -z "$suites" ]; then
      xcode build > "$logs/mac.log" 2>&1
      report "Mac app builds (no tests match the change)" "$logs/mac.log" $?
    else
      args=()
      for suite in $suites; do args+=("-only-testing:LosttyTests/$suite"); done
      xcode test "${args[@]}" > "$logs/mac.log" 2>&1
      status=$?
      report "Mac app tests: $(echo $suites | wc -w | tr -d ' ') suites ($(echo $suites | tr '\n' ' ' | cut -c1-120))" "$logs/mac.log" "$status"
    fi
  fi
fi

[ ${#mac[@]} -eq 0 ] && ! $engine && ! $remote && echo "Nothing to check: no code changed since main."
exit $failed

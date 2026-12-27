#!/usr/bin/env bash
# Navigations-UI-Tests (XCUITest) auf iPhone und iPad im Simulator.
# Prüft, dass sich die Hauptansichten und die Seitenleiste öffnen lassen und die Buchungsliste scrollt.
# Verwendung: scripts/ui-nav-check.sh [iphone|ipad|both] [Testname …]
#   Testname z. B. NavigationTests/testWealthOpens
# Ergebnisse (xcresult) liegen unter build/ui-nav-check/; bei Erfolg ohne Anhänge, bei Fehlern mit Screenshot,
# Video und UI-Hierarchie. Der Build-Ordner (~1 GB) wird danach gelöscht, es sei denn KEEP_BUILD=1 gesetzt ist
# (dann sind Folgeläufe schneller). Daneben liegt je Gerät die Ausgabe von xcodebuild (<gerät>.log).
# Exit-Code: 0 = Tests liefen, keiner schlug fehl; 1 = Testfehler; 2 = Setup (xcframework, Build oder Teststart);
#   3 = kein Simulator; 4 = kein Test ausgeführt (z. B. falscher Testname). Bei „both“ gilt der kleinste Code über 0.
# In GitHub Actions (.github/workflows/ios-simulator.yml) steht das Ergebnis auch in der Zusammenfassung des Laufs.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build/ui-nav-check"
which="${1:-both}"
[ $# -ge 1 ] && shift
case "$which" in iphone|ipad|both) ;; *) echo "Verwendung: $0 [iphone|ipad|both] [Testname …]" >&2; exit 64 ;; esac
only=()
for t in "$@"; do only+=("-only-testing:GiroCrabNavigationTests/$t"); done

"$ROOT/build-xcframework.sh" --check --need-sim || { echo "xcframework passt nicht zum Core oder hat keinen iOS-Simulator-Slice: ./build-xcframework.sh (ohne --macos-only/--no-sim)" >&2; exit 2; }

udid() { # Name-Muster -> erste verfügbare Simulator-UDID
  xcrun simctl list devices available | grep -E "$1" | grep -Eo '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}' | head -1
}

device() { # UDID -> Name und Laufzeit, z. B. "iPhone 17, iOS-27-0"
  xcrun simctl list devices available -j | jq -r --arg id "$1" \
    '.devices | to_entries[] | (.key | split(".") | last) as $os | .value[] | select(.udid == $id) | "\(.name), \($os)"'
}

report() { # Zeile ausgeben, in GitHub Actions auch in die Zusammenfassung
  echo "$1"
  [ -z "${GITHUB_STEP_SUMMARY:-}" ] || printf '%s\n\n' "$1" >> "$GITHUB_STEP_SUMMARY"
}

verdict() { # <Bezeichnung> <Exit-Code von xcodebuild> -> Exit-Code nach der Liste oben
  local summary total passed failed skipped counts
  summary="$(xcrun xcresulttool get test-results summary --path "$OUT/$1.xcresult" --compact 2>/dev/null)"
  read -r total passed failed skipped <<< "$(jq -r '"\(.totalTestCount) \(.passedTests) \(.failedTests) \(.skippedTests)"' <<< "$summary" 2>/dev/null)"
  counts="${total:-0} Tests, ${passed:-0} bestanden, ${failed:-0} fehlgeschlagen, ${skipped:-0} übersprungen"
  if [ "${failed:-0}" -gt 0 ]; then
    report "$1: Testfehler – $counts"
    report "$(jq -r '.testFailures[]? | "- \(.testIdentifierString): \(.failureText)"' <<< "$summary")"
    return 1
  elif [ "$2" -ne 0 ]; then
    report "$1: Setup gescheitert, Build oder Teststart (xcodebuild: $2) – $counts"; return 2
  elif [ $(( ${total:-0} - ${skipped:-0} )) -le 0 ]; then
    report "$1: kein Test ausgeführt – $counts"; return 4
  fi
  report "$1: bestanden – $counts"
}

run() { # <Bezeichnung> <UDID>
  [ -n "$2" ] || { report "$1: kein Simulator gefunden"; return 3; }
  rm -rf "$OUT/$1.xcresult" "$OUT/$1.log"
  mkdir -p "$OUT"
  report "$1: $(device "$2")"
  xcodebuild -quiet test -project "$ROOT/GiroCrabApp/Xcode/GiroCrab.xcodeproj" \
    -scheme GiroCrabNavigationTests -destination "id=$2" \
    -derivedDataPath "$OUT/dd" -resultBundlePath "$OUT/$1.xcresult" \
    CODE_SIGNING_ALLOWED=NO ${only[@]+"${only[@]}"} 2>&1 | tee "$OUT/$1.log" | tail -n 40
  verdict "$1" "${PIPESTATUS[0]}"
}

rc=0
worst() { if [ "$1" -ne 0 ] && { [ "$rc" -eq 0 ] || [ "$1" -lt "$rc" ]; }; then rc=$1; fi; }
case "$which" in iphone|both) run iphone "$(udid '^ *iPhone ')"; worst $? ;; esac
case "$which" in ipad|both) run ipad "$(udid '^ *iPad Pro')"; worst $? ;; esac
[ "${KEEP_BUILD:-0}" = 1 ] || rm -rf "$OUT/dd"
exit $rc

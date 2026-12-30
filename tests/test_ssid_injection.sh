#!/usr/bin/env bash

source "$(dirname "$(readlink -f "$0")")/lib/testlib.sh"

tests_init "$(basename "$0")"

# The target's ESSID is chosen by whoever runs the access point. These tests
# feed hostile ESSIDs through every place where Fluxion turns the ESSID into
# shell, sed or HTML source, using code extracted from the real scripts.

CP_ATTACK="$REPO_DIR/attacks/Captive Portal/attack.sh"
AIRBASE="$REPO_DIR/lib/ap/airbase-ng.sh"
MARKER="$TEST_RUNTIME_DIR/ssid_injection_marker"

extract_function() {
  awk -v name="$1" '
    $0 ~ "^" name "\\(\\) \\{" { capture=1 }
    capture { print }
    capture && /^}/ { exit }
  ' "$2"
}

HELPERS=$(
  extract_function captive_portal_html_escape "$CP_ATTACK"
  extract_function captive_portal_sed_replacement "$CP_ATTACK"
  extract_function captive_portal_ssid_fragment "$CP_ATTACK"
  extract_function fluxion_target_normalize_SSID "$REPO_DIR/fluxion.sh"
  extract_function fluxion_target_scrub_display_field "$REPO_DIR/fluxion.sh"
)
eval "$HELPERS"

for fn in captive_portal_html_escape captive_portal_sed_replacement captive_portal_ssid_fragment fluxion_target_normalize_SSID fluxion_target_scrub_display_field; do
  if ! declare -F "$fn" >/dev/null; then
    fail "Could not load $fn from the Fluxion sources"
    finish_tests
    exit $?
  fi
done

# Each payload tries to run "touch $MARKER" in a different syntax.
PAYLOADS=(
  "\$(touch $MARKER)"
  "\`touch $MARKER\`"
  "a;touch $MARKER;#"
  "a\"; touch $MARKER; #"
  "a'; touch $MARKER; #"
  "x\\/;e touch $MARKER;#"
  "a&&touch $MARKER"
  "a|touch $MARKER"
  "a\$(touch\${IFS}$MARKER)"
)

assert_not_executed() {
  if [ -e "$MARKER" ]; then
    fail "$1"
    rm -f "$MARKER"
  else
    pass "$2"
  fi
}

echo "=== SSID Injection Test Suite ==="
echo

echo "Test 1: portal template substitution (sed) treats the SSID as text"
SED_LINE=$(grep -m1 "sed -i -e 's/\$APTargetSSID/" "$CP_ATTACK" | sed 's/^ *//; s/ {} \\;$//')
if [ -z "$SED_LINE" ]; then
  fail "Could not locate the portal template sed command"
else
  for payload in "${PAYLOADS[@]}"; do
    rm -f "$MARKER"
    template="$TEST_RUNTIME_DIR/index.html"
    printf '%s\n' '<p>$APTargetSSID</p>' >"$template"
    FluxionTargetSSID=$payload
    FluxionTargetMAC="AA:BB:CC:DD:EE:FF"
    FluxionTargetChannel="6"
    sedSSID=$(captive_portal_sed_replacement "$(captive_portal_html_escape "$FluxionTargetSSID")")
    sedMAC=$(captive_portal_sed_replacement "$(captive_portal_html_escape "$FluxionTargetMAC")")
    sedChannel=$(captive_portal_sed_replacement "$(captive_portal_html_escape "$FluxionTargetChannel")")
    eval "$SED_LINE \"\$template\"" 2>/dev/null
    assert_not_executed "sed template ran a command for SSID $payload" \
      "sed template treats SSID $payload as text"
    expected="<p>$(captive_portal_html_escape "$payload")</p>"
    assert_contains "$(cat "$template")" "$expected" \
      "sed template inserts the HTML-escaped SSID $payload verbatim"
  done
fi

echo "Test 2: HTML escaping leaves no markup characters"
escaped=$(captive_portal_html_escape "<script>alert('x')</script>&\"")
if [[ "$escaped" == *[\<\>\"\']* ]]; then
  fail "HTML escaping left markup characters: $escaped"
else
  pass "HTML escaping removes < > \" ' ($escaped)"
fi

echo "Test 3: cowpatty verification line in the authenticator script"
COWPATTY_LINE=$(grep -m1 'local -r verifiedCondition="cowpatty ' "$CP_ATTACK" | sed 's/^ *local -r //')
if [ -z "$COWPATTY_LINE" ]; then
  fail "Could not locate the cowpatty verification command"
else
  for payload in "${PAYLOADS[@]}" $'tab\there' "  spaced  " $'\xc2\x85$(touch '"$MARKER"')'; do
    rm -f "$MARKER"
    FluxionTargetSSID=$payload
    FLUXIONWorkspacePath="$TEST_RUNTIME_DIR"
    CaptivePortalHashPath="$TEST_RUNTIME_DIR/hash.cap"
    FLUXIONOutputDevice=/dev/null
    eval "$COWPATTY_LINE"
    script="$TEST_RUNTIME_DIR/authenticator.sh"
    {
      echo "cowpatty() { printf '%s' \"\$6\" > \"$TEST_RUNTIME_DIR/cowpatty_ssid\"; }"
      echo "if $verifiedCondition; then :; fi"
    } >"$script"
    rm -f "$TEST_RUNTIME_DIR/cowpatty_ssid"
    bash "$script" 2>/dev/null
    assert_not_executed "cowpatty line ran a command for SSID $payload" \
      "cowpatty line treats SSID $payload as data"
    if [ "$(cat "$TEST_RUNTIME_DIR/cowpatty_ssid" 2>/dev/null)" = "$payload" ]; then
      pass "cowpatty receives the exact SSID $payload"
    else
      fail "cowpatty did not receive the exact SSID $payload"
    fi
  done
fi

echo "Test 4: normalized SSIDs used in generated script paths are inert"
for payload in "${PAYLOADS[@]}" "Café WiFi" "../../etc/passwd"; do
  FluxionTargetSSID=$payload
  clean=$(fluxion_target_normalize_SSID)
  if [[ "$clean" =~ ^[A-Za-z0-9_-]*$ ]]; then
    pass "SSID $payload normalizes to safe name $clean"
  else
    fail "SSID $payload normalizes to unsafe name $clean"
  fi
  rm -f "$MARKER"
  printf 'cat /dev/null >> "%s/%s-AA.log"\n' "$TEST_RUNTIME_DIR" "$clean" >"$TEST_RUNTIME_DIR/paths.sh"
  bash "$TEST_RUNTIME_DIR/paths.sh" 2>/dev/null
  assert_not_executed "normalized SSID path ran a command for $payload" \
    "normalized SSID path is inert for $payload"
done
FluxionTargetSSID="MyHome-Net_5G"
assert_contains "$(fluxion_target_normalize_SSID)" "MyHome-Net_5G" \
  "A plain SSID normalizes unchanged"

echo "Test 5: airbase-ng command string"
AIRBASE_LINE=$(grep -m1 '"airbase-ng -P -e ' "$AIRBASE" | sed 's/^ *//')
if [ -z "$AIRBASE_LINE" ]; then
  fail "Could not locate the airbase-ng command"
else
  STUB_DIR="$TEST_RUNTIME_DIR/bin"
  mkdir -p "$STUB_DIR"
  printf '#!/usr/bin/env bash\nprintf "%%s" "$3" > "%s/airbase_ssid"\n' "$TEST_RUNTIME_DIR" >"$STUB_DIR/airbase-ng"
  chmod +x "$STUB_DIR/airbase-ng"
  for payload in "${PAYLOADS[@]}" "two  spaces" $'\xc2\x85$(touch '"$MARKER"')'; do
    APServiceSSID=$payload
    APServiceChannel=6
    APServiceMAC="AA:BB:CC:DD:EE:FF"
    APServiceInterface="fluxwl0"
    eval "command=$AIRBASE_LINE"

    # tmux mode: the command is written verbatim into a bash script.
    rm -f "$MARKER" "$TEST_RUNTIME_DIR/airbase_ssid"
    printf '#!/usr/bin/env bash\n%s\n' "$command" >"$TEST_RUNTIME_DIR/airbase.sh"
    PATH="$STUB_DIR:$PATH" bash "$TEST_RUNTIME_DIR/airbase.sh" 2>/dev/null
    assert_not_executed "airbase-ng script ran a command for SSID $payload" \
      "airbase-ng script treats SSID $payload as data"
    if [ "$(cat "$TEST_RUNTIME_DIR/airbase_ssid" 2>/dev/null)" = "$payload" ]; then
      pass "airbase-ng receives the exact SSID $payload"
    else
      fail "airbase-ng did not receive the exact SSID $payload"
    fi

    # Scan-only/headless mode: fluxion_window_open runs "eval $command".
    rm -f "$MARKER"
    (PATH="$STUB_DIR:$PATH"; eval $command) 2>/dev/null
    assert_not_executed "airbase-ng eval ran a command for SSID $payload" \
      "airbase-ng eval treats SSID $payload as data"
  done
fi

echo "Test 6: authenticator window SSID line (printf %q / ANSI-C quoting bypass)"
# Regression for GHSA-j9qq-2phv-jr9w: a non-printing byte (U+0085) that the
# scanner's LC_ALL=C filter misses made printf %q emit $'...', whose $(...) ran
# as root once placed inside the double quotes of the generated authenticator
# script. The SSID display line (sink A) is reproduced exactly as attack.sh
# writes it; the staticSSID value is also checked directly, which covers the
# post-auth result block (sink B) since both embed the same $staticSSID.
SSID_SHOW=$(grep -m1 'SSID ...........: $CWht%s' "$CP_ATTACK")
# Extract the REAL staticSSID assignment from attack.sh (do not hard-code the
# helper call): this way a revert of that one line to a vulnerable construction
# is caught even if the helper function still exists.
STATIC_LINE=$(grep -m1 '^ *local -r staticSSID=' "$CP_ATTACK" | sed 's/^ *local -r //')
if [ -z "$SSID_SHOW" ] || [ -z "$STATIC_LINE" ]; then
  fail "Could not locate the authenticator SSID construction/display lines"
else
  FLUXIONWorkspacePath="$TEST_RUNTIME_DIR"
  CWht=""; CClr=""
  # The fix makes staticSSID a fixed runtime file read, independent of the SSID.
  expectedSSID="\$(cat \"$TEST_RUNTIME_DIR/target_ssid.txt\")"
  for payload in "${PAYLOADS[@]}" $'\xc2\x85$(touch '"$MARKER"')' $'\x9b$(touch '"$MARKER"')' "a'\$(touch $MARKER)'" "My Home WiFi"; do
    rm -f "$MARKER"
    FluxionTargetSSID=$payload
    eval "$STATIC_LINE"          # build $staticSSID exactly as attack.sh does

    # staticSSID must be the exact inert fragment, never attacker bytes; this
    # guards every $staticSSID sink, including the post-auth result block (B).
    if [ "$staticSSID" = "$expectedSSID" ]; then
      pass "staticSSID is the exact inert file-read fragment for SSID $(printf %q "$payload")"
    else
      fail "staticSSID is not the expected inert fragment for $(printf %q "$payload"): $(printf %q "$staticSSID")"
    fi

    # Reproduce how attack.sh writes the SSID display line into the window
    # script, then run it: no command may execute and the exact SSID must show.
    window="$TEST_RUNTIME_DIR/window.sh"
    eval "echo \"$SSID_SHOW\"" >"$window"
    out=$(bash "$window" 2>/dev/null)
    assert_not_executed "authenticator SSID line ran a command for SSID $(printf %q "$payload")" \
      "authenticator SSID line treats SSID $(printf %q "$payload") as data"
    shown=${out#*: }
    if [ "$shown" = "$payload" ]; then
      pass "authenticator window shows the exact SSID $(printf %q "$payload")"
    else
      fail "authenticator window altered SSID $(printf %q "$payload") -> $(printf %q "$shown")"
    fi
  done

  # Positive control: the PRE-FIX construction MUST trip this harness, proving
  # the assertions above can actually fail (guards against a tautological test).
  rm -f "$MARKER"
  FluxionTargetSSID=$'\xc2\x85$(touch '"$MARKER"')'
  staticSSID=$(printf "%q" "$FluxionTargetSSID" | sed -r 's/\\\ / /g' | sed -r "s/\\\'/\'/g")
  eval "echo \"$SSID_SHOW\"" >"$TEST_RUNTIME_DIR/window.sh"
  bash "$TEST_RUNTIME_DIR/window.sh" >/dev/null 2>&1
  if [ -e "$MARKER" ]; then
    pass "positive control: the pre-fix construction executes the payload (harness is live)"
    rm -f "$MARKER"
  else
    fail "positive control did not reproduce the injection; Test 6 may be tautological"
  fi
fi

echo "Test 7: scan-derived display fields (vendor/encryption) are shell-safe"
# Defense in depth for GHSA-j9qq-2phv-jr9w: vendor (OUI DB) and encryption
# (airodump tokens) are embedded into generated double-quoted script source.
# fluxion_target_scrub_display_field must drop bytes that could break out.
for field in '$(touch '"$MARKER"')' '`touch '"$MARKER"')`' 'Cisco"$(touch '"$MARKER"')' $'ESC\x1b[2Jmid' 'WPA2'; do
  scrubbed=$(fluxion_target_scrub_display_field "$field")
  case "$scrubbed" in
    *'$'* | *'`'* | *'"'* | *'\'* ) fail "scrub left a shell metachar in $(printf %q "$scrubbed")" ;;
    *) pass "scrub removed shell metachars from $(printf %q "$field")" ;;
  esac
  # The scrub must also strip control bytes (e.g. the ESC in the test payloads),
  # so a surviving C0/C1 control cannot drive a terminal from a display sink.
  if printf '%s' "$scrubbed" | LC_ALL=C grep -q '[[:cntrl:]]'; then
    fail "scrub left a control byte in $(printf %q "$scrubbed")"
  else
    pass "scrub removed control bytes from $(printf %q "$field")"
  fi
  # And embedding the scrubbed value in a double-quoted generated line is inert.
  rm -f "$MARKER"
  printf 'echo "V: %s"\n' "$scrubbed" > "$TEST_RUNTIME_DIR/vendor.sh"
  bash "$TEST_RUNTIME_DIR/vendor.sh" >/dev/null 2>&1
  assert_not_executed "scrubbed field executed for $(printf %q "$field")" \
    "scrubbed field is inert in generated script for $(printf %q "$field")"
done
# A legitimate vendor name with spaces/commas/periods must survive unchanged.
legit="Samsung Electronics Co.,Ltd"
if [ "$(fluxion_target_scrub_display_field "$legit")" = "$legit" ]; then
  pass "scrub preserves a legitimate vendor name verbatim"
else
  fail "scrub altered a legitimate vendor name: $(printf %q "$(fluxion_target_scrub_display_field "$legit")")"
fi

echo "Test 8: success banner renders the SSID as data, not terminal escapes"
# Regression for the echo -e -> printf %s change in fluxion.sh: a printable SSID
# containing a backslash escape must NOT be interpreted into real control bytes.
BANNER_LINE=$(grep -m1 'Network  :.*%s.*_successSSID\|Network  :.*_successSSID' "$REPO_DIR/fluxion.sh" | sed 's/^ *//')
if [ -z "$BANNER_LINE" ]; then
  fail "Could not locate the success banner Network line"
else
  CGrn=""; CClr=""; CSWht=""   # strip colours so only payload bytes can add ESC
  _successSSID='Home\e[2J\x07Net'
  out=$(eval "$BANNER_LINE")
  if printf '%s' "$out" | grep -q $'\x1b'; then
    fail "success banner emitted a raw ESC byte from the SSID: $(printf %q "$out")"
  else
    pass "success banner treats SSID backslash sequences as literal text"
  fi
fi

echo "Test 10: target summary (fluxion_target_show) renders fields as data"
# Regression for the %b -> %s change in fluxion_target_show: an ESSID or vendor
# containing a backslash escape must not be decoded into real terminal control
# sequences. Run the risky source/extract in a subshell so it cannot disturb the
# harness; only a payload-derived ESC[2J could appear in the output.
tshow_result=$(
  source "$REPO_DIR/lib/FormatUtils.sh" 2>/dev/null
  eval "$(extract_function fluxion_target_show "$REPO_DIR/fluxion.sh")"
  declare -F fluxion_target_show >/dev/null || { echo NOLOAD; exit 0; }
  FluxionTargetChannel=6; FluxionTargetMAC="AA:BB:CC:DD:EE:FF"; FluxionTargetEncryption="WPA2"
  FluxionTargetSSID='Evil\e[2JX'; FluxionTargetMaker='Vendor\e[2JY'
  out=$(TERM=${TERM:-xterm} fluxion_target_show 2>/dev/null)
  # Guard against a vacuous pass: the function must have actually rendered the
  # payload (literally) before we can trust "no ESC" to mean anything.
  printf '%s' "$out" | grep -qF 'Evil\e[2JX' || { echo NORENDER; exit 0; }
  if printf '%s' "$out" | grep -q $'\x1b\[2J'; then echo LEAK; else echo SAFE; fi
)
case "$tshow_result" in
  SAFE)    pass "fluxion_target_show renders ESSID/vendor backslash escapes as literal text" ;;
  NOLOAD)  fail "Could not load fluxion_target_show for testing" ;;
  NORENDER) fail "fluxion_target_show did not render the payload literally (test is inconclusive)" ;;
  *)       fail "fluxion_target_show decoded a payload escape (result: ${tshow_result:-none})" ;;
esac

echo "Test 11: window titles (fluxion_window_sanitize_title) strip control bytes and keep the SSID literal"
# Regression for the WindowUtils hardening: a jammer/scanner window title embeds
# the attacker-chosen ESSID. The title must never execute, and terminal control
# bytes (ESC/BEL etc.) must be stripped before it becomes a window title/name.
wtitle_result=$(
  eval "$(extract_function fluxion_window_sanitize_title "$REPO_DIR/lib/WindowUtils.sh")"
  declare -F fluxion_window_sanitize_title >/dev/null || { echo NOLOAD; exit 0; }
  rm -f "$MARKER"
  payload=$'FLUXION AP Jammer Service [\x1b[2J\x07\xc2\x85$(touch '"$MARKER"$')FLXT]'
  out=$(fluxion_window_sanitize_title "$payload")
  [ -e "$MARKER" ] && { echo EXEC; exit 0; }
  printf '%s' "$out" | grep -qF '$(touch' || { echo NORENDER; exit 0; }
  if printf '%s' "$out" | grep -q $'[\x01-\x1f\x7f]'; then echo LEAK; else echo SAFE; fi
)
case "$wtitle_result" in
  SAFE)     pass "fluxion_window_sanitize_title strips control bytes and keeps the SSID literal" ;;
  NOLOAD)   fail "Could not load fluxion_window_sanitize_title for testing" ;;
  EXEC)     fail "window title sanitizer executed an SSID payload" ;;
  NORENDER) fail "window title sanitizer dropped the payload text (test inconclusive)" ;;
  *)        fail "window title retained a control byte (result: ${wtitle_result:-none})" ;;
esac

finish_tests
exit $?

# FLUXSCRIPT END

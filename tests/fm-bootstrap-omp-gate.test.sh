#!/usr/bin/env bash
# Behavior tests for bootstrap's no-mistakes gate agent on omp.
#
# Startup detection must speak only when omp is present and no-mistakes, left
# on `agent: auto`, has nothing runnable, or sets `agent: acp:omp` without a
# resolvable acpx or an acpx omp entry whose resolvable command gets `acp`:
# then acpx is reported missing through the ordinary MISSING/install line when
# no acpx_path names another one, or else a GATE_AGENT line names the
# consent-gated setup.
# `fm-bootstrap.sh omp-gate-setup` (also run by
# `fm-bootstrap.sh install acpx`) writes acpx's omp agent entry and
# no-mistakes' `agent: acp:omp` plus `acpx_path`, leaves every existing user
# choice untouched with a diagnostic, and converges on a rerun.
# Every case runs under a fake HOME with stub omp, acpx, no-mistakes, and npm,
# so the real ~/.acpx and ~/.no-mistakes are never read or written.
set -u

# shellcheck source=tests/lib.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

BASE_PATH=${FM_TEST_BASE_PATH:-/usr/bin:/bin:/usr/sbin:/sbin}
TMP_ROOT=$(fm_test_tmproot fm-bootstrap-omp-gate)
unset NM_HOME TMUX TMUX_PANE HERDR_ENV HERDR_PANE_ID HERDR_SESSION HERDR_SOCKET_PATH PASEO_AGENT_ID \
  CMUX_WORKSPACE_ID CMUX_SURFACE_ID CMUX_SOCKET_PATH CMUX_TAB_ID CMUX_PANEL_ID \
  HC_SCOPE HC_SESSION HC_TERMINAL_ID HC_TERMINAL_SOCKET 2>/dev/null || true
export FM_BACKEND_CMUX_BUNDLE_BIN="$TMP_ROOT/no-bundled-cmux"

JQ=$(command -v jq) || fail "jq is required"
# Every binary that could make a gate agent runnable is hidden from the
# fallback path, so a host install never decides a case.
SANS=$(fm_test_base_path_sans "$BASE_PATH" omp acpx no-mistakes npm claude codex grok \
  opencode acli pi copilot agy cursor-agent devin)

TEMPLATE='# no-mistakes global configuration
# Options: auto, claude, codex, grok, rovodev, opencode, pi, copilot, cursor, devin, acp:<target>
agent: auto

# Optional path to the user-installed acpx binary for acp:<target> agents and ACP aliases
# acpx_path: acpx

# Optional ACP target command overrides for acp:<target> agents and ACP aliases
# acp_registry_overrides:
#   local-gemini: node /opt/mock-acp-agent.mjs

agent_timeout: "30m"'

# new_case <name> [tool...]: a fresh fake HOME and fakebin holding stub omp and
# no-mistakes, real jq, and any extra stub tools named.
new_case() {
  local name=$1
  shift
  CASE="$TMP_ROOT/$name"
  FAKE_HOME="$CASE/home"
  mkdir -p "$FAKE_HOME"
  FAKEBIN=$(fm_fakebin "$CASE")
  fm_fake_exit0 "$FAKEBIN" omp no-mistakes "$@"
  ln -s "$JQ" "$FAKEBIN/jq"
  NM_CFG="$FAKE_HOME/.no-mistakes/config.yaml"
  ACPX_CFG="$FAKE_HOME/.acpx/config.json"
}

write_nm_config() {  # <content>
  mkdir -p "${NM_CFG%/*}"
  printf '%s\n' "$1" > "$NM_CFG"
}

write_acpx_config() {  # <content>
  mkdir -p "${ACPX_CFG%/*}"
  printf '%s\n' "$1" > "$ACPX_CFG"
}

# The gate lines a detect-only local bootstrap pass prints.
gate_detect() {
  HOME="$FAKE_HOME" PATH="$FAKEBIN:$SANS" FM_HOME="$CASE/fmhome" FM_ROOT_OVERRIDE="$CASE/fmhome" \
    FM_BOOTSTRAP_DETECT_ONLY=1 FM_BOOTSTRAP_NETWORK=skip "$ROOT/bin/fm-bootstrap.sh" 2>&1 \
    | grep -E '^(GATE_AGENT|MISSING: acpx)' || true
}

gate_bootstrap() {  # <args...>: run bootstrap with stdout+stderr; status in RC
  OUT=$(HOME="$FAKE_HOME" PATH="$FAKEBIN:$SANS" FM_HOME="$CASE/fmhome" FM_ROOT_OVERRIDE="$CASE/fmhome" \
    "$ROOT/bin/fm-bootstrap.sh" "$@" 2>&1)
  RC=$?
}

fingerprint() {  # every file under the fake HOME with its checksum
  (cd "$FAKE_HOME" && find . -type f | LC_ALL=C sort | while IFS= read -r f; do
    printf '%s %s\n' "$(cksum < "$f")" "$f"
  done)
}

MISSING_ACPX='MISSING: acpx (install: npm install -g acpx@latest  # then bin/fm-bootstrap.sh omp-gate-setup points no-mistakes gates at omp)'
GATE_LINE='GATE_AGENT: no-mistakes has no runnable gate agent; omp can run its gates through acpx (setup: bin/fm-bootstrap.sh omp-gate-setup)'

test_detection_fires_only_without_a_runnable_gate_agent() {
  local n=0 label tools config expect out
  while IFS='^' read -r label tools config expect; do
    [ -n "$label" ] || continue
    n=$((n + 1))
    # shellcheck disable=SC2086 # tools is a deliberate word list.
    new_case "detect-$n" $tools
    case "$config" in
      none) ;;
      template) write_nm_config "$TEMPLATE" ;;
      override) write_nm_config "$TEMPLATE"$'\nagent_path_override:\n  claude: '"$FAKEBIN/my-claude" ;;
      acp-omp-entry)
        write_nm_config "agent: acp:omp"
        write_acpx_config '{"agents":{"omp":{"argv":["'"$FAKEBIN"'/omp","acp"]}}}'
        ;;
      acp-omp-bare-entry)
        write_nm_config "agent: acp:omp"
        write_acpx_config '{"agents":{"omp":{"argv":["'"$FAKEBIN"'/omp"]}}}'
        ;;
      acp-omp-path-entry)
        write_nm_config "agent: acp:omp"
        write_acpx_config '{"agents":{"omp":{"argv":["omp","acp","--some-flag"]}}}'
        ;;
      acp-omp-gone-entry)
        write_nm_config "agent: acp:omp"
        write_acpx_config '{"agents":{"omp":{"argv":["/nonexistent/omp","acp"]}}}'
        ;;
      *) write_nm_config "$(printf '%b' "$config")" ;;
    esac
    if [ "$config" = override ]; then
      fm_fake_exit0 "$FAKEBIN" my-claude
    fi
    if [ "$tools" = no-omp ]; then
      rm -f "$FAKEBIN/omp" "$FAKEBIN/no-omp"
    fi
    out=$(gate_detect)
    case "$expect" in
      missing) assert_equals "$MISSING_ACPX" "$out" "$label" ;;
      gate) assert_equals "$GATE_LINE" "$out" "$label" ;;
      silent) assert_equals "" "$out" "$label" ;;
    esac
  done <<'ROWS'
omp without acpx or any agent reports acpx missing^^template^missing
omp with acpx and agent auto names the setup^acpx^template^gate
an absent no-mistakes config means auto^acpx^none^gate
a native agent on PATH keeps detection silent^acpx claude^template^silent
a native agent named by agent_path_override keeps detection silent^acpx^override^silent
an ACP alias with acpx keeps detection silent^acpx cursor-agent^template^silent
no omp keeps detection silent^no-omp^template^silent
an explicitly chosen agent keeps detection silent^acpx^agent: codex^silent
an agent fallback list keeps detection silent^^agent:\n  - codex\n  - grok^silent
a native agent on PATH keeps an acp:omp gap reported^acpx claude^agent: acp:omp^gate
acp:omp without the acpx omp entry names the setup^acpx^agent: acp:omp^gate
acp:omp with an acpx omp entry lacking acp names the setup^acpx^acp-omp-bare-entry^gate
acp:omp without acpx reports acpx missing^^agent: acp:omp^missing
acp:omp with an acpx omp entry whose command does not resolve names the setup^acpx^acp-omp-gone-entry^gate
acp:omp with an unresolvable acpx_path and acpx on PATH names the setup^acpx^agent: acp:omp\nacpx_path: /nonexistent/acpx^gate
acp:omp with an unresolvable acpx_path and no acpx names the setup^^agent: acp:omp\nacpx_path: /nonexistent/acpx^gate
auto with an unresolvable acpx_path and acpx on PATH names the setup^acpx^agent: auto\nacpx_path: /nonexistent/acpx^gate
acp:omp with acpx and the acpx omp entry keeps detection silent^acpx^acp-omp-entry^silent
acp:omp with a working PATH-relative acpx omp entry keeps detection silent^acpx^acp-omp-path-entry^silent
ROWS
  pass "omp gate detection speaks only when omp is present and no-mistakes has no runnable gate agent"
}

test_setup_writes_exact_entries_and_converges() {
  local want_nm before after backups
  new_case setup-merge acpx
  write_nm_config "$TEMPLATE"
  write_acpx_config '{"defaultAgent":"gemini","agents":{"gemini":{"argv":["gemini","--acp"]}}}'
  gate_bootstrap omp-gate-setup
  expect_code 0 "$RC" "setup on an auto config with no conflicts: $OUT"
  assert_equals "$(printf '%s' '{"agents":{"gemini":{"argv":["gemini","--acp"]},"omp":{"argv":["'"$FAKEBIN"'/omp","acp"]}},"defaultAgent":"gemini"}')" \
    "$(jq -cS . "$ACPX_CFG")" "setup must add agents.omp and keep every other acpx entry"
  want_nm=${TEMPLATE/agent: auto/agent: acp:omp}
  want_nm=${want_nm/'# acpx_path: acpx'/"# acpx_path: acpx"$'\n'"acpx_path: $FAKEBIN/acpx"}
  assert_equals "$want_nm" "$(cat "$NM_CFG")" "setup must change only agent and add acpx_path"
  backups=$(find "$FAKE_HOME" -name '*.fm-backup-*' | LC_ALL=C sort)
  [ "$(printf '%s\n' "$backups" | grep -c .)" -eq 2 ] || fail "setup must back up both edited files (got: $backups)"
  cmp -s "$(printf '%s\n' "$backups" | grep config.yaml)" <(printf '%s\n' "$TEMPLATE") \
    || fail "the no-mistakes backup must hold the original config"
  assert_contains "$OUT" "backup: " "setup must name its backups"

  before=$(fingerprint)
  gate_bootstrap omp-gate-setup
  expect_code 0 "$RC" "a repeated setup: $OUT"
  assert_contains "$OUT" "BOOTSTRAP_INFO: omp gate setup: already configured" "a repeated setup must report convergence"
  after=$(fingerprint)
  assert_equals "$before" "$after" "a repeated setup must write nothing, backups included"
  assert_equals "" "$(gate_detect)" "detection must be silent once setup ran"

  new_case setup-fresh acpx
  gate_bootstrap omp-gate-setup
  expect_code 0 "$RC" "setup with no config files: $OUT"
  assert_equals '{"agents":{"omp":{"argv":["'"$FAKEBIN"'/omp","acp"]}}}' "$(jq -c . "$ACPX_CFG")" \
    "a fresh acpx config must hold exactly the omp agent entry"
  assert_equals "agent: acp:omp"$'\n'"acpx_path: $FAKEBIN/acpx" "$(cat "$NM_CFG")" \
    "a fresh no-mistakes config must hold exactly agent and acpx_path"
  pass "omp gate setup writes the exact entries, backs up edits, and converges on a rerun"
}

test_setup_writes_through_symlinked_configs() {
  local dots
  new_case symlinked acpx
  dots="$CASE/dotfiles"
  mkdir -p "$dots" "${NM_CFG%/*}" "${ACPX_CFG%/*}"
  printf '%s\n' "$TEMPLATE" > "$dots/nm.yaml"
  ln -s "$dots/nm.yaml" "$NM_CFG"
  ln -s ../../dotfiles/acpx.json "$ACPX_CFG"
  gate_bootstrap omp-gate-setup
  expect_code 0 "$RC" "setup through symlinked configs: $OUT"
  [ -L "$NM_CFG" ] && [ -L "$ACPX_CFG" ] || fail "setup must keep both config symlinks"
  assert_contains "$(cat "$dots/nm.yaml")" "agent: acp:omp" "the no-mistakes link target must receive the edit"
  assert_equals '{"agents":{"omp":{"argv":["'"$FAKEBIN"'/omp","acp"]}}}' "$(jq -c . "$dots/acpx.json")" \
    "a dangling acpx link must be written at its target"

  new_case symlink-loop acpx
  mkdir -p "${NM_CFG%/*}"
  ln -s config.yaml "$NM_CFG"
  gate_bootstrap omp-gate-setup
  expect_code 1 "$RC" "setup through a looping symlink: $OUT"
  assert_contains "$OUT" "could not write $NM_CFG" "an unresolvable link must be reported"
  [ -L "$NM_CFG" ] || fail "an unresolvable link must be left in place"
  pass "omp gate setup writes through symlinked configs and keeps the links"
}

test_setup_leaves_user_choices_untouched() {
  local n=0 label nm acpx expect before
  while IFS='^' read -r label nm acpx expect; do
    [ -n "$label" ] || continue
    n=$((n + 1))
    new_case "conflict-$n" acpx
    case "$nm" in
      template) write_nm_config "$TEMPLATE" ;;
      *) write_nm_config "$(printf '%b' "$nm")" ;;
    esac
    [ "$acpx" = - ] || write_acpx_config "$acpx"
    before=$(fingerprint)
    gate_bootstrap omp-gate-setup
    expect_code 1 "$RC" "$label"
    assert_contains "$OUT" "${expect//@CFG@/$NM_CFG}" "$label"
    assert_equals "$before" "$(fingerprint)" "$label: files must be left untouched"
  done <<'ROWS'
a user-chosen agent^agent: claude^-^GATE_AGENT: @CFG@ sets agent: claude; left untouched
a user-chosen acpx omp entry^template^{"agents":{"omp":{"argv":["omp"]}}}^already defines agents.omp as {"argv":["omp"]}; left untouched
a user acpx omp entry whose command does not resolve^template^{"agents":{"omp":{"argv":["/nonexistent/omp","acp"]}}}^already defines agents.omp as {"argv":["/nonexistent/omp","acp"]}; left untouched
an acp_registry_overrides omp entry is the disable_project_settings trap^agent: acp:omp\nacp_registry_overrides:\n  omp: /opt/omp acp^-^sets acp_registry_overrides.omp (/opt/omp acp); left untouched - with it, no-mistakes refuses every repository with disable_project_settings: true
an unresolvable user acpx_path^agent: auto\nacpx_path: /nonexistent/acpx^-^sets acpx_path: /nonexistent/acpx, which does not resolve to an executable; left untouched
a malformed acpx config^template^{"agents": [^is not one JSON object with an agents map; left untouched
ROWS
  pass "omp gate setup reports every existing user choice and leaves both files untouched"
}

test_setup_keeps_a_user_acpx_path_and_skips_native_homes() {
  new_case keep-acpx-path
  fm_fake_exit0 "$CASE" my-acpx
  write_nm_config "agent: auto"$'\n'"acpx_path: $CASE/my-acpx"
  gate_bootstrap omp-gate-setup
  expect_code 0 "$RC" "setup with a resolvable user acpx_path: $OUT"
  assert_equals "agent: acp:omp"$'\n'"acpx_path: $CASE/my-acpx" "$(cat "$NM_CFG")" \
    "a resolvable user acpx_path must be kept and none added"

  new_case empty-acpx-path acpx
  write_nm_config "$TEMPLATE"$'\nacpx_path: ""'
  gate_bootstrap omp-gate-setup
  expect_code 0 "$RC" "setup with an empty acpx_path: $OUT"
  assert_equals "${TEMPLATE/agent: auto/agent: acp:omp}"$'\n'"acpx_path: $FAKEBIN/acpx" "$(cat "$NM_CFG")" \
    "an empty acpx_path must be filled in place, never duplicated"

  new_case native-home acpx claude
  write_nm_config "$TEMPLATE"
  gate_bootstrap omp-gate-setup
  expect_code 0 "$RC" "setup with a native agent: $OUT"
  assert_contains "$OUT" "no-mistakes already resolves gate agent claude; nothing changed" \
    "setup must not replace a runnable native agent"
  assert_equals "$TEMPLATE" "$(cat "$NM_CFG")" "a native home's config must be untouched"
  [ ! -e "$ACPX_CFG" ] || fail "a native home must not gain an acpx config"

  new_case no-acpx
  write_nm_config "$TEMPLATE"
  gate_bootstrap omp-gate-setup
  expect_code 1 "$RC" "setup without acpx"
  assert_equals "$MISSING_ACPX" "$OUT" "setup without acpx must report it missing"
  assert_equals "$TEMPLATE" "$(cat "$NM_CFG")" "setup without acpx must write nothing"
  pass "omp gate setup keeps a user acpx_path, fills an empty one, skips native homes, and needs acpx"
}

test_setup_keeps_a_working_user_acpx_omp_entry() {
  local entry='{"agents":{"omp":{"argv":["omp","acp","--some-flag"]}}}'
  new_case working-entry acpx
  write_nm_config "$TEMPLATE"
  write_acpx_config "$entry"
  assert_equals "$GATE_LINE" "$(gate_detect)" "auto with nothing runnable must still name the setup"
  gate_bootstrap omp-gate-setup
  expect_code 0 "$RC" "setup with a working user acpx omp entry: $OUT"
  assert_equals "$entry" "$(cat "$ACPX_CFG")" "a working user acpx omp entry must be left byte for byte"
  assert_equals "agent: acp:omp" "$(grep '^agent:' "$NM_CFG")" "setup must still point no-mistakes at acp:omp"
  assert_equals "acpx_path: $FAKEBIN/acpx" "$(grep '^acpx_path:' "$NM_CFG")" "setup must still add acpx_path"
  assert_equals "" "$(gate_detect)" "detection must be silent once setup kept the working entry"
  gate_bootstrap omp-gate-setup
  expect_code 0 "$RC" "a repeated setup with a working user entry: $OUT"
  assert_contains "$OUT" "already configured (agent: acp:omp through $FAKEBIN/acpx, acpx agents.omp launches omp acp --some-flag)" \
    "convergence must name the launch the user entry runs"
  pass "omp gate setup keeps a working user acpx omp entry and still sets agent and acpx_path"
}

test_consented_acpx_install_runs_setup() {
  new_case install
  cat > "$FAKEBIN/npm" <<SH
#!/usr/bin/env bash
[ "\$*" = "install -g acpx@latest" ] || exit 3
printf '#!/bin/sh\nexit 0\n' > '$FAKEBIN/acpx'
chmod +x '$FAKEBIN/acpx'
SH
  chmod +x "$FAKEBIN/npm"
  write_nm_config "$TEMPLATE"
  assert_equals "$MISSING_ACPX" "$(gate_detect)" "detection must offer the acpx install first"
  gate_bootstrap install acpx
  expect_code 0 "$RC" "install acpx: $OUT"
  assert_contains "$OUT" "installing acpx: npm install -g acpx@latest" "the install must run only npm's command"
  assert_equals '{"agents":{"omp":{"argv":["'"$FAKEBIN"'/omp","acp"]}}}' "$(jq -c . "$ACPX_CFG")" \
    "the consented install must write the acpx omp entry"
  assert_contains "$(cat "$NM_CFG")" "agent: acp:omp" "the consented install must point no-mistakes at acp:omp"
  assert_equals "" "$(gate_detect)" "detection must be silent after the consented install"
  pass "a consented acpx install configures the omp gate"
}

fm_test_run \
  test_detection_fires_only_without_a_runnable_gate_agent \
  test_setup_writes_exact_entries_and_converges \
  test_setup_writes_through_symlinked_configs \
  test_setup_leaves_user_choices_untouched \
  test_setup_keeps_a_user_acpx_path_and_skips_native_homes \
  test_setup_keeps_a_working_user_acpx_omp_entry \
  test_consented_acpx_install_runs_setup

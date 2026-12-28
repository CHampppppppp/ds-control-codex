#!/bin/bash
# AC-RED: the design §10 eight-step demo of the Agent CLI, end to end — the real `dsctl` against the App's real store,
# tool service and file watcher (run headless by the AgentCLIDemoHost test, with a fake controller) in a temporary
# folder. Never touches ~/.config/ds-pad, the real Agent Skill folders or a running DS Control.
#
#   scripts/agent-cli-demo.sh
#
# Needs only what the repository already uses (swift, plutil). Exit 0 when every step did what §10 says.
set -u
cd "$(dirname "$0")/.."
DEMO="$(mktemp -d -t ds-agent-cli-demo)"
HOST_LOG="$DEMO/host.log"
fail=0
cleanup() { touch "$DEMO/stop"; [ -n "${HOST:-}" ] && wait "$HOST" 2>/dev/null; rm -rf "$DEMO"; }
trap cleanup EXIT INT TERM

say()   { printf '\n\033[1m%s\033[0m\n' "$*"; }
check() { if eval "$2"; then echo "  ✓ $1"; else echo "  ✗ $1"; fail=1; fi; }
# json KEY.PATH < reply — one value from a reply (plutil reads JSON).
json()  { plutil -extract "$1" raw -o - - 2>/dev/null; }

echo "building…"
swift build --build-tests >/dev/null || { echo "build failed"; exit 1; }
DSCTL="$(swift build --show-bin-path)/dsctl"
DS_AGENT_CLI_DEMO_DIR="$DEMO" swift test --skip-build --filter AgentCLIDemoHost >"$HOST_LOG" 2>&1 &
HOST=$!
for _ in $(seq 1 300); do [ -f "$DEMO/ready.json" ] && break; sleep 0.1; done
[ -f "$DEMO/ready.json" ] || { echo "the demo host did not start"; cat "$HOST_LOG"; exit 1; }
SOCKET=$(json socket < "$DEMO/ready.json"); CONFIG=$(json config < "$DEMO/ready.json"); HOMEDIR=$(json home < "$DEMO/ready.json")
# Every write carries an op id (AC-POLISH): a fresh one unless the step gives its own (step 4 reuses step 2's). Steps run in `$(…)`, so a counter would not survive: uuidgen.
dsctl() {
  local extra=()
  case "${1:-}" in commit|set|unset|add|remove|rename|reset|revert)
    case " $* " in *" --op-id "*) ;; *) extra=(--op-id "demo-$(uuidgen)") ;; esac ;;
  esac
  DS_CONTROL_TOOL_SOCKET="$SOCKET" HOME="$HOMEDIR" "$DSCTL" "$@" ${extra[@]+"${extra[@]}"}
}
echo "temporary config: $CONFIG"

say "1. 查询当前版本"
r=$(dsctl status); echo "  $r" | cut -c1-200
V1=$(echo "$r" | json version)
check "the App answers (source app)" '[ "$(echo "$r" | json source)" = app ]'
check "a version" '[ -n "$V1" ]'

say "2. 合法改动提交，App 热加载"
r=$(dsctl set setting:light.brightness 0.35 --base "$V1" --op-id demo-2); echo "  $r" | cut -c1-200
V2=$(echo "$r" | json version); V2A=$V2
check "ok" '[ "$(echo "$r" | json ok)" = true ]'
check "loaded" '[ "$(echo "$r" | json loaded)" = true ]'
check "the running version is the new one" '[ "$(dsctl status | json version)" = "$V2" ] && [ "$V2" != "$V1" ]'
r=$(dsctl add profile com.apple.Safari '{}' --base "$V2"); V2=$(echo "$r" | json version)
check "an App's own Profile added (for step 8)" '[ "$(echo "$r" | json ok)" = true ]'

say "3. 非法改动被拒绝，版本不变"
r=$(dsctl set global '{"hold:options":"copy"}' --field triggers --base "$V2"); echo "  $r" | cut -c1-200
check "refused" '[ "$(echo "$r" | json ok)" = false ]'
check "code BINDING_CONFLICT" '[ "$(echo "$r" | json code)" = BINDING_CONFLICT ]'
check "version unchanged" '[ "$(dsctl status | json version)" = "$V2" ]'

say "4. 过期 base 被拒绝；重复 opId 返回同一结果"
r=$(dsctl set setting:light.brightness 0.5 --base "$V1"); echo "  $r" | cut -c1-200
check "stale base: STALE" '[ "$(echo "$r" | json code)" = STALE ]'
r=$(dsctl set setting:light.brightness 0.35 --base "$V1" --op-id demo-2); echo "  $r" | cut -c1-200
check "same op id: duplicate" '[ "$(echo "$r" | json duplicate)" = true ]'
check "same op id: the version step 2 made, not a second commit" '[ "$(echo "$r" | json made)" = "$V2A" ]'
check "nothing changed" '[ "$(dsctl status | json version)" = "$V2" ]'

say "5. revert 到旧版本"
r=$(dsctl revert "$V1" --base "$V2"); echo "  $r" | cut -c1-200
V5=$(echo "$r" | json version)
check "ok" '[ "$(echo "$r" | json ok)" = true ]'
check "the content is the old version's (diff empty)" '[ "$(dsctl diff "$V1" current | json diff | tr -d "[:space:]")" = "" ] || [ "$(dsctl diff "$V1" current | plutil -extract diff json -o - - | tr -d "[:space:]")" = "[]" ]'

say "6. 往 config.json 写有键位冲突的内容：App 不加载、有提示、诊断给出原因"
cp "$CONFIG" "$DEMO/good.json"
printf '{"schemaVersion":1,"triggers":{"hold:options":"copy"}}' > "$CONFIG.tmp" && mv "$CONFIG.tmp" "$CONFIG"
sleep 2
r=$(dsctl status); echo "  $r" | cut -c1-300
check "not loaded (version unchanged)" '[ "$(echo "$r" | json version)" = "$V5" ]'
check "status says the outside change was refused" '[ "$(echo "$r" | json lastExternalChange.accepted)" = false ]'
check "with a reason" '[ -n "$(echo "$r" | plutil -extract lastExternalChange.problems.0 json -o - - 2>/dev/null)" ]'

say "7. 合格的手改：App 加载，历史里多一条 actor=file"
sed 's/"brightness" : [0-9.]*/"brightness" : 0.6/' "$DEMO/good.json" > "$CONFIG.tmp"
grep -q '"brightness" : 0.6' "$CONFIG.tmp" || printf '{"schemaVersion":1,"light":{"brightness":0.6},"apps":{"com.apple.Safari":{}}}' > "$CONFIG.tmp"
mv "$CONFIG.tmp" "$CONFIG"
sleep 2
r=$(dsctl status); V7=$(echo "$r" | json version)
check "loaded (a new version)" '[ "$V7" != "$V5" ] && [ "$(echo "$r" | json lastExternalChange.accepted)" = true ]'
r=$(dsctl log --limit 1); echo "  $r" | cut -c1-200
check "the newest history line is actor=file" '[ "$(echo "$r" | json entries.0.actor)" = file ] || [ "$(echo "$r" | json log.0.actor)" = file ]'

say "8. 按块恢复默认，App 专属 Profile 还在"
r=$(dsctl reset light --base "$V7"); echo "  $r" | cut -c1-200
check "ok" '[ "$(echo "$r" | json ok)" = true ]'
check "the Safari Profile is still there" '[ "$(dsctl show profile:com.apple.Safari | json ok)" = true ]'

touch "$DEMO/stop"; wait "$HOST" 2>/dev/null; HOST=
echo
if [ $fail = 0 ]; then echo "every step did what design §10 says"; else echo "some steps did not (✗ above)"; fi
exit $fail

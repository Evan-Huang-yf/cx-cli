#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TEST_ROOT=$(mktemp -d)
trap 'rm -rf "$TEST_ROOT"' EXIT

export HOME="$TEST_ROOT/home"
export CODEX_HOME="$HOME/.codex"
mkdir -p "$CODEX_HOME/sessions/2026/01/01" "$HOME/.cx-profiles" "$TEST_ROOT/bin"

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

assert_eq() {
    [ "$1" = "$2" ] || fail "expected '$2', got '$1'"
}

python3 - "$HOME" <<'PY'
import json
import sqlite3
import sys
from pathlib import Path

home = Path(sys.argv[1])
codex = home / '.codex'
profiles = {
    'active': 'relay-a',
    'profiles': {
        'relay-a': {'url': 'http://127.0.0.1:18081/v1', 'key': 'key-a', 'wire_api': 'responses'},
        'relay-b': {'url': 'http://127.0.0.1:18082/v1', 'key': 'key-b', 'wire_api': 'responses'},
    },
}
(home / '.cx-profiles' / 'profiles.json').write_text(json.dumps(profiles), encoding='utf-8')
(codex / 'config.toml').write_text('''model = "test-model"
model_provider = "cx"

[model_providers.cx]
name = "cx"
base_url = "http://127.0.0.1:18081/v1"
wire_api = "responses"
requires_openai_auth = true
''', encoding='utf-8')
(codex / 'auth.json').write_text(json.dumps({'OPENAI_API_KEY': 'global-key', 'auth_mode': 'apikey'}), encoding='utf-8')

session_dir = codex / 'sessions' / '2026' / '01' / '01'
rows = [
    ('00000000-0000-0000-0000-000000000001', 'openai'),
    ('00000000-0000-0000-0000-000000000002', 'relay-a'),
    ('00000000-0000-0000-0000-000000000003', 'cx'),
]
for thread_id, provider in rows:
    path = session_dir / f'rollout-2026-01-01T00-00-00-{thread_id}.jsonl'
    events = [
        {'type': 'session_meta', 'payload': {'id': thread_id, 'model_provider': provider, 'cwd': '/tmp'}},
        {'type': 'event_msg', 'payload': {'type': 'user_message', 'message': 'keep me'}},
    ]
    path.write_text(''.join(json.dumps(event) + '\n' for event in events), encoding='utf-8')

db = sqlite3.connect(codex / 'state_5.sqlite')
db.execute('create table threads (id text primary key, model_provider text not null, archived integer not null default 0)')
db.executemany('insert into threads(id, model_provider) values (?, ?)', rows)
db.commit()
db.close()
PY

"$ROOT/cx" sync-history --quiet
doctor_output=$("$ROOT/cx" doctor)
rg -q 'rollout/SQLite 一致：3 条，provider=cx' <<< "$doctor_output"

python3 - "$CODEX_HOME" <<'PY'
import json
import sqlite3
import sys
from pathlib import Path

home = Path(sys.argv[1])
files = list((home / 'sessions').rglob('*.jsonl'))
assert len(files) == 3
for path in files:
    lines = path.read_text(encoding='utf-8').splitlines()
    meta = json.loads(lines[0])
    assert meta['payload']['model_provider'] == 'cx'
    assert json.loads(lines[1])['payload']['message'] == 'keep me'
db = sqlite3.connect(home / 'state_5.sqlite')
assert db.execute('select distinct model_provider from threads').fetchall() == [('cx',)]
db.close()
PY

manifest_count=$(find "$HOME/.cx-profiles/history-provider-backups" -type f | wc -l | tr -d ' ')
"$ROOT/cx" sync-history --quiet
assert_eq "$(find "$HOME/.cx-profiles/history-provider-backups" -type f | wc -l | tr -d ' ')" "$manifest_count"

# A rollout held open by a Codex-like process must not be atomically replaced.
OPEN_ROLLOUT="$CODEX_HOME/sessions/2026/01/01/rollout-2026-01-01T00-00-00-00000000-0000-0000-0000-000000000001.jsonl"
python3 - "$OPEN_ROLLOUT" "$CODEX_HOME/state_5.sqlite" <<'PY'
import json
import sqlite3
import sys
from pathlib import Path

path = Path(sys.argv[1])
lines = path.read_text(encoding='utf-8').splitlines()
meta = json.loads(lines[0])
meta['payload']['model_provider'] = 'legacy'
lines[0] = json.dumps(meta)
path.write_text('\n'.join(lines) + '\n', encoding='utf-8')
db = sqlite3.connect(sys.argv[2])
db.execute('update threads set model_provider="legacy" where id=?', (meta['payload']['id'],))
db.commit()
db.close()
PY
bash -c 'exec -a codex-test-holder tail -f "$1" >/dev/null' _ "$OPEN_ROLLOUT" &
holder=$!
sleep 0.2
"$ROOT/cx" sync-history --quiet
assert_eq "$(jq -r 'select(.type == "session_meta") | .payload.model_provider' "$OPEN_ROLLOUT")" "legacy"
kill "$holder"
wait "$holder" 2>/dev/null || true
"$ROOT/cx" sync-history --quiet
assert_eq "$(jq -r 'select(.type == "session_meta") | .payload.model_provider' "$OPEN_ROLLOUT")" "cx"

# Capture Codex argv/env to verify per-process provider isolation.
cat > "$TEST_ROOT/bin/codex" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "${CX_ACTIVE_PROFILE:-}" > "$HOME/captured-profile"
printf '%s\n' "${CX_PROFILE_API_KEY:-}" > "$HOME/captured-key"
printf '%s\n' "$@" > "$HOME/captured-args"
SH
chmod +x "$TEST_ROOT/bin/codex"

config_hash=$(sha256sum "$CODEX_HOME/config.toml" | cut -d' ' -f1)
auth_hash=$(sha256sum "$CODEX_HOME/auth.json" | cut -d' ' -f1)
"$ROOT/cx" exec relay-a -- "$TEST_ROOT/bin/codex" doctor >/dev/null
assert_eq "$(<"$HOME/captured-profile")" "relay-a"
assert_eq "$(<"$HOME/captured-key")" "key-a"
rg -q 'model_provider="cx"' "$HOME/captured-args"
rg -q 'base_url = "http://127.0.0.1:18081/v1"' "$HOME/captured-args"
assert_eq "$(sha256sum "$CODEX_HOME/config.toml" | cut -d' ' -f1)" "$config_hash"
assert_eq "$(sha256sum "$CODEX_HOME/auth.json" | cut -d' ' -f1)" "$auth_hash"

"$ROOT/cx" exec relay-a -- "$TEST_ROOT/bin/codex" resume >/dev/null
rg -q '^resume$' "$HOME/captured-args"
rg -q '^--all$' "$HOME/captured-args"

CODEX_BIN="$TEST_ROOT/bin/codex" "$ROOT/cx" run relay-b --resume -- --include-non-interactive >/dev/null
assert_eq "$(<"$HOME/captured-profile")" "relay-b"
assert_eq "$(<"$HOME/captured-key")" "key-b"
rg -q '^resume$' "$HOME/captured-args"
rg -q '^--all$' "$HOME/captured-args"
rg -q '^--include-non-interactive$' "$HOME/captured-args"

cat > "$HOME/.bashrc" <<'RC'

# cx-cli: Codex 中转站切换工具
[ -f "$HOME/.cx-profiles/env.sh" ] && source "$HOME/.cx-profiles/env.sh"
[ -f "$HOME/.bash_completion.d/cx" ] && source "$HOME/.bash_completion.d/cx"
cx() {
    command cx "$@"
    local ret=$?
    return $ret
}
RC
SHELL=/bin/bash "$ROOT/install.sh" >/dev/null
[ -x "$HOME/.local/bin/cx" ] || fail "installer did not install cx"
[ -f "$HOME/.cx-profiles/shell-wrapper.sh" ] || fail "installer did not install shell wrapper"
rg -q 'shell-wrapper\.sh' "$HOME/.bashrc"
assert_eq "$(rg -c '# cx-cli: Codex 中转站切换工具' "$HOME/.bashrc")" "1"
if rg -q '^cx\(\)' "$HOME/.bashrc"; then
    fail "installer left a legacy inline wrapper"
fi

# Uninstall removes the current source hook and legacy inline wrapper blocks.
cat >> "$HOME/.bashrc" <<'RC'

# cx-cli: Codex 中转站切换工具
[ -f "$HOME/.cx-profiles/env.sh" ] && source "$HOME/.cx-profiles/env.sh"
[ -f "$HOME/.bash_completion.d/cx" ] && source "$HOME/.bash_completion.d/cx"
cx() {
    command cx "$@"
    local ret=$?
    return $ret
}
RC
HOME="$HOME" "$ROOT/uninstall.sh" >/dev/null
if rg -q '# cx-cli: Codex 中转站切换工具|shell-wrapper\.sh|^cx\(\)' "$HOME/.bashrc"; then
    fail "uninstaller left a cx wrapper block"
fi

echo "PASS"

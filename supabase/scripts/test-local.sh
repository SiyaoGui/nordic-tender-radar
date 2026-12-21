#!/usr/bin/env bash
# 在一个临时 Postgres（带 PostGIS、pgTAP）上跑全部迁移和数据库测试。云端是 17，CI 也用 17；本地 16 或 17 都行。
# 需要：postgresql-N、postgresql-N-postgis-3、postgresql-N-pgtap。
# 用 Supabase CLI 的话可以直接 `supabase start && supabase test db`，测试文件兼容。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PGBIN="${PGBIN:-$(ls -d /usr/lib/postgresql/*/bin | sort -V | tail -1)}"
PORT="${PGPORT_TEST:-54329}"
WORK="$(mktemp -d)"
chmod 777 "$WORK"
AS=()
if [ "$(id -u)" = 0 ]; then AS=(runuser -u postgres --); fi

cleanup() { "${AS[@]}" "$PGBIN/pg_ctl" -D "$WORK/data" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$WORK"; }
trap cleanup EXIT

"${AS[@]}" "$PGBIN/initdb" -D "$WORK/data" -U postgres -A trust --locale=C.UTF-8 >/dev/null
"${AS[@]}" "$PGBIN/pg_ctl" -D "$WORK/data" -o "-p $PORT -k $WORK -c listen_addresses='' -c wal_level=logical" -l "$WORK/log" -w start >/dev/null

PSQL=(psql -h "$WORK" -p "$PORT" -U postgres -d postgres -v ON_ERROR_STOP=1 -q -X)
"${PSQL[@]}" -f "$ROOT/tests/bootstrap/supabase_stub.sql"
for f in "$ROOT"/migrations/*.sql; do
  echo "迁移 $(basename "$f")"
  "${PSQL[@]}" -f "$f"
done
"${PSQL[@]}" -c "create extension if not exists pgtap with schema extensions" -c "grant execute on all functions in schema extensions to public"

if [ -n "${SCHEMA_OUT:-}" ]; then
  { echo "# 表结构"; echo; echo "由 \`SCHEMA_OUT=supabase/SCHEMA.md pnpm db:test\` 从迁移后的数据库生成，不手改。"; echo;
    "${PSQL[@]}" -t -A -f "$ROOT/scripts/schema-md.sql"; } > "$SCHEMA_OUT"
  echo "表结构写到 $SCHEMA_OUT"
fi

fail=0
for t in "$ROOT"/tests/database/*.test.sql; do
  out="$("${PSQL[@]}" -t -A -c "set search_path = public, extensions" -f "$t" 2>&1)" || fail=1
  echo "$out" | grep -E '^(ok|not ok|# )' | sed "s|^|  $(basename "$t"): |" | grep -v '^\s*$' | grep -E 'not ok|# ' || true
  passed=$(echo "$out" | grep -c '^ok' || true)
  failed=$(echo "$out" | grep -c '^not ok' || true)
  echo "$(basename "$t"): $passed 通过, $failed 失败"
  if [ "$failed" != 0 ] || echo "$out" | grep -qE "ERROR|Looks like you planned"; then fail=1; echo "$out" | grep -E "ERROR|not ok|^# " | head -60; fi
done
exit $fail

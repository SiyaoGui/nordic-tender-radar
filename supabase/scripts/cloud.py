#!/usr/bin/env python3
"""通过 Supabase Management API 在云端项目上推迁移、跑数据库测试（不需要数据库密码，也不需要 5432 端口）。

用法：
  python3 supabase/scripts/cloud.py status            看云端已经推了哪些迁移
  python3 supabase/scripts/cloud.py push --dry-run    在一个事务里试跑还没推的迁移，然后回滚
  python3 supabase/scripts/cloud.py push              正式推：每个迁移一个事务，成功后记到迁移历史
  python3 supabase/scripts/cloud.py test              在云端跑 tests/database（每个文件一个事务，跑完回滚）
  python3 supabase/scripts/cloud.py auth              把登录设置和邮件模板（supabase/templates）推到云端

项目 ref 从 supabase/project-ref 读，或用环境变量 SUPABASE_PROJECT_REF。
令牌：Claude Code 云端会话由网络代理自动带上；在自己电脑上运行时设环境变量 SUPABASE_ACCESS_TOKEN。
迁移历史的表和 Supabase CLI 用的是同一张（supabase_migrations.schema_migrations），两种方式可以混用。
"""
from __future__ import annotations

import json
import os
import re
import sys
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
API = "https://api.supabase.com/v1/projects"


def project_ref() -> str:
    ref = os.environ.get("SUPABASE_PROJECT_REF") or (ROOT / "project-ref").read_text().strip()
    if not re.fullmatch(r"[a-z]{20}", ref):
        sys.exit(f"项目 ref 不对：{ref!r}")
    return ref


class QueryError(Exception):
    pass


def query(sql: str) -> list[dict]:
    """执行一段 SQL，返回最后一条语句的结果。

    一次请求里的多条语句是一个隐式事务：全部成功才提交，任何一条出错就整个作废。
    所以 SQL 里不写 begin/commit，免得出错时把没关闭的事务留在连接池里。
    """
    return call("POST", "database/query", {"query": sql})


def call(method: str, path: str, body: dict) -> object:
    headers = {"Content-Type": "application/json", "User-Agent": "tendernord-cloud-script"}
    token = os.environ.get("SUPABASE_ACCESS_TOKEN")
    if token:
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(f"{API}/{project_ref()}/{path}", method=method, headers=headers,
                                 data=json.dumps(body).encode())
    try:
        with urllib.request.urlopen(req, timeout=110) as resp:
            return json.load(resp)
    except urllib.error.HTTPError as exc:
        body = exc.read().decode(errors="replace")
        try:
            body = json.loads(body).get("message", body)
        except ValueError:
            pass
        raise QueryError(f"HTTP {exc.code}: {body}") from None


def query_and_discard(sql: str, result: str) -> object:
    """执行 SQL，取回 result（一个 json 表达式）的值，然后一定作废：最后一步主动抛错，结果放在错误信息里。"""
    marker = "TENDERNORD_ROLLBACK"
    try:
        query(sql + f"\ndo $discard$ begin raise exception '{marker}%{marker}', ({result})::text; end $discard$;")
    except QueryError as exc:
        m = re.search(f"{marker}(.*){marker}", str(exc), re.S)
        if m:
            return json.loads(m.group(1))
        raise
    raise QueryError("本该作废的请求没有作废，请马上检查云端数据")


def lit(s: str) -> str:
    return "'" + s.replace("'", "''") + "'"


# ---------------------------------------------------------------- 迁移
HISTORY = """
create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (version text primary key, statements text[], name text);
"""


def migrations() -> list[tuple[str, str, str]]:
    out = []
    for f in sorted((ROOT / "migrations").glob("*.sql")):
        version, name = f.stem.split("_", 1)
        out.append((version, name, f.read_text()))
    return out


def applied() -> set[str]:
    exists = query("select to_regclass('supabase_migrations.schema_migrations') is not null as ok")[0]["ok"]
    if not exists:
        return set()
    return {r["version"] for r in query("select version from supabase_migrations.schema_migrations order by version")}


def record(version: str, name: str, sql: str) -> str:
    return (HISTORY + "insert into supabase_migrations.schema_migrations (version, name, statements) "
            f"values ({lit(version)}, {lit(name)}, array[{lit(sql)}]);\n")


def status() -> None:
    done = applied()
    for version, name, _ in migrations():
        print(("已推  " if version in done else "未推  ") + f"{version}_{name}")


def push(dry_run: bool) -> None:
    done = applied()
    todo = [m for m in migrations() if m[0] not in done]
    if not todo:
        print("没有新的迁移")
        return
    if dry_run:
        body = "".join(sql + "\n" + record(v, n, sql) for v, n, sql in todo)
        query_and_discard(body, "select to_json(true)")
        print(f"试跑通过，已回滚：{len(todo)} 个迁移")
        return
    for version, name, sql in todo:
        query(sql + "\n" + record(version, name, sql))
        print(f"已推 {version}_{name}")


# ---------------------------------------------------------------- 测试
def split_statements(sql: str) -> list[str]:
    """按分号切开 SQL，认得引号、$$ 引用和注释。"""
    out, start, i, n = [], 0, 0, len(sql)
    while i < n:
        c = sql[i]
        if c == "-" and sql.startswith("--", i):
            i = sql.find("\n", i)
            i = n if i < 0 else i
        elif c == "/" and sql.startswith("/*", i):
            i = sql.index("*/", i) + 2
        elif c in "'\"":
            i = sql.index(c, i + 1) + 1  # 两个连写的引号会当成下一段，结果一样
        elif c == "$" and (m := re.compile(r"\$[A-Za-z_]*\$").match(sql, i)):
            i = sql.index(m.group(0), m.end()) + len(m.group(0))
        elif c == ";":
            out.append(sql[start:i])
            i += 1
            start = i
        else:
            i += 1
    out.append(sql[start:])
    return [s for s in out if strip_comments(s)]


def strip_comments(s: str) -> str:
    return re.sub(r"\A(\s|--[^\n]*(\n|\Z)|/\*.*?\*/)*", "", s, flags=re.S).strip()


def load_test(path: Path) -> str:
    """把 psql 的 \\ir 引入展开。"""
    return re.sub(r"(?m)^\\ir (\S+)$", lambda m: load_test((path.parent / m.group(1)).resolve()), path.read_text())


PRELUDE = """
set local search_path = public, extensions;
create extension if not exists pgtap with schema extensions;
do $$ -- 迁移关掉了 PUBLIC 的默认执行权；pgTAP 的函数归谁所有各环境不同，只补自己名下的
declare f regprocedure;
begin
  for f in select p.oid from pg_proc p join pg_depend d on d.objid = p.oid and d.deptype = 'e'
           join pg_extension e on e.oid = d.refobjid and e.extname = 'pgtap'
           where p.proowner = current_user::regrole and p.prokind = 'f' loop
    execute format('grant execute on function %s to public', f);
  end loop;
end $$;
create temp table _tap (n int generated always as identity, line text);
grant select, insert on _tap to public;
"""


def run_test(path: Path) -> tuple[int, int, list[str]]:
    # 接口只返回最后一条语句的结果，所以把每条 select 的输出存进临时表，最后一起取
    parts = [PRELUDE]
    planned = None
    for stmt in split_statements(load_test(path)):
        head = strip_comments(stmt)
        low = head.lower()
        if low in ("begin", "rollback"):
            continue
        if m := re.match(r"select plan\((\d+)\)", low):
            planned = int(m.group(1))
        if low.startswith("select"):
            stmt = f"insert into pg_temp._tap (line) select x::text from (\n{head}\n) x"
        parts.append(stmt + ";\n")
    rows = query_and_discard("".join(parts), "select coalesce(json_agg(line order by n), '[]') from pg_temp._tap "
                                             "where line ~ '(not )?ok [0-9]+'")
    text = [r.strip('()"').replace('""', '"') for r in rows]
    bad = [t for t in text if t.startswith("not ok")]
    good = [t for t in text if t.startswith("ok ")]
    if planned is not None and len(good) + len(bad) != planned:
        bad.append(f"计划 {planned} 项，实际跑了 {len(good) + len(bad)} 项")
    return len(good), len(bad), bad


def test() -> None:
    counts = ("select (select count(*) from auth.users) as users, (select count(*) from public.companies) as companies, "
              "(select count(*) from public.deals) as deals, (select count(*) from pg_extension where extname = 'pgtap') as pgtap")
    before = query(counts)
    failed = False
    for f in sorted((ROOT / "tests" / "database").glob("*.test.sql")):
        try:
            good, bad, lines = run_test(f)
        except QueryError as exc:
            good, bad, lines = 0, 1, [str(exc)]
        print(f"{f.name}: {good} 通过, {bad} 失败")
        for line in lines:
            print("  " + line)
        failed = failed or bad > 0
    after = query(counts)
    print("云端数据没有变化" if before == after else f"注意：云端数据变了 {before} -> {after}")
    sys.exit(1 if failed or before != after else 0)


# ---------------------------------------------------------------- 登录设置
# 登录邮件跳回来时允许的网址。部署测试地址后加到这里
REDIRECT_URLS = ["http://localhost:3000/auth/callback"]


def patch_auth(want: dict) -> None:
    got = call("PATCH", "config/auth", want)
    wrong = [k for k, v in want.items() if got.get(k) != v]
    if wrong:
        sys.exit("这些设置没有生效：" + ", ".join(wrong))


def auth() -> None:
    """登录只用邮件，不用密码。邮件模板换成验证码要先在 Supabase 后台接上自己的发信服务（SMTP）。"""
    patch_auth({
        "external_email_enabled": True,
        "mailer_autoconfirm": False,
        "mailer_otp_length": 8,
        "mailer_otp_exp": 900,
        # 网站从服务器发请求，要按访客自己的 IP 限次数，不然一个人刷就能挡住所有人
        "security_sb_forwarded_for_enabled": True,
        "uri_allow_list": ",".join(REDIRECT_URLS),
    })
    print("登录设置已推到云端")
    html = (ROOT / "templates" / "login_code.html").read_text()
    subject = ('{{ if .Data }}{{ if eq (print .Data.locale) "en" }}Your login code{{ else if eq (print .Data.locale) "zh" }}登录验证码'
               '{{ else }}Din loginkode{{ end }}{{ else }}Din loginkode{{ end }}')
    try:
        patch_auth({
            "mailer_subjects_confirmation": subject,
            "mailer_subjects_magic_link": subject,
            "mailer_templates_confirmation_content": html,
            "mailer_templates_magic_link_content": html,
        })
        print("验证码邮件模板已推到云端")
    except QueryError as exc:
        print(f"邮件模板没推上去，先用默认的链接邮件：{exc}")


if __name__ == "__main__":
    args = sys.argv[1:]
    try:
        if args == ["status"]:
            status()
        elif args[:1] == ["push"] and args[1:] in ([], ["--dry-run"]):
            push(dry_run=len(args) == 2)
        elif args == ["test"]:
            test()
        elif args == ["auth"]:
            auth()
        else:
            sys.exit(__doc__)
    except QueryError as exc:
        sys.exit(f"出错，这一步没有生效：{exc}")

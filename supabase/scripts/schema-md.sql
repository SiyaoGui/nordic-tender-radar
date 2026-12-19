-- 输出 public 模式的表结构（Markdown），由 test-local.sh 在 SCHEMA_OUT 设置时调用
with cols as (
  select c.table_name, c.ordinal_position, c.column_name,
         case when c.data_type = 'USER-DEFINED' then c.udt_name
              when c.data_type = 'ARRAY' then substr(c.udt_name, 2) || '[]'
              when c.data_type = 'character' then 'char(' || c.character_maximum_length || ')'
              when c.data_type = 'numeric' then 'numeric(' || c.numeric_precision || ',' || c.numeric_scale || ')'
              when c.data_type like 'timestamp%with time zone' then 'timestamptz'
              else c.data_type end as type,
         c.is_nullable = 'YES' as nullable
  from information_schema.columns c
  where c.table_schema = 'public'
), pk as (
  select kcu.table_name, kcu.column_name
  from information_schema.table_constraints tc
  join information_schema.key_column_usage kcu using (constraint_schema, constraint_name)
  where tc.table_schema = 'public' and tc.constraint_type = 'PRIMARY KEY'
), fk as (
  select cl.relname as table_name, a.attname as column_name, string_agg(distinct rc.relname, ', ') as ref
  from pg_constraint co
  join pg_class cl on cl.oid = co.conrelid
  join pg_namespace n on n.oid = cl.relnamespace and n.nspname = 'public'
  join pg_class rc on rc.oid = co.confrelid
  join lateral unnest(co.conkey) k(attnum) on true
  join pg_attribute a on a.attrelid = co.conrelid and a.attnum = k.attnum
  where co.contype = 'f'
  group by 1, 2
), pol as (
  select tablename, string_agg(policyname || ' (' || cmd || ')', ', ' order by policyname) as policies
  from pg_policies where schemaname = 'public' group by 1
)
select string_agg(block, E'\n' order by table_name)
from (
  select t.table_name,
    '### ' || t.table_name || E'\n\n' ||
    '| 列 | 类型 | 可空 | 说明 |' || E'\n' || '| --- | --- | --- | --- |' || E'\n' ||
    string_agg('| ' || c.column_name || ' | ' || c.type || ' | ' || case when c.nullable then '是' else '' end || ' | ' ||
               concat_ws(' ', case when pk.column_name is not null then '主键' end,
                              case when fk.ref is not null then '→ ' || fk.ref end) || ' |',
               E'\n' order by c.ordinal_position) || E'\n\n' ||
    '行级安全策略：' || coalesce(pol.policies, '无（客户端无权限，只有服务端能读写）') || E'\n' as block
  from information_schema.tables t
  join cols c using (table_name)
  left join pk on pk.table_name = c.table_name and pk.column_name = c.column_name
  left join fk on fk.table_name = c.table_name and fk.column_name = c.column_name
  left join pol on pol.tablename = t.table_name
  where t.table_schema = 'public' and t.table_type = 'BASE TABLE'
  group by t.table_name, pol.policies
) s;

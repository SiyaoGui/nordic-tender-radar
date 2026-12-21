-- Tendernord v0.1 · 第 2 步：老板用 CVR 注册公司
--
-- 流程：网站服务端按 CVR 查登记资料 → 存进 private.cvr_cache → 老板确认 → register_company 从缓存建公司。
-- 公司名、地址、行业、成立日期只来自 CVR 登记，客户端传不进来。
-- 这里的函数只给服务端（service_role）调用；新公司一律「待审核」，早期由运营直接在数据库里审核。

alter table public.companies
  add column company_form text, -- 公司类型，如 Anpartsselskab，来自 CVR
  add column cvr_synced_at timestamptz; -- 最近一次从 CVR 取资料的时间
grant select (company_form) on public.companies to anon, authenticated;

-- CVR 查询结果，24 小时内重复用：外部接口有每日次数限制。查无此号也存（{"notFound": true}），免得反复查
create table private.cvr_cache (
  cvr text primary key check (cvr ~ '^[0-9]{8}$'),
  data jsonb not null check (jsonb_typeof(data) = 'object'),
  fetched_at timestamptz not null default now()
);

-- 谁查过哪个 CVR，用来限制次数。external：请求了外部接口；failed：接口没给出结果，不算进用户的次数
create table private.cvr_lookups (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.users (id) on delete cascade,
  cvr text not null,
  external boolean not null,
  failed boolean not null default false,
  created_at timestamptz not null default now()
);
create index cvr_lookups_user_idx on private.cvr_lookups (user_id, created_at desc);
create index cvr_lookups_external_idx on private.cvr_lookups (created_at) where external;

-- 开始一次查询：记次数，返回缓存（没有就返回空，由服务端去查外部接口再存）。
-- 一个用户 24 小时内最多查到 10 次结果、最多试 30 次；全站每天请求外部接口不超过 p_daily_limit 次，
-- 在对方封我们之前自己先停。
create function public.cvr_lookup_start(p_user_id uuid, p_cvr text, p_daily_limit int) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_data jsonb;
  v_done int;
  v_tries int;
begin
  if p_cvr is null or p_cvr !~ '^[0-9]{8}$' then
    raise exception 'invalid_cvr';
  end if;
  -- 锁住这个用户，同时发很多次也绕不过次数限制
  perform 1 from public.users where id = p_user_id for no key update;
  if not found then
    raise exception 'user_not_found';
  end if;
  select count(*) filter (where not l.failed), count(*) into v_done, v_tries from private.cvr_lookups l
   where l.user_id = p_user_id and l.created_at > now() - interval '24 hours';
  if v_done >= 10 or v_tries >= 30 then
    raise exception 'too_many_lookups';
  end if;
  select data into v_data from private.cvr_cache where cvr = p_cvr and fetched_at > now() - interval '24 hours';
  if v_data is null then
    perform pg_advisory_xact_lock(hashtext('cvr_daily_limit'));
    if (select count(*) from private.cvr_lookups l where l.external and l.created_at > now() - interval '24 hours') >= p_daily_limit then
      raise exception 'cvr_busy';
    end if;
  end if;
  insert into private.cvr_lookups (user_id, cvr, external) values (p_user_id, p_cvr, v_data is null);
  return v_data;
end $$;

-- 外部接口没给出结果（断线、超额）：这一次不算进用户的 10 次
create function public.cvr_lookup_failed(p_user_id uuid, p_cvr text) returns void
language sql security definer set search_path = '' as $$
  update private.cvr_lookups set failed = true
   where id = (select max(id) from private.cvr_lookups where user_id = p_user_id and cvr = p_cvr)
$$;

create function public.cvr_lookup_store(p_cvr text, p_data jsonb) returns void
language sql security definer set search_path = '' as $$
  insert into private.cvr_cache (cvr, data) values (p_cvr, p_data)
  on conflict (cvr) do update set data = excluded.data, fetched_at = now()
$$;

/*
  建公司，调用人成为老板。资料取自刚查过的 CVR 登记；moms 是否注册由老板自己勾选，审核时核对。
*/
create function public.register_company(p_user_id uuid, p_cvr text, p_moms_registered boolean) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_data jsonb;
  v_company uuid;
begin
  perform 1 from public.users where id = p_user_id for no key update;
  if not found then
    raise exception 'user_not_found';
  end if;
  if p_moms_registered is null then
    raise exception 'moms_answer_required';
  end if;
  -- 比查询时的 24 小时多放宽 1 小时：刚看到的资料不会在点「注册」时突然过期
  select data into v_data from private.cvr_cache where cvr = p_cvr and fetched_at > now() - interval '25 hours';
  if v_data is null or v_data ? 'notFound' then
    raise exception 'cvr_not_looked_up';
  end if;
  if v_data->>'endedOn' is not null then
    raise exception 'company_ended';
  end if;
  if exists (select 1 from public.companies c join public.memberships m on m.company_id = c.id
             where c.cvr = p_cvr and m.user_id = p_user_id) then
    raise exception 'already_registered';
  end if;
  -- 一个人名下最多 3 家待审核的公司，防止抢注别人的 CVR
  if (select count(*) from public.memberships m join public.companies c on c.id = m.company_id
      where m.user_id = p_user_id and m.role = 'owner' and c.verification_status = 'pending') >= 3 then
    raise exception 'too_many_companies';
  end if;
  -- 冒名注册被拒绝的，不能一直占着 CVR：真正的老板来注册时，把那条作废
  delete from public.companies c
   where c.cvr = p_cvr and c.verification_status = 'rejected'
     and not exists (select 1 from public.posts p where p.company_id = c.id)
     and not exists (select 1 from public.deals d where c.id in (d.poster_company_id, d.receiver_company_id));

  insert into public.companies (cvr, name, address, postcode, city, cvr_industry_code, company_form, founded_on,
                                moms_registered, cvr_synced_at)
  values (p_cvr, v_data->>'name', v_data->>'address', v_data->>'postcode', v_data->>'city', v_data->>'industryCode',
          v_data->>'companyForm', (v_data->>'foundedOn')::date, p_moms_registered, now())
  on conflict (cvr) do nothing
  returning id into v_company;
  if v_company is null then
    raise exception 'cvr_taken';
  end if;
  insert into public.memberships (user_id, company_id, role) values (p_user_id, v_company, 'owner');
  return v_company;
end $$;

revoke all on function public.cvr_lookup_start(uuid, text, int), public.cvr_lookup_failed(uuid, text),
  public.cvr_lookup_store(text, jsonb), public.register_company(uuid, text, boolean) from public, anon, authenticated;
grant execute on function public.cvr_lookup_start(uuid, text, int), public.cvr_lookup_failed(uuid, text),
  public.cvr_lookup_store(text, jsonb), public.register_company(uuid, text, boolean) to service_role;

-- ---------------------------------------------------------------- 每天清理（GDPR：用不到的个人资料不留）
create function private.daily_cleanup() returns void
language sql security definer set search_path = '' as $$
  delete from private.cvr_cache where fetched_at < now() - interval '2 days'; -- 个体户的登记资料是个人资料
  delete from private.cvr_lookups where created_at < now() - interval '2 days';
  -- 要了登录邮件、7 天都没点开的邮箱
  delete from auth.users where email_confirmed_at is null and last_sign_in_at is null and created_at < now() - interval '7 days';
$$;
revoke all on function private.daily_cleanup() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    perform cron.schedule('tendernord-daily-cleanup', '41 3 * * *', 'select private.daily_cleanup()');
  end if;
end $$;

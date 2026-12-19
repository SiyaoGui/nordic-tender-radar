-- Tendernord v0.1 · 3/6 合作帖、合作、合作日志、协议、报价、状态机
-- 所有合作类型共用一张 deals 表和一个状态机。状态只能由 public.transition_deal（或服务端内部的
-- private.apply_transition）改，每改一次在 deal_events 追加一条。

-- posts 合作帖：公开字段在这里；终端客户信息等私密字段在 post_private_fields，
-- 因为行级安全只能按行控制，不能按列对不同的人隐藏。
create table public.posts (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies (id) on delete cascade,
  author_user_id uuid references public.users (id) on delete set null,
  type public.post_type not null,
  category_id uuid references public.categories (id) on delete restrict,
  title text not null check (length(btrim(title)) between 1 and 140),
  description text not null default '' check (length(description) <= 5000),
  public_fields jsonb not null default '{}' check (jsonb_typeof(public_fields) = 'object'), -- 按行业字段模板填的内容
  photo_paths text[] not null default '{}',
  region text, -- 显示用，如 Nørrebro
  postcode text check (postcode ~ '^[0-9]{4}$'),
  location extensions.geography(point, 4326), -- 精确位置：只给本公司和服务端
  -- 公开显示用的大致位置（约 500 米网格），签约前别人只能看到这个
  approx_location extensions.geography(point, 4326)
    generated always as (extensions.st_snaptogrid(location::extensions.geometry, 0.005)::extensions.geography) stored,
  starts_on date,
  ends_on date check (ends_on is null or starts_on is null or ends_on >= starts_on),
  commission_terms jsonb check (private.valid_commission_terms(commission_terms)),
  budget_amount numeric(12, 2) check (budget_amount is null or budget_amount >= 0),
  currency char(3) not null default 'DKK',
  status public.post_status not null default 'draft',
  interest_count int not null default 0 check (interest_count >= 0), -- 「N 家公司感兴趣」，由触发器维护
  published_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  -- 转单公开前必须写明返佣条件
  check (type <> 'referral' or status = 'draft' or commission_terms is not null),
  unique (id, type, company_id) -- 让 deals 用复合外键保证类型和发单方一致
);
create index posts_company_idx on public.posts (company_id);
create index posts_open_idx on public.posts (status, type, category_id, published_at desc);
create index posts_location_idx on public.posts using gist (approx_location);
create trigger posts_touch before update on public.posts
  for each row execute function private.touch_updated_at();

-- 有合作在进行时，帖子不能改类型、返佣条件，不能撤回成草稿或关闭（关闭走服务端函数，同时关掉合作）
create function private.guard_post_change() returns trigger
language plpgsql set search_path = '' as $$
begin
  if old.status <> 'draft' and new.status = 'draft' then
    raise exception 'post_cannot_return_to_draft';
  end if;
  if (new.commission_terms is distinct from old.commission_terms or new.type is distinct from old.type
      or (new.status <> old.status and new.status = 'closed'))
     and exists (select 1 from public.deals d where d.post_id = old.id and d.status not in ('recruiting', 'closed')) then
    raise exception 'post_has_active_deal';
  end if;
  return new;
end $$;
create trigger posts_guard_change before update on public.posts
  for each row execute function private.guard_post_change();

alter table public.invites
  add constraint invites_source_post_fk foreign key (source_post_id) references public.posts (id) on delete set null;

-- 合作帖的私密字段：终端客户姓名、电话、门牌号。签约前对接单方隐藏（防绕单）。
create table public.post_private_fields (
  post_id uuid primary key references public.posts (id) on delete cascade,
  end_customer_name text,
  end_customer_phone text,
  end_customer_email text,
  street_address text,
  extra jsonb not null default '{}',
  delete_after date, -- GDPR：合作结束后按期限删除
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create trigger post_private_fields_touch before update on public.post_private_fields
  for each row execute function private.touch_updated_at();

-- 感兴趣：一家公司对一条帖子最多一条
create table public.post_interests (
  post_id uuid not null references public.posts (id) on delete cascade,
  company_id uuid not null references public.companies (id) on delete cascade,
  user_id uuid references public.users (id) on delete set null,
  note text check (length(note) <= 1000),
  created_at timestamptz not null default now(),
  primary key (post_id, company_id)
);
create index post_interests_company_idx on public.post_interests (company_id);

create function private.count_post_interests() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.posts p
     set interest_count = (select count(*) from public.post_interests i where i.post_id = p.id)
   where p.id = coalesce(new.post_id, old.post_id);
  return null;
end $$;
create trigger post_interests_count after insert or delete on public.post_interests
  for each row execute function private.count_post_interests();

-- deals 合作：每笔一条，状态机挂在这里
create table public.deals (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null,
  type public.post_type not null,
  poster_company_id uuid not null references public.companies (id) on delete restrict,
  receiver_company_id uuid references public.companies (id) on delete restrict,
  status public.deal_status not null default 'recruiting',
  amount numeric(12, 2) check (amount is null or amount >= 0), -- 最终金额（不含 moms），完工时填
  currency char(3) not null default 'DKK',
  commission_terms jsonb check (private.valid_commission_terms(commission_terms)),
  scheduled_start timestamptz,
  scheduled_end timestamptz check (scheduled_end is null or scheduled_start is null or scheduled_end >= scheduled_start),
  status_changed_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (post_id, type, poster_company_id) references public.posts (id, type, company_id) on delete restrict,
  check (receiver_company_id is null or receiver_company_id <> poster_company_id),
  -- 签约以后必须有接单方
  check (receiver_company_id is not null or status in ('recruiting', 'negotiating', 'closed'))
);
create index deals_post_idx on public.deals (post_id);
create index deals_poster_idx on public.deals (poster_company_id, status);
create index deals_receiver_idx on public.deals (receiver_company_id, status);
create trigger deals_touch before update on public.deals
  for each row execute function private.touch_updated_at();

-- 状态只能经由 private.apply_transition 改
create function private.guard_deal_status() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    if new.status <> 'recruiting' then
      raise exception 'deal_must_start_recruiting';
    end if;
  elsif new.status is distinct from old.status
        and coalesce(current_setting('tendernord.in_transition', true), '') <> 'on' then
    raise exception 'status_change_requires_transition_deal';
  end if;
  return new;
end $$;
create trigger deals_guard_status before insert or update on public.deals
  for each row execute function private.guard_deal_status();

-- deal_events 合作日志：只追加，不修改。纠纷、信用分、运营数据都从这里算。
create table public.deal_events (
  id bigint generated always as identity primary key,
  deal_id uuid not null references public.deals (id) on delete restrict,
  actor_user_id uuid references public.users (id) on delete set null,
  actor_company_id uuid references public.companies (id) on delete set null,
  acting_as text not null check (acting_as in ('poster', 'receiver', 'payer', 'payee', 'platform', 'system')),
  action text not null,
  from_status public.deal_status,
  to_status public.deal_status,
  payload jsonb not null default '{}',
  created_at timestamptz not null default now()
);
create index deal_events_deal_idx on public.deal_events (deal_id, id);

create function private.deal_events_append_only() returns trigger
language plpgsql set search_path = '' as $$
begin
  -- 唯一例外：删除用户或公司时，外键把操作人清空（GDPR 删除权）。其他列一律不能动。
  if tg_op = 'UPDATE'
     and (new.actor_user_id is null or new.actor_user_id = old.actor_user_id)
     and (new.actor_company_id is null or new.actor_company_id = old.actor_company_id)
     and (new.id, new.deal_id, new.acting_as, new.action, new.from_status, new.to_status, new.payload, new.created_at)
         is not distinct from
         (old.id, old.deal_id, old.acting_as, old.action, old.from_status, old.to_status, old.payload, old.created_at) then
    return new;
  end if;
  raise exception 'deal_events_append_only';
end $$;
create trigger deal_events_no_update before update or delete on public.deal_events
  for each row execute function private.deal_events_append_only();
create trigger deal_events_no_truncate before truncate on public.deal_events
  for each statement execute function private.deal_events_append_only();

-- agreements 协议：返佣协议和长期合作条款。平台记下双方同意的时间和条款。
create table public.agreements (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid not null references public.deals (id) on delete restrict,
  kind public.agreement_kind not null default 'commission',
  -- 跟哪一家接单方签的。签约检查要求它等于合作当前的接单方，换了接单方旧协议就不算数。
  receiver_company_id uuid not null references public.companies (id) on delete restrict,
  terms jsonb not null check (jsonb_typeof(terms) = 'object'),
  created_by uuid references public.users (id) on delete set null,
  poster_accepted_at timestamptz,
  poster_accepted_by uuid references public.users (id) on delete set null,
  receiver_accepted_at timestamptz,
  receiver_accepted_by uuid references public.users (id) on delete set null,
  created_at timestamptz not null default now(),
  check (kind <> 'commission' or private.valid_commission_terms(terms))
);
create index agreements_deal_idx on public.agreements (deal_id);
create index agreements_receiver_idx on public.agreements (receiver_company_id);

-- 任一方同意后，条款不能再改；同意时间也不能撤销
create function private.freeze_agreement() returns trigger
language plpgsql set search_path = '' as $$
begin
  if (old.poster_accepted_at is not null or old.receiver_accepted_at is not null)
     and (new.terms is distinct from old.terms or new.kind is distinct from old.kind or new.deal_id is distinct from old.deal_id
          or new.receiver_company_id is distinct from old.receiver_company_id) then
    raise exception 'agreement_terms_frozen';
  end if;
  if (old.poster_accepted_at is not null and new.poster_accepted_at is distinct from old.poster_accepted_at)
     or (old.receiver_accepted_at is not null and new.receiver_accepted_at is distinct from old.receiver_accepted_at) then
    raise exception 'agreement_acceptance_final';
  end if;
  return new;
end $$;
create trigger agreements_freeze before update on public.agreements
  for each row execute function private.freeze_agreement();

-- quotes 报价：分项、合计、moms、有效期
create table public.quotes (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid not null references public.deals (id) on delete restrict,
  issuer_company_id uuid not null references public.companies (id) on delete restrict,
  parent_quote_id uuid references public.quotes (id) on delete set null, -- 还价
  line_items jsonb not null default '[]' check (jsonb_typeof(line_items) = 'array'),
  subtotal numeric(12, 2) not null check (subtotal >= 0),
  moms_amount numeric(12, 2) not null default 0 check (moms_amount >= 0),
  total numeric(12, 2) not null,
  currency char(3) not null default 'DKK',
  valid_until date,
  status public.quote_status not null default 'sent',
  created_by uuid references public.users (id) on delete set null,
  responded_at timestamptz,
  created_at timestamptz not null default now(),
  check (total = subtotal + moms_amount)
);
create index quotes_deal_idx on public.quotes (deal_id);
create index quotes_issuer_idx on public.quotes (issuer_company_id);

-- moms：注册了 moms 的公司报价必须加 25%，没注册的不能加
create function private.check_quote_moms() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_registered boolean;
begin
  select c.moms_registered into v_registered from public.companies c where c.id = new.issuer_company_id;
  if v_registered and new.moms_amount <> round(new.subtotal * 0.25, 2) then
    raise exception 'moms_must_be_25_percent';
  elsif not v_registered and new.moms_amount <> 0 then
    raise exception 'issuer_not_moms_registered';
  end if;
  return new;
end $$;
create trigger quotes_check_moms before insert or update of subtotal, moms_amount, issuer_company_id on public.quotes
  for each row execute function private.check_quote_moms();

-- 状态变化规则表，由 packages/core 的 TRANSITIONS 生成，不手改
create table public.deal_transitions (
  from_status public.deal_status not null,
  to_status public.deal_status not null,
  action text not null,
  actors text[] not null check (actors <@ array['poster', 'receiver', 'payer', 'payee', 'platform', 'system']),
  member_roles text[] not null check (member_roles <@ array['owner', 'admin', 'dispatcher', 'worker']),
  guards text[] not null check (guards <@ array['receiver_chosen', 'terms_agreed', 'final_amount_set']),
  primary key (from_status, to_status)
);

-- BEGIN GENERATED: deal_transitions (pnpm gen:sql)
insert into public.deal_transitions (from_status, to_status, action, actors, member_roles, guards) values
  ('recruiting', 'negotiating', 'first_interest', array['system']::text[], array['owner', 'admin', 'dispatcher', 'worker']::text[], array[]::text[]),
  ('negotiating', 'recruiting', 'all_interest_withdrawn', array['system']::text[], array['owner', 'admin', 'dispatcher', 'worker']::text[], array[]::text[]),
  ('recruiting', 'closed', 'close', array['poster', 'platform', 'system']::text[], array['owner', 'admin', 'dispatcher']::text[], array[]::text[]),
  ('negotiating', 'closed', 'close', array['poster', 'platform', 'system']::text[], array['owner', 'admin', 'dispatcher']::text[], array[]::text[]),
  ('negotiating', 'signed', 'sign', array['poster', 'receiver']::text[], array['owner', 'admin']::text[], array['receiver_chosen', 'terms_agreed']::text[]),
  ('signed', 'scheduled', 'confirm_schedule', array['poster', 'receiver']::text[], array['owner', 'admin', 'dispatcher']::text[], array[]::text[]),
  ('scheduled', 'in_progress', 'start_work', array['receiver', 'system']::text[], array['owner', 'admin', 'dispatcher', 'worker']::text[], array[]::text[]),
  ('in_progress', 'awaiting_completion', 'submit_completion', array['receiver']::text[], array['owner', 'admin', 'dispatcher', 'worker']::text[], array['final_amount_set']::text[]),
  ('awaiting_completion', 'awaiting_settlement', 'confirm_completion', array['poster', 'system']::text[], array['owner', 'admin', 'dispatcher']::text[], array[]::text[]),
  ('awaiting_settlement', 'settled', 'mark_settled', array['payee', 'platform', 'system']::text[], array['owner', 'admin']::text[], array[]::text[]),
  ('settled', 'reviewed', 'close_reviews', array['system']::text[], array['owner', 'admin', 'dispatcher', 'worker']::text[], array[]::text[]),
  ('signed', 'cancelled', 'cancel', array['poster', 'receiver', 'platform']::text[], array['owner', 'admin']::text[], array[]::text[]),
  ('scheduled', 'cancelled', 'cancel', array['poster', 'receiver', 'platform']::text[], array['owner', 'admin']::text[], array[]::text[]),
  ('scheduled', 'disputed', 'open_dispute', array['poster', 'receiver']::text[], array['owner', 'admin', 'dispatcher']::text[], array[]::text[]),
  ('in_progress', 'disputed', 'open_dispute', array['poster', 'receiver']::text[], array['owner', 'admin', 'dispatcher']::text[], array[]::text[]),
  ('awaiting_completion', 'disputed', 'open_dispute', array['poster', 'receiver']::text[], array['owner', 'admin', 'dispatcher']::text[], array[]::text[]),
  ('awaiting_settlement', 'disputed', 'open_dispute', array['poster', 'receiver']::text[], array['owner', 'admin', 'dispatcher']::text[], array[]::text[]),
  ('disputed', 'in_progress', 'resolve_dispute', array['platform']::text[], array['owner', 'admin', 'dispatcher', 'worker']::text[], array[]::text[]),
  ('disputed', 'awaiting_settlement', 'resolve_dispute', array['platform']::text[], array['owner', 'admin', 'dispatcher', 'worker']::text[], array[]::text[]),
  ('disputed', 'settled', 'resolve_dispute', array['platform']::text[], array['owner', 'admin', 'dispatcher', 'worker']::text[], array[]::text[]),
  ('disputed', 'cancelled', 'resolve_dispute', array['platform']::text[], array['owner', 'admin', 'dispatcher', 'worker']::text[], array[]::text[]);
-- END GENERATED: deal_transitions

-- 服务端事实：签约的前提是否成立
create function private.deal_terms_agreed(p_deal public.deals) returns boolean
language sql stable security definer set search_path = '' as $$
  -- 只认跟当前接单方的协议或报价；同意人必须是对应公司的老板或管理员
  with agreed as (
    select a.kind from public.agreements a
    where a.deal_id = p_deal.id
      and a.receiver_company_id = p_deal.receiver_company_id
      and a.poster_accepted_at is not null and a.receiver_accepted_at is not null
      and exists (select 1 from public.memberships m where m.user_id = a.poster_accepted_by
                  and m.company_id = p_deal.poster_company_id and m.role in ('owner', 'admin'))
      and exists (select 1 from public.memberships m where m.user_id = a.receiver_accepted_by
                  and m.company_id = p_deal.receiver_company_id and m.role in ('owner', 'admin'))
  )
  select p_deal.receiver_company_id is not null and case
    when p_deal.type = 'referral' then exists (select 1 from agreed where kind = 'commission')
    else exists (select 1 from agreed)
      or exists (
        select 1 from public.quotes q
        where q.deal_id = p_deal.id and q.status = 'accepted'
          and q.issuer_company_id = p_deal.receiver_company_id
          and (q.valid_until is null or q.valid_until >= current_date))
  end
$$;

-- 这个操作人在这笔合作里能算作哪些身份（与 core 的 actorKinds 一致）
create function private.deal_actor_kinds(p_deal public.deals, p_company uuid) returns text[]
language sql immutable set search_path = '' as $$
  select array_remove(array[
    case when p_company = p_deal.poster_company_id then 'poster' end,
    case when p_deal.receiver_company_id is not null and p_company = p_deal.receiver_company_id then 'receiver' end,
    case when p_deal.receiver_company_id is not null and p_company =
      (case when p_deal.type = 'referral' then p_deal.receiver_company_id else p_deal.poster_company_id end) then 'payer' end,
    case when p_deal.receiver_company_id is not null and p_company =
      (case when p_deal.type = 'referral' then p_deal.poster_company_id else p_deal.receiver_company_id end) then 'payee' end
  ], null)
$$;

/*
  执行一次状态变化。只在数据库内部调用（服务端函数、触发器），客户端调用 public.transition_deal。
  p_actor: 'company'（以 p_company 的成员 p_user 身份）、'platform'、'system'
  错误信息与 core 的 TransitionError.code 一致。
*/
create function private.apply_transition(
  p_deal_id uuid,
  p_to public.deal_status,
  p_actor text,
  p_company uuid,
  p_user uuid,
  p_payload jsonb default '{}'
) returns public.deals
language plpgsql security definer set search_path = '' as $$
declare
  v_deal public.deals;
  v_rule public.deal_transitions;
  v_kinds text[];
  v_acting text;
  v_role public.member_role;
  v_guard text;
begin
  select * into v_deal from public.deals where id = p_deal_id for update;
  if not found then
    raise exception 'deal_not_found';
  end if;

  if v_deal.status = p_to then
    raise exception 'same_status';
  end if;
  if v_deal.status in ('reviewed', 'closed', 'cancelled') then
    raise exception 'from_terminal';
  end if;

  select * into v_rule from public.deal_transitions
   where from_status = v_deal.status and to_status = p_to;
  if not found then
    raise exception 'transition_not_allowed';
  end if;

  if p_actor = 'company' then
    v_kinds := private.deal_actor_kinds(v_deal, p_company);
  elsif p_actor in ('platform', 'system') then
    v_kinds := array[p_actor];
  else
    raise exception 'unknown_actor';
  end if;

  select a into v_acting from unnest(v_rule.actors) with ordinality as t(a, n)
   where a = any (v_kinds) order by n limit 1;
  if v_acting is null then
    raise exception 'actor_not_allowed';
  end if;

  if p_actor = 'company' then
    select m.role into v_role from public.memberships m
     where m.company_id = p_company and m.user_id = p_user;
    if v_role is null or not (v_role::text = any (v_rule.member_roles)) then
      raise exception 'role_not_allowed';
    end if;
  end if;

  foreach v_guard in array v_rule.guards loop
    if (v_guard = 'receiver_chosen' and (v_deal.receiver_company_id is null or v_deal.receiver_company_id = v_deal.poster_company_id))
       or (v_guard = 'terms_agreed' and not private.deal_terms_agreed(v_deal))
       or (v_guard = 'final_amount_set' and v_deal.amount is null) then
      raise exception 'guard_failed: %', v_guard;
    end if;
  end loop;

  perform set_config('tendernord.in_transition', 'on', true);
  update public.deals
     set status = p_to, status_changed_at = now()
   where id = p_deal_id
  returning * into v_deal;
  perform set_config('tendernord.in_transition', 'off', true);

  insert into public.deal_events (deal_id, actor_user_id, actor_company_id, acting_as, action, from_status, to_status, payload)
  values (p_deal_id, p_user, case when p_actor = 'company' then p_company end, v_acting, v_rule.action,
          v_rule.from_status, p_to, coalesce(p_payload, '{}'));

  return v_deal;
end $$;

/*
  客户端入口（网站、App 通过 supabase.rpc 调用）。
  - 以公司身份：传 p_acting_company_id，调用人必须是该公司成员。
  - 平台运营：不传公司，调用人必须在 platform_staff。
  - 服务端自动任务：用 service_role 调用、不传公司。
*/
create function public.transition_deal(
  p_deal_id uuid,
  p_to public.deal_status,
  p_acting_company_id uuid default null,
  p_payload jsonb default '{}'
) returns public.deals
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  -- 客户端附带的数据放在 payload.client 下，不能冒充系统写的字段；限制大小
  if p_payload is not null and (jsonb_typeof(p_payload) <> 'object' or octet_length(p_payload::text) > 4096) then
    raise exception 'payload_invalid';
  end if;
  p_payload := jsonb_build_object('client', coalesce(p_payload, '{}'));

  if p_acting_company_id is not null then
    if v_uid is null or not exists (
      select 1 from public.memberships m where m.company_id = p_acting_company_id and m.user_id = v_uid) then
      raise exception 'not_a_member';
    end if;
    return private.apply_transition(p_deal_id, p_to, 'company', p_acting_company_id, v_uid, p_payload);
  end if;

  if v_uid is not null and exists (select 1 from public.platform_staff s where s.user_id = v_uid) then
    return private.apply_transition(p_deal_id, p_to, 'platform', null, v_uid, p_payload);
  end if;

  if v_uid is null and auth.role() = 'service_role' then
    return private.apply_transition(p_deal_id, p_to, 'system', null, null, p_payload);
  end if;

  raise exception 'actor_not_allowed';
end $$;

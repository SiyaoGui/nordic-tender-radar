-- Tendernord v0.1 · 3/6 合作帖、合作、合作日志、协议、报价、状态机
--
-- 「招募中」只属于帖子（posts.status = open）。每家点感兴趣的公司各开一笔合作（deals），
-- 从「洽谈中」开始；发单方可以同时和几家谈。某一家签下协议时，同一个事务里关掉同帖其他几笔，
-- 一条帖子最多一笔进入「已签约」，终端客户信息只对这一笔解锁。
--
-- 状态只能由 private.apply_transition 改（客户端经 public.transition_deal），每改一次在 deal_events 追加一条。

-- ---------------------------------------------------------------- 帖子
-- 公开页里，帖子不能带能找到终端客户的信息：public_fields 不许出现地址、坐标、电话、邮箱一类的键
-- 每一层的键都查（嵌套对象和数组里也查）。第 3 步还要按行业字段模板做白名单。
create function private.public_fields_ok(f jsonb) returns boolean
language sql immutable set search_path = '' as $$
  select jsonb_typeof(f) = 'object' and not exists (
    select 1
    from jsonb_path_query(f, 'strict $.**') v,
         jsonb_object_keys(case when jsonb_typeof(v) = 'object' then v else '{}'::jsonb end) k
    where k ~* '(address|adresse|(^|_)adr($|_)|street|gade|vej|house_?n|husnummer|^lat|^lng|^lon|latitude|longitude|breddegrad|længdegrad|coord|koordinat|location|lokation|position|gps|phone|telefon|tlf|mobil|e_?mail|customer|kunde|navn|(^|_)name($|_))'
  )
$$;

-- v1 只开有协议模板的合作类型（转单、找分包）。以后加一套模板，那种类型就自动开放。
create function private.deal_type_open(t public.post_type) returns boolean
language plpgsql stable security definer set search_path = '' as $$
begin
  return exists (select 1 from private.agreement_templates a where a.deal_type = t);
end $$;

-- posts 合作帖：公开字段在这里；终端客户信息在 post_private_fields（行级安全只能按行控制，不能按列对不同的人隐藏）
create table public.posts (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies (id) on delete cascade,
  author_user_id uuid references public.users (id) on delete set null,
  type public.post_type not null,
  category_id uuid references public.categories (id) on delete restrict,
  title text not null check (length(btrim(title)) between 1 and 140),
  description text not null default '' check (length(description) <= 5000),
  public_fields jsonb not null default '{}' check (private.public_fields_ok(public_fields)), -- 按行业字段模板填的内容
  photo_paths text[] not null default '{}',
  region text, -- 显示用，如 Nørrebro
  postcode text check (postcode ~ '^[0-9]{4}$'),
  -- 精确位置：不开放给任何客户端（签约前不露位置）。只用来在服务端算「约 N 公里」
  location extensions.geography(point, 4326),
  -- 约 2 × 2 公里的网格点（经度 0.035°、纬度 0.02°，在丹麦约 2.2 × 2.2 公里）：算距离时用它而不是精确位置，
  -- 就算有人反复换参照点三角定位，也只能定到这一格
  grid_location extensions.geography(point, 4326)
    generated always as (extensions.st_snaptogrid(location::extensions.geometry, 0, 0, 0.035, 0.02)::extensions.geography) stored,
  starts_on date,
  ends_on date check (ends_on is null or starts_on is null or ends_on >= starts_on),
  commission_terms jsonb check (private.valid_commission_terms(commission_terms)),
  budget_amount numeric(12, 2) check (budget_amount is null or budget_amount >= 0),
  currency char(3) not null default 'DKK',
  -- 转单：发单方勾选「客户已同意把联系方式交给合作公司」，时间和勾选人由服务端记
  end_customer_consent boolean not null default false,
  end_customer_consent_at timestamptz,
  end_customer_consent_by uuid references public.users (id) on delete set null,
  status public.post_status not null default 'draft',
  interest_count int not null default 0 check (interest_count >= 0), -- 「N 家公司感兴趣」，由触发器维护
  published_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  -- 转单公开前必须写明返佣条件，并勾选客户同意
  check (type <> 'referral' or status = 'draft' or (commission_terms is not null and end_customer_consent)),
  check (end_customer_consent = (end_customer_consent_at is not null)),
  unique (id, type, company_id) -- 让 deals 用复合外键保证类型和发单方一致
);
create index posts_company_idx on public.posts (company_id);
create index posts_open_idx on public.posts (status, type, category_id, published_at desc);
create index posts_grid_location_idx on public.posts using gist (grid_location);
create trigger posts_touch before update on public.posts
  for each row execute function private.touch_updated_at();

-- 客户同意的时间和勾选人由服务端记，客户端不能倒填
create function private.stamp_post_consent() returns trigger
language plpgsql set search_path = '' as $$
begin
  -- 公开时间由服务端记：第一次变成招募中的那一刻，客户端不能自己填（防止把帖子顶在最前面）
  if tg_op = 'INSERT' then
    new.published_at := case when new.status = 'open' then now() end;
  elsif old.published_at is not null then
    new.published_at := old.published_at;
  elsif new.status = 'open' then
    new.published_at := now();
  else
    new.published_at := null;
  end if;

  if new.end_customer_consent and (tg_op = 'INSERT' or not old.end_customer_consent) then
    new.end_customer_consent_at := now();
    new.end_customer_consent_by := auth.uid();
  elsif tg_op = 'UPDATE' and new.end_customer_consent and old.end_customer_consent then
    new.end_customer_consent_at := old.end_customer_consent_at;
    new.end_customer_consent_by := old.end_customer_consent_by;
  elsif not new.end_customer_consent then
    new.end_customer_consent_at := null;
    new.end_customer_consent_by := null;
  end if;
  return new;
end $$;
create trigger posts_stamp before insert or update on public.posts
  for each row execute function private.stamp_post_consent();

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

-- ---------------------------------------------------------------- 合作
-- deals 合作：一条帖子 × 一家点了感兴趣的公司 = 一笔，状态机挂在这里
create table public.deals (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null,
  type public.post_type not null,
  poster_company_id uuid not null references public.companies (id) on delete restrict,
  receiver_company_id uuid not null references public.companies (id) on delete restrict,
  status public.deal_status not null default 'negotiating',
  end_reason text, -- 已关闭、已取消的原因，见 private.deal_end_reasons
  note text check (length(note) <= 1000), -- 点感兴趣时附的一句话
  amount numeric(12, 2) check (amount is null or amount >= 0), -- 订单最终金额，不含 moms；返佣按它算。完工时填
  currency char(3) not null default 'DKK',
  commission_terms jsonb check (private.valid_commission_terms(commission_terms)), -- 点感兴趣时从帖子复制
  scheduled_start timestamptz,
  scheduled_end timestamptz check (scheduled_end is null or scheduled_start is null or scheduled_end >= scheduled_start),
  completion_submitted_at timestamptz, -- 接单方点完工的时间：7 天没人确认就自动算完工
  agreement_id uuid, -- 签约时满足条件的那份协议；结算按它算。外键在 agreements 建好后加
  status_changed_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (post_id, type, poster_company_id) references public.posts (id, type, company_id) on delete restrict,
  check (receiver_company_id <> poster_company_id),
  check ((end_reason is not null) = (status in ('closed', 'cancelled'))),
  check ((agreement_id is not null) or not (status in ('signed', 'scheduled', 'in_progress', 'awaiting_completion',
                                                        'awaiting_settlement', 'settled', 'reviewed')) or type not in ('referral', 'subcontract'))
);
create index deals_poster_idx on public.deals (poster_company_id, status);
create index deals_receiver_idx on public.deals (receiver_company_id, status);
-- 同一家公司对同一条帖子，同时只能有一笔没结束的合作
create unique index deals_one_open_per_company on public.deals (post_id, receiver_company_id)
  where status not in ('closed', 'cancelled');
-- 一条帖子最多一笔进入「已签约」及以后（取消后可以重新招募）
create unique index deals_one_committed_per_post on public.deals (post_id)
  where status not in ('negotiating', 'closed', 'cancelled');
create trigger deals_touch before update on public.deals
  for each row execute function private.touch_updated_at();

-- 状态只能经由 private.apply_transition 改；新合作一律从「洽谈中」开始
create function private.guard_deal_status() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    if new.status <> 'negotiating' or new.end_reason is not null then
      raise exception 'deal_must_start_negotiating';
    end if;
  elsif coalesce(current_setting('tendernord.in_transition', true), '') <> 'on' then
    if new.status is distinct from old.status or new.end_reason is distinct from old.end_reason
       or new.agreement_id is distinct from old.agreement_id or new.completion_submitted_at is distinct from old.completion_submitted_at then
      raise exception 'status_change_requires_transition_deal';
    end if;
    -- 最终金额只能在签约后、点完工前填（或改）；点完工以后就锁住，返佣按它算
    if new.amount is distinct from old.amount and old.status not in ('signed', 'scheduled', 'in_progress') then
      raise exception 'amount_locked';
    end if;
  end if;
  return new;
end $$;
create trigger deals_guard_status before insert or update on public.deals
  for each row execute function private.guard_deal_status();

-- 「N 家公司感兴趣」
create function private.count_post_interest() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.posts p
     set interest_count = (select count(distinct d.receiver_company_id) from public.deals d where d.post_id = p.id)
   where p.id = new.post_id;
  return null;
end $$;
create trigger deals_count_interest after insert on public.deals
  for each row execute function private.count_post_interest();

-- deal_events 合作日志：只追加，不修改。纠纷、信用分、运营数据都从这里算。
create table public.deal_events (
  id bigint generated always as identity primary key,
  deal_id uuid not null references public.deals (id) on delete restrict,
  actor_user_id uuid references public.users (id) on delete set null,
  actor_company_id uuid references public.companies (id) on delete set null,
  acting_as text not null check (acting_as in ('poster', 'receiver', 'payer', 'payee', 'platform', 'system')),
  action text not null,
  from_status public.deal_status, -- 新建合作时为空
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

-- ---------------------------------------------------------------- 规则表（内容由 packages/core 生成，见下面 GENERATED 段）
create table public.deal_transitions (
  from_status public.deal_status not null,
  to_status public.deal_status not null,
  action text not null,
  actors text[] not null check (actors <@ array['poster', 'receiver', 'payer', 'payee', 'platform', 'system']),
  member_roles text[] not null check (member_roles <@ array['owner', 'admin', 'dispatcher', 'worker']),
  guards text[] not null check (guards <@ array['terms_agreed', 'final_amount_set', 'auto_confirm_due', 'auto_settle_due']),
  system_guards text[] not null check (system_guards <@ array['terms_agreed', 'final_amount_set', 'auto_confirm_due', 'auto_settle_due']),
  primary key (from_status, to_status)
);

create table private.deal_end_reasons (
  status public.deal_status not null check (status in ('closed', 'cancelled')),
  reason text not null,
  allowed_by text[] not null check (allowed_by <@ array['poster', 'receiver', 'platform', 'system']),
  primary key (status, reason)
);

-- 自动推进失败的记录（某一笔出错不影响其他几笔），运营在数据库里看
create table private.due_transition_failures (
  id bigint generated always as identity primary key,
  deal_id uuid not null,
  target public.deal_status not null,
  error text not null,
  created_at timestamptz not null default now()
);

create table private.deal_timers (
  name text primary key,
  days int not null check (days > 0)
);

create table private.agreement_templates (
  template text primary key,
  deal_type public.post_type not null unique,
  customer_responsible text not null check (customer_responsible in ('poster', 'receiver')),
  requires_commission boolean not null
);

-- BEGIN GENERATED: deal rules (pnpm gen:sql)
insert into public.deal_transitions (from_status, to_status, action, actors, member_roles, guards, system_guards) values
  ('negotiating', 'signed', 'sign', array['poster', 'receiver']::text[], array['owner', 'admin']::text[], array['terms_agreed']::text[], array[]::text[]),
  ('negotiating', 'closed', 'close', array['poster', 'receiver', 'platform', 'system']::text[], array['owner', 'admin', 'dispatcher']::text[], array[]::text[], array[]::text[]),
  ('signed', 'scheduled', 'confirm_schedule', array['poster', 'receiver']::text[], array['owner', 'admin', 'dispatcher']::text[], array[]::text[], array[]::text[]),
  ('scheduled', 'in_progress', 'start_work', array['receiver', 'system']::text[], array['owner', 'admin', 'dispatcher', 'worker']::text[], array[]::text[], array[]::text[]),
  ('scheduled', 'awaiting_completion', 'submit_completion', array['receiver']::text[], array['owner', 'admin', 'dispatcher', 'worker']::text[], array['final_amount_set']::text[], array[]::text[]),
  ('in_progress', 'awaiting_completion', 'submit_completion', array['receiver']::text[], array['owner', 'admin', 'dispatcher', 'worker']::text[], array['final_amount_set']::text[], array[]::text[]),
  ('awaiting_completion', 'awaiting_settlement', 'confirm_completion', array['poster', 'system']::text[], array['owner', 'admin', 'dispatcher']::text[], array[]::text[], array['auto_confirm_due']::text[]),
  ('awaiting_settlement', 'settled', 'confirm_payment', array['payee', 'platform', 'system']::text[], array['owner', 'admin']::text[], array[]::text[], array['auto_settle_due']::text[]),
  ('settled', 'reviewed', 'close_reviews', array['system']::text[], array['owner', 'admin', 'dispatcher', 'worker']::text[], array[]::text[], array[]::text[]),
  ('signed', 'cancelled', 'cancel', array['poster', 'receiver', 'platform']::text[], array['owner', 'admin']::text[], array[]::text[], array[]::text[]),
  ('scheduled', 'cancelled', 'cancel', array['poster', 'receiver', 'platform']::text[], array['owner', 'admin']::text[], array[]::text[], array[]::text[]),
  ('scheduled', 'disputed', 'open_dispute', array['poster', 'receiver']::text[], array['owner', 'admin', 'dispatcher']::text[], array[]::text[], array[]::text[]),
  ('in_progress', 'disputed', 'open_dispute', array['poster', 'receiver']::text[], array['owner', 'admin', 'dispatcher']::text[], array[]::text[], array[]::text[]),
  ('awaiting_completion', 'disputed', 'open_dispute', array['poster', 'receiver']::text[], array['owner', 'admin', 'dispatcher']::text[], array[]::text[], array[]::text[]),
  ('awaiting_settlement', 'disputed', 'open_dispute', array['poster', 'receiver']::text[], array['owner', 'admin', 'dispatcher']::text[], array[]::text[], array[]::text[]),
  ('disputed', 'in_progress', 'resolve_dispute', array['platform']::text[], array['owner', 'admin', 'dispatcher', 'worker']::text[], array[]::text[], array[]::text[]),
  ('disputed', 'awaiting_settlement', 'resolve_dispute', array['platform']::text[], array['owner', 'admin', 'dispatcher', 'worker']::text[], array['final_amount_set']::text[], array[]::text[]),
  ('disputed', 'settled', 'resolve_dispute', array['platform']::text[], array['owner', 'admin', 'dispatcher', 'worker']::text[], array['final_amount_set']::text[], array[]::text[]),
  ('disputed', 'cancelled', 'resolve_dispute', array['platform']::text[], array['owner', 'admin', 'dispatcher', 'worker']::text[], array[]::text[], array[]::text[]);

insert into private.deal_end_reasons (status, reason, allowed_by) values
  ('closed', 'withdrawn_by_receiver', array['receiver']::text[]),
  ('closed', 'declined_by_poster', array['poster']::text[]),
  ('closed', 'other_company_selected', array['system']::text[]),
  ('closed', 'post_closed', array['system']::text[]),
  ('closed', 'expired', array['system']::text[]),
  ('closed', 'platform_removed', array['platform']::text[]),
  ('cancelled', 'customer_declined_switch', array['poster', 'receiver']::text[]),
  ('cancelled', 'mutual_agreement', array['poster', 'receiver']::text[]),
  ('cancelled', 'platform_resolution', array['platform']::text[]),
  ('cancelled', 'other', array['poster', 'receiver', 'platform']::text[]);

insert into private.deal_timers (name, days) values
  ('auto_confirm_completion', 7),
  ('auto_settle', 7);

create function private.max_deals_per_company_per_post() returns int
language sql immutable set search_path = '' as $$
  select 3
$$;

insert into private.agreement_templates (template, deal_type, customer_responsible, requires_commission) values
  ('referral_v1', 'referral', 'receiver', true),
  ('subcontract_v1', 'subcontract', 'poster', false);

create function private.is_terminal_status(s public.deal_status) returns boolean
language sql immutable set search_path = '' as $$
  select s in ('reviewed', 'closed', 'cancelled')
$$;

create function private.is_committed_status(s public.deal_status) returns boolean
language sql immutable set search_path = '' as $$
  select s in ('signed', 'scheduled', 'in_progress', 'awaiting_completion', 'awaiting_settlement', 'settled', 'reviewed', 'disputed')
$$;

create function private.required_agreement_clauses() returns text[]
language sql immutable set search_path = '' as $$
  select array['scope', 'customer_responsibility', 'payment', 'free_cancel_if_customer_declines', 'customer_data', 'disputes']::text[]
$$;

create function private.commission_base() returns text
language sql immutable set search_path = '' as $$
  select 'job_amount_ex_moms'::text
$$;
-- END GENERATED: deal rules

alter table public.deals
  add constraint deals_end_reason_fk foreign key (status, end_reason) references private.deal_end_reasons (status, reason)
  match simple;

-- ---------------------------------------------------------------- 协议、报价
-- agreements 协议：转单和分包两套模板。平台存下签约时显示的条款原文和双方同意的时间。
-- 条款写进去以后就不能改：要改就再建一份。同意只能由对应公司的老板或管理员点，点了不能撤销。
create table public.agreements (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid not null references public.deals (id) on delete restrict,
  template text not null references private.agreement_templates (template),
  -- 跟哪一家接单方签的。必须等于合作的接单方
  receiver_company_id uuid not null references public.companies (id) on delete restrict,
  commission_terms jsonb check (private.valid_commission_terms(commission_terms)), -- 转单必填
  payment_due_days int not null default 14 check (payment_due_days between 0 and 365), -- 完工确认后几天内付清；结算单截止日按它算
  locale text not null default 'da' check (locale in ('da', 'en', 'zh')),
  -- 条款原文 [{key, text}]，由 core 的 renderAgreement 生成；必须含全部必备条款，且文字不为空
  clauses jsonb not null check (jsonb_typeof(clauses) = 'array'),
  created_by uuid references public.users (id) on delete set null,
  poster_accepted_at timestamptz,
  poster_accepted_by uuid references public.users (id) on delete set null,
  receiver_accepted_at timestamptz,
  receiver_accepted_by uuid references public.users (id) on delete set null,
  created_at timestamptz not null default now()
);
create index agreements_deal_idx on public.agreements (deal_id);
create index agreements_receiver_idx on public.agreements (receiver_company_id);

alter table public.deals
  add constraint deals_agreement_fk foreign key (agreement_id) references public.agreements (id);

-- 同意人必须是对应公司的老板或管理员，而且不能同时是对方公司的成员（一个人坐两边不算数）
create function private.valid_acceptor(p_user uuid, p_company uuid, p_other_company uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.memberships m where m.user_id = p_user and m.company_id = p_company
                 and m.role in ('owner', 'admin'))
     and not exists (select 1 from public.memberships m where m.user_id = p_user and m.company_id = p_other_company)
$$;

create function private.check_agreement() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_deal public.deals;
  v_tpl private.agreement_templates;
begin
  select * into v_deal from public.deals where id = new.deal_id;

  if tg_op = 'INSERT' then
    select * into v_tpl from private.agreement_templates where template = new.template;
    if v_deal.status <> 'negotiating' then
      raise exception 'agreement_only_while_negotiating';
    end if;
    if v_tpl.deal_type <> v_deal.type then
      raise exception 'agreement_template_mismatch';
    end if;
    if new.receiver_company_id <> v_deal.receiver_company_id then
      raise exception 'agreement_receiver_mismatch';
    end if;
    if v_tpl.requires_commission and new.commission_terms is null then
      raise exception 'agreement_commission_required';
    end if;
    if not (private.required_agreement_clauses() <@ array(
              select c->>'key' from jsonb_array_elements(new.clauses) c
              where jsonb_typeof(c->'text') = 'string' and length(btrim(c->>'text')) > 0)) then
      raise exception 'agreement_clauses_incomplete';
    end if;
  else
    if (new.template, new.deal_id, new.receiver_company_id, new.commission_terms, new.payment_due_days, new.clauses, new.locale)
       is distinct from (old.template, old.deal_id, old.receiver_company_id, old.commission_terms, old.payment_due_days, old.clauses, old.locale) then
      raise exception 'agreement_terms_immutable';
    end if;
    -- 同意不能撤销、不能换人。唯一例外：删除用户时外键把同意人清空（GDPR），同意时间保留
    if (old.poster_accepted_at is not null and (new.poster_accepted_at is distinct from old.poster_accepted_at
          or (new.poster_accepted_by is not null and new.poster_accepted_by is distinct from old.poster_accepted_by)))
       or (old.receiver_accepted_at is not null and (new.receiver_accepted_at is distinct from old.receiver_accepted_at
          or (new.receiver_accepted_by is not null and new.receiver_accepted_by is distinct from old.receiver_accepted_by))) then
      raise exception 'agreement_acceptance_final';
    end if;
  end if;

  if new.poster_accepted_at is not null
     and (tg_op = 'INSERT' or old.poster_accepted_at is null)
     and not private.valid_acceptor(new.poster_accepted_by, v_deal.poster_company_id, v_deal.receiver_company_id) then
    raise exception 'agreement_acceptor_not_allowed';
  end if;
  if new.receiver_accepted_at is not null
     and (tg_op = 'INSERT' or old.receiver_accepted_at is null)
     and not private.valid_acceptor(new.receiver_accepted_by, v_deal.receiver_company_id, v_deal.poster_company_id) then
    raise exception 'agreement_acceptor_not_allowed';
  end if;
  return new;
end $$;
create trigger agreements_check before insert or update on public.agreements
  for each row execute function private.check_agreement();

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

-- 报价只能由这笔合作的两家之一开
create function private.check_quote_issuer() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.deals d where d.id = new.deal_id
                 and new.issuer_company_id in (d.poster_company_id, d.receiver_company_id)) then
    raise exception 'quote_issuer_not_party';
  end if;
  return new;
end $$;
create trigger quotes_check_issuer before insert or update of issuer_company_id, deal_id on public.quotes
  for each row execute function private.check_quote_issuer();

-- ---------------------------------------------------------------- 状态机
-- 签约的前提：跟这一家接单方的协议（模板对得上合作类型），双方都由各自的老板或管理员同意。
-- 返回满足条件的那份协议；签约时记到 deals.agreement_id，结算只按它算。没有协议模板的类型签不了约。
create function private.deal_signable_agreement(p_deal public.deals) returns uuid
language sql stable security definer set search_path = '' as $$
  select a.id from public.agreements a
  join private.agreement_templates t on t.template = a.template and t.deal_type = p_deal.type
  where a.deal_id = p_deal.id
    and a.receiver_company_id = p_deal.receiver_company_id
    and a.poster_accepted_at is not null and a.receiver_accepted_at is not null
    and a.poster_accepted_by <> a.receiver_accepted_by
    and private.valid_acceptor(a.poster_accepted_by, p_deal.poster_company_id, p_deal.receiver_company_id)
    and private.valid_acceptor(a.receiver_accepted_by, p_deal.receiver_company_id, p_deal.poster_company_id)
  order by greatest(a.poster_accepted_at, a.receiver_accepted_at) desc
  limit 1
$$;

-- 生成或重算结算单。转单：返佣 = 订单不含 moms 的金额 × 签下的协议里的比例（或固定额）；
-- 其他类型：订单金额，收款方注册了 moms 再加 25%。返佣本身的 moms 等会计确认，先记 0。
-- 重新进入待结算（比如纠纷裁定后、返工后）时按最新金额重算，并清掉付款方之前点的「已付」，7 天重新计时；
-- 之前的流水号仍在合作日志里。
create function private.upsert_settlement(p_deal public.deals) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_terms jsonb;
  v_days int;
  v_amount numeric;
  v_moms numeric;
begin
  select a.commission_terms, a.payment_due_days into v_terms, v_days
    from public.agreements a where a.id = p_deal.agreement_id;
  v_terms := coalesce(v_terms, p_deal.commission_terms);
  v_days := coalesce(v_days, 14);
  v_amount := case when p_deal.type = 'referral' then private.commission_amount(v_terms, p_deal.amount) else p_deal.amount end;
  v_moms := case when p_deal.type <> 'referral'
                      and (select c.moms_registered from public.companies c where c.id = private.deal_payee(p_deal))
                 then round(p_deal.amount * 0.25, 2) else 0 end;
  if v_amount is null then
    raise exception 'settlement_amount_missing';
  end if;

  insert into public.settlements (deal_id, payer_company_id, payee_company_id, commission_amount, moms_amount, currency, due_on)
  values (p_deal.id, private.deal_payer(p_deal), private.deal_payee(p_deal), v_amount, v_moms, p_deal.currency, current_date + v_days)
  on conflict (deal_id) do update
     set commission_amount = excluded.commission_amount, moms_amount = excluded.moms_amount, due_on = excluded.due_on,
         payer_marked_paid_at = null, payer_marked_paid_by = null, payment_reference = null
   where public.settlements.status <> 'paid';
end $$;

-- 这个操作人在这笔合作里能算作哪些身份（与 core 的 actorKinds 一致）
create function private.deal_actor_kinds(p_deal public.deals, p_company uuid) returns text[]
language sql immutable set search_path = '' as $$
  select array_remove(array[
    case when p_company = p_deal.poster_company_id then 'poster' end,
    case when p_company = p_deal.receiver_company_id then 'receiver' end,
    case when p_company = (case when p_deal.type = 'referral' then p_deal.receiver_company_id else p_deal.poster_company_id end) then 'payer' end,
    case when p_company = (case when p_deal.type = 'referral' then p_deal.poster_company_id else p_deal.receiver_company_id end) then 'payee' end
  ], null)
$$;

create function private.deal_payer(p_deal public.deals) returns uuid
language sql immutable set search_path = '' as $$
  select case when p_deal.type = 'referral' then p_deal.receiver_company_id else p_deal.poster_company_id end
$$;

create function private.deal_payee(p_deal public.deals) returns uuid
language sql immutable set search_path = '' as $$
  select case when p_deal.type = 'referral' then p_deal.poster_company_id else p_deal.receiver_company_id end
$$;

create function private.timer_days(p_name text) returns int
language sql stable security definer set search_path = '' as $$
  select days from private.deal_timers where name = p_name
$$;

/*
  执行一次状态变化。只在数据库内部调用（服务端函数、触发器、定时任务），客户端调用 public.transition_deal。
  p_actor: 'company'（以 p_company 的成员 p_user 身份）、'platform'、'system'
  p_reason: 已关闭、已取消的原因，见 private.deal_end_reasons；不给就按操作人取默认值。
  错误信息与 core 的 TransitionError.code 一致。
*/
create function private.apply_transition(
  p_deal_id uuid,
  p_to public.deal_status,
  p_actor text,
  p_company uuid,
  p_user uuid,
  p_payload jsonb default '{}',
  p_reason text default null
) returns public.deals
language plpgsql security definer set search_path = '' as $$
declare
  v_deal public.deals;
  v_rule public.deal_transitions;
  v_kinds text[];
  v_acting text;
  v_role public.member_role;
  v_guard text;
  v_reason text := p_reason;
  v_sibling uuid;
  v_post_id uuid;
begin
  -- 签约时先锁帖子再锁合作，和关帖子（先帖子后合作）的顺序一致，避免死锁
  if p_to = 'signed' then
    select post_id into v_post_id from public.deals where id = p_deal_id;
    perform 1 from public.posts where id = v_post_id for update;
  end if;
  -- 改状态不动主键，用 no key update 就够，不和外键检查（评价、结算单引用合作）互相卡住
  select * into v_deal from public.deals where id = p_deal_id for no key update;
  if not found then
    raise exception 'deal_not_found';
  end if;

  if v_deal.status = p_to then
    raise exception 'same_status';
  end if;
  if private.is_terminal_status(v_deal.status) then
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

  foreach v_guard in array v_rule.guards || case when v_acting = 'system' then v_rule.system_guards else '{}'::text[] end loop
    if (v_guard = 'terms_agreed' and private.deal_signable_agreement(v_deal) is null)
       or (v_guard = 'final_amount_set' and v_deal.amount is null)
       or (v_guard = 'auto_confirm_due' and not coalesce(
             v_deal.completion_submitted_at <= now() - make_interval(days => private.timer_days('auto_confirm_completion')), false))
       or (v_guard = 'auto_settle_due' and not exists (
             select 1 from public.settlements s where s.deal_id = v_deal.id
               and s.payer_marked_paid_at <= now() - make_interval(days => private.timer_days('auto_settle')))) then
      raise exception 'guard_failed: %', v_guard;
    end if;
  end loop;

  -- 结束原因：必须属于目标状态，而且由对得上的身份写（与 core 的 reasonAllowed / defaultEndReason 一致）
  if p_to in ('closed', 'cancelled') then
    v_reason := coalesce(v_reason, case
      when p_to = 'closed' and v_acting = 'receiver' then 'withdrawn_by_receiver'
      when p_to = 'closed' and v_acting = 'poster' then 'declined_by_poster'
      when p_to = 'closed' and v_acting = 'platform' then 'platform_removed'
      when p_to = 'closed' then 'expired'
      when v_acting = 'platform' then 'platform_resolution'
      else 'other' end);
    if not exists (select 1 from private.deal_end_reasons r
                   where r.status = p_to and r.reason = v_reason and v_acting = any (r.allowed_by)) then
      raise exception 'invalid_reason';
    end if;
  elsif v_reason is not null then
    raise exception 'invalid_reason';
  end if;

  -- 签约：确认这条帖子还没有别的一笔签下（帖子已在上面锁住）
  if p_to = 'signed' then
    if exists (select 1 from public.deals d where d.post_id = v_deal.post_id and d.id <> v_deal.id
               and private.is_committed_status(d.status)) then
      raise exception 'post_already_signed';
    end if;
  end if;

  perform set_config('tendernord.in_transition', 'on', true);
  update public.deals
     set status = p_to,
         status_changed_at = now(),
         end_reason = case when p_to in ('closed', 'cancelled') then v_reason end,
         completion_submitted_at = case when p_to = 'awaiting_completion' then now() else completion_submitted_at end,
         agreement_id = case when p_to = 'signed' then private.deal_signable_agreement(v_deal) else agreement_id end
   where id = p_deal_id
  returning * into v_deal;
  perform set_config('tendernord.in_transition', 'off', true);

  insert into public.deal_events (deal_id, actor_user_id, actor_company_id, acting_as, action, from_status, to_status, payload)
  values (p_deal_id, p_user, case when p_actor = 'company' then p_company end, v_acting, v_rule.action,
          v_rule.from_status, p_to,
          coalesce(p_payload, '{}') || case when v_reason is not null then jsonb_build_object('reason', v_reason) else '{}' end);

  -- 签约后：同帖其他几笔「已选定其他公司」，帖子停止招募
  if p_to = 'signed' then
    for v_sibling in
      select d.id from public.deals d where d.post_id = v_deal.post_id and d.id <> v_deal.id and d.status = 'negotiating'
    loop
      perform private.apply_transition(v_sibling, 'closed', 'system', null, null, '{}', 'other_company_selected');
    end loop;
    update public.posts set status = 'closed' where id = v_deal.post_id and status = 'open';
  end if;

  -- 进入待结算：生成或重算结算单（见 private.upsert_settlement）
  if p_to = 'awaiting_settlement' then
    perform private.upsert_settlement(v_deal);
  end if;

  -- 结清：结算单标为已付（平台直接裁定结清时，先补一张结算单）
  if p_to = 'settled' then
    if not exists (select 1 from public.settlements where deal_id = v_deal.id) then
      perform private.upsert_settlement(v_deal);
    end if;
    update public.settlements
       set status = 'paid', paid_at = now(),
           payee_confirmed_at = case when v_acting = 'payee' then now() else payee_confirmed_at end
     where deal_id = v_deal.id;
  end if;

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
  p_payload jsonb default '{}',
  p_reason text default null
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
    -- 不是这笔合作的两家之一：一律说找不到，不透露别人合作的状态
    if not exists (select 1 from public.deals d where d.id = p_deal_id
                   and p_acting_company_id in (d.poster_company_id, d.receiver_company_id)) then
      raise exception 'deal_not_found';
    end if;
    return private.apply_transition(p_deal_id, p_to, 'company', p_acting_company_id, v_uid, p_payload, p_reason);
  end if;

  if v_uid is not null and exists (select 1 from public.platform_staff s where s.user_id = v_uid) then
    return private.apply_transition(p_deal_id, p_to, 'platform', null, v_uid, p_payload, p_reason);
  end if;

  if v_uid is null and auth.role() = 'service_role' then
    return private.apply_transition(p_deal_id, p_to, 'system', null, null, p_payload, p_reason);
  end if;

  raise exception 'actor_not_allowed';
end $$;

/*
  点感兴趣：给这家公司开一笔「洽谈中」的合作。
  调用人必须是这家公司的老板、管理员或调度；公司必须已认证；帖子必须在招募中，且不是自己的帖子。
*/
create function public.express_interest(p_post_id uuid, p_company_id uuid, p_note text default null)
returns public.deals
language plpgsql security definer set search_path = '' as $$
declare
  v_post public.posts;
  v_deal public.deals;
begin
  if not exists (select 1 from public.memberships m where m.user_id = auth.uid() and m.company_id = p_company_id
                 and m.role in ('owner', 'admin', 'dispatcher')) then
    raise exception 'not_allowed';
  end if;
  if not exists (select 1 from public.companies c where c.id = p_company_id and c.verification_status = 'verified') then
    raise exception 'company_not_verified';
  end if;
  -- 锁住帖子（no key update：并发点感兴趣时排队，而不是互相等着升级锁、死锁）
  select * into v_post from public.posts where id = p_post_id for no key update;
  if not found or v_post.status <> 'open'
     or not exists (select 1 from public.companies c where c.id = v_post.company_id and c.verification_status = 'verified') then
    raise exception 'post_not_open';
  end if;
  if not private.deal_type_open(v_post.type) then
    raise exception 'deal_type_not_open';
  end if;
  -- 自己的帖子：同一家公司，或者调用人本人也是发帖公司的成员
  if v_post.company_id = p_company_id
     or exists (select 1 from public.memberships m where m.user_id = auth.uid() and m.company_id = v_post.company_id) then
    raise exception 'own_post';
  end if;
  if exists (select 1 from public.deals d where d.post_id = p_post_id and d.receiver_company_id = p_company_id
             and d.status not in ('closed', 'cancelled')) then
    raise exception 'already_interested';
  end if;
  if (select count(*) from public.deals d where d.post_id = p_post_id and d.receiver_company_id = p_company_id)
     >= private.max_deals_per_company_per_post() then
    raise exception 'too_many_attempts';
  end if;

  insert into public.deals (post_id, type, poster_company_id, receiver_company_id, commission_terms, note)
  values (v_post.id, v_post.type, v_post.company_id, p_company_id, v_post.commission_terms, nullif(btrim(p_note), ''))
  returning * into v_deal;

  insert into public.deal_events (deal_id, actor_user_id, actor_company_id, acting_as, action, from_status, to_status)
  values (v_deal.id, auth.uid(), p_company_id, 'receiver', 'express_interest', null, 'negotiating');
  return v_deal;
end $$;

/*
  接单方点完工：填订单最终金额（不含 moms），从「已排期」或「进行中」进入「待确认完工」，在同一个事务里完成。
  点完以后金额就锁住，返佣按它算。
*/
create function public.submit_completion(p_deal_id uuid, p_amount_ex_moms numeric, p_acting_company_id uuid,
                                         p_payload jsonb default '{}')
returns public.deals
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.memberships m where m.company_id = p_acting_company_id and m.user_id = auth.uid())
     or not exists (select 1 from public.deals d where d.id = p_deal_id and d.receiver_company_id = p_acting_company_id) then
    raise exception 'deal_not_found';
  end if;
  if p_amount_ex_moms is null or p_amount_ex_moms <= 0 or p_amount_ex_moms >= 100000000
     or round(p_amount_ex_moms, 2) <> p_amount_ex_moms then
    raise exception 'invalid_amount';
  end if;
  update public.deals set amount = p_amount_ex_moms
   where id = p_deal_id and status in ('scheduled', 'in_progress');
  return public.transition_deal(p_deal_id, 'awaiting_completion', p_acting_company_id,
                                coalesce(p_payload, '{}') || jsonb_build_object('amount_ex_moms', p_amount_ex_moms));
end $$;

/*
  定时任务：满 7 天没人确认也没提异议的，自动确认完工、自动结清。返回推进了几笔。
  每一笔单独处理：某一笔出错只记到 private.due_transition_failures，不影响其他几笔；
  正被别的事务锁着的（比如有人正在提异议）这次跳过，下一轮再看。
  Supabase 上由 pg_cron 每小时跑一次（见迁移 6 末尾）。
*/
create function private.run_due_transitions() returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
  v_target public.deal_status;
  v_count int := 0;
begin
  for v_id, v_target in
    select d.id, 'awaiting_settlement'::public.deal_status from public.deals d
    where d.status = 'awaiting_completion'
      and d.completion_submitted_at <= now() - make_interval(days => private.timer_days('auto_confirm_completion'))
    union all
    select d.id, 'settled'::public.deal_status from public.deals d join public.settlements s on s.deal_id = d.id
    where d.status = 'awaiting_settlement'
      and s.payer_marked_paid_at <= now() - make_interval(days => private.timer_days('auto_settle'))
  loop
    begin
      perform 1 from public.deals where id = v_id for no key update skip locked;
      if found then
        perform private.apply_transition(v_id, v_target, 'system', null, null, '{"auto":true}');
        v_count := v_count + 1;
      end if;
    exception when others then
      insert into private.due_transition_failures (deal_id, target, error) values (v_id, v_target, sqlerrm);
    end;
  end loop;
  return v_count;
end $$;

-- 帖子关闭：同帖还在洽谈的几笔一起关掉（原因「帖子关闭」）
create function private.after_post_closed() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
begin
  for v_id in select d.id from public.deals d where d.post_id = new.id and d.status = 'negotiating' loop
    perform private.apply_transition(v_id, 'closed', 'system', null, null, '{}', 'post_closed');
  end loop;
  return null;
end $$;
create trigger posts_after_closed after update of status on public.posts
  for each row when (new.status = 'closed' and old.status <> 'closed')
  execute function private.after_post_closed();

-- 帖子的改动规则（以服务端身份运行：要看到这条帖子下的全部合作，不受调用人的行级安全限制）
create function private.guard_post_change() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if old.status <> 'draft' and new.status = 'draft' then
    raise exception 'post_cannot_return_to_draft';
  end if;
  -- 有没结束的合作时，不能改类型和返佣条件
  if (new.commission_terms is distinct from old.commission_terms or new.type is distinct from old.type)
     and exists (select 1 from public.deals d where d.post_id = old.id and d.status not in ('closed', 'cancelled')) then
    raise exception 'post_has_active_deal';
  end if;
  -- 已经签下一家时，不能重新开始招募
  if old.status = 'closed' and new.status = 'open'
     and exists (select 1 from public.deals d where d.post_id = old.id and private.is_committed_status(d.status)) then
    raise exception 'post_already_signed';
  end if;
  return new;
end $$;
create trigger posts_guard_change before update on public.posts
  for each row execute function private.guard_post_change();

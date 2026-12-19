-- Tendernord v0.1 · 5/6 评价、信用、结算、通知、招标信号、行情价格

create table public.reviews (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid not null references public.deals (id) on delete restrict,
  reviewer_company_id uuid not null references public.companies (id) on delete cascade,
  reviewee_company_id uuid not null references public.companies (id) on delete cascade,
  reviewer_user_id uuid references public.users (id) on delete set null,
  score smallint not null check (score between 1 and 5),
  body text check (length(body) <= 2000),
  created_at timestamptz not null default now(),
  check (reviewer_company_id <> reviewee_company_id),
  unique (deal_id, reviewer_company_id)
);
create index reviews_reviewee_idx on public.reviews (reviewee_company_id, created_at desc);

-- 评价必须来自合作的一方、给另一方，且合作已结清
create function private.check_review() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_deal public.deals;
begin
  select * into v_deal from public.deals where id = new.deal_id;
  if v_deal.status <> 'settled' then
    raise exception 'review_requires_settled_deal';
  end if;
  if not ((new.reviewer_company_id = v_deal.poster_company_id and new.reviewee_company_id = v_deal.receiver_company_id)
       or (new.reviewer_company_id = v_deal.receiver_company_id and new.reviewee_company_id = v_deal.poster_company_id)) then
    raise exception 'review_parties_mismatch';
  end if;
  return new;
end $$;
create trigger reviews_check before insert on public.reviews
  for each row execute function private.check_review();

-- 双方都评完，合作走到「已评价」
create function private.after_review_insert() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_status public.deal_status;
begin
  -- 先锁住合作，两条评价同时写入时也只会有一次推进
  select status into v_status from public.deals where id = new.deal_id for update;
  if v_status = 'settled' and (select count(*) from public.reviews r where r.deal_id = new.deal_id) = 2 then
    perform private.apply_transition(new.deal_id, 'reviewed', 'system', null, null, jsonb_build_object('reason', 'both_reviewed'));
  end if;
  return null;
end $$;
-- 延迟到提交时运行：并发的两条评价，后提交的那一条一定能看到前一条
create constraint trigger reviews_after_insert after insert on public.reviews
  deferrable initially deferred
  for each row execute function private.after_review_insert();

-- trust_scores 信用：每天重算一次
create table public.trust_scores (
  company_id uuid primary key references public.companies (id) on delete cascade,
  metrics jsonb not null default '{}', -- CVR 认证、保险、成立年限、完成单数、评价、响应速度、返佣按时结清率
  score numeric(5, 2) not null default 0 check (score between 0 and 100),
  computed_at timestamptz not null default now()
);

-- settlements 结算：v0.1 只记账，v0.2 接 Stripe Connect
create table public.settlements (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid not null unique references public.deals (id) on delete restrict,
  payer_company_id uuid not null references public.companies (id) on delete restrict,
  payee_company_id uuid not null references public.companies (id) on delete restrict,
  commission_amount numeric(12, 2) not null check (commission_amount >= 0), -- 应付返佣（或应付款），不含 moms
  moms_amount numeric(12, 2) not null default 0 check (moms_amount >= 0),
  platform_fee numeric(12, 2) not null default 0 check (platform_fee >= 0),
  currency char(3) not null default 'DKK',
  due_on date not null,
  status public.settlement_status not null default 'pending',
  paid_at timestamptz,
  payment_reference text,
  stripe_payment_intent_id text unique,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (payer_company_id <> payee_company_id),
  check ((status = 'paid') = (paid_at is not null))
);
create index settlements_payer_idx on public.settlements (payer_company_id, status);
create index settlements_payee_idx on public.settlements (payee_company_id, status);
create trigger settlements_touch before update on public.settlements
  for each row execute function private.touch_updated_at();

create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.users (id) on delete cascade,
  kind text not null,
  payload jsonb not null default '{}',
  is_marketing boolean not null default false, -- 营销类：只发给 marketing_opt_in_at 不为空的用户
  read_at timestamptz,
  created_at timestamptz not null default now()
);
create index notifications_user_idx on public.notifications (user_id, created_at desc);

-- 营销类通知只能发给单独同意过的用户（markedsføringsloven §10）
create function private.check_marketing_consent() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.is_marketing and not exists (
    select 1 from public.users u where u.id = new.user_id and u.marketing_opt_in_at is not null) then
    raise exception 'marketing_consent_missing';
  end if;
  return new;
end $$;
create trigger notifications_marketing_consent before insert on public.notifications
  for each row execute function private.check_marketing_consent();

-- tender_signals 招标信号：沿用原来 Tendernord 的 TED 数据管线（legacy/tender-radar），之后加 udbud.dk
create table public.tender_signals (
  id uuid primary key default gen_random_uuid(),
  source public.tender_source not null,
  notice_number text not null, -- TED publication-number，如 884881-2026
  notice_kind public.tender_notice_kind not null,
  title text not null,
  buyer_name text,
  buyer_country char(3), -- ISO3，如 DNK
  winner_names text[] not null default '{}', -- 完整中标方列表（旧网站只显示前三个）
  amount numeric(16, 2) check (amount is null or amount >= 0), -- 招标：预估值；中标：合同总额。币种不一致时为空
  currency char(3),
  cpv_codes text[] not null default '{}',
  nuts_codes text[] not null default '{}',
  region text,
  published_on date,
  deadline_at timestamptz,
  bids_received int check (bids_received is null or bids_received >= 0),
  url text,
  raw jsonb,
  ingested_at timestamptz not null default now(),
  unique (source, notice_number),
  check (amount is null or currency is not null)
);
create index tender_signals_published_idx on public.tender_signals (published_on desc);
create index tender_signals_cpv_idx on public.tender_signals using gin (cpv_codes);
create index tender_signals_deadline_idx on public.tender_signals (deadline_at) where notice_kind = 'open';

-- price_index 行情价格：从报价和结算里算出的成交中位价，样本太少不显示
create table public.price_index (
  id uuid primary key default gen_random_uuid(),
  category_id uuid not null references public.categories (id) on delete cascade,
  region text not null,
  pricing_unit text not null,
  month date not null check (extract(day from month) = 1),
  median_price numeric(12, 2) not null check (median_price >= 0),
  sample_size int not null check (sample_size >= 0),
  computed_at timestamptz not null default now(),
  unique (category_id, region, pricing_unit, month)
);

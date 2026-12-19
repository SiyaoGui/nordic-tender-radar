-- Tendernord v0.1 · 2/6 公司、用户、成员、行业、邀请

-- users 用户：Supabase 登录账号的资料。一个人可以属于好几家公司。
create table public.users (
  id uuid primary key references auth.users (id) on delete cascade,
  display_name text not null default '' check (length(display_name) <= 120),
  locale text not null default 'da' check (locale in ('da', 'en', 'zh')),
  login_method text not null default 'email' check (login_method in ('email', 'magic_link', 'google', 'apple', 'mitid')),
  -- 营销法第 10 条：营销类通知要单独勾选同意，记下同意时间；撤回时清空
  marketing_opt_in_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create trigger users_touch before update on public.users
  for each row execute function private.touch_updated_at();

-- 新登录账号自动建资料行
create function private.handle_new_auth_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.users (id, display_name, locale)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'display_name', ''),
    case when new.raw_user_meta_data->>'locale' in ('da', 'en', 'zh') then new.raw_user_meta_data->>'locale' else 'da' end
  )
  on conflict (id) do nothing;
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function private.handle_new_auth_user();

-- categories 行业：名称三语、上级行业、计价单位、字段模板（表单定义，加行业不改表）
create table public.categories (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique check (slug ~ '^[a-z0-9-]+$'),
  parent_id uuid references public.categories (id) on delete restrict,
  name jsonb not null check (name ? 'da' and name ? 'en' and name ? 'zh'),
  pricing_unit text not null check (pricing_unit in ('job', 'hour', 'm2', 'room', 'day', 'item', 'person')),
  field_template jsonb not null default '{"fields": []}' check (jsonb_typeof(field_template->'fields') = 'array'),
  sort_order int not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
create index categories_parent_idx on public.categories (parent_id);

-- companies 公司：平台上的每个账号都是一家公司，必须有 CVR
create table public.companies (
  id uuid primary key default gen_random_uuid(),
  cvr text not null unique check (cvr ~ '^[0-9]{8}$'),
  name text not null check (length(btrim(name)) between 1 and 200),
  address text,
  postcode text check (postcode ~ '^[0-9]{4}$'),
  city text,
  location extensions.geography(point, 4326),
  service_postcodes text[] not null default '{}' check (array_position(service_postcodes, null) is null),
  cvr_industry_code text, -- 丹麦行业代码 DB07，来自 CVR
  category_ids uuid[] not null default '{}',
  founded_on date,
  moms_registered boolean not null default false,
  verification_status public.verification_status not null default 'pending',
  verified_at timestamptz,
  insurance_document_path text, -- Storage 路径，只有本公司和平台能看
  insurance_valid_until date,
  stripe_account_id text unique, -- 只有服务端能看
  logo_path text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((verification_status = 'verified') = (verified_at is not null))
);
create index companies_location_idx on public.companies using gist (location);
create index companies_service_postcodes_idx on public.companies using gin (service_postcodes);
create index companies_category_ids_idx on public.companies using gin (category_ids);
create trigger companies_touch before update on public.companies
  for each row execute function private.touch_updated_at();

-- memberships 成员：用户、公司、角色。一次登录，按角色显示不同界面。
create table public.memberships (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.users (id) on delete cascade,
  company_id uuid not null references public.companies (id) on delete cascade,
  role public.member_role not null,
  created_at timestamptz not null default now(),
  unique (user_id, company_id)
);
create index memberships_company_idx on public.memberships (company_id);

-- 每家公司至少留一位老板
create function private.keep_one_owner() returns trigger
language plpgsql set search_path = '' as $$
declare
  v_company uuid := old.company_id;
begin
  if old.role = 'owner' and (tg_op = 'DELETE' or new.role <> 'owner' or new.company_id <> old.company_id) then
    if not exists (
      select 1 from public.memberships m
      where m.company_id = v_company and m.role = 'owner' and m.id <> old.id
    ) and exists (select 1 from public.companies c where c.id = v_company) then
      raise exception 'last_owner' using hint = '每家公司至少要有一位老板';
    end if;
  end if;
  return coalesce(new, old);
end $$;
create trigger memberships_keep_one_owner before update or delete on public.memberships
  for each row execute function private.keep_one_owner();

-- 平台运营人员（认证审核、纠纷处理）。只由服务端维护。
create table public.platform_staff (
  user_id uuid primary key references public.users (id) on delete cascade,
  role text not null default 'support' check (role in ('admin', 'support')),
  created_at timestamptz not null default now()
);

-- invites 邀请：记录谁带来了谁
create table public.invites (
  id uuid primary key default gen_random_uuid(),
  inviter_company_id uuid not null references public.companies (id) on delete cascade,
  inviter_user_id uuid references public.users (id) on delete set null,
  code text not null unique default replace(gen_random_uuid()::text, '-', ''),
  source_post_id uuid, -- 外键在 posts 建好后加
  accepted_company_id uuid references public.companies (id) on delete set null,
  accepted_user_id uuid references public.users (id) on delete set null,
  accepted_at timestamptz,
  expires_at timestamptz not null default now() + interval '30 days',
  created_at timestamptz not null default now()
);
create index invites_inviter_idx on public.invites (inviter_company_id);

-- 第一版的行业（首页图标格第一页）
insert into public.categories (slug, name, pricing_unit, sort_order) values
  ('cleaning',        '{"da":"Rengøring","en":"Cleaning","zh":"清洁"}', 'm2', 10),
  ('painting',        '{"da":"Maling","en":"Painting","zh":"刷漆"}', 'm2', 20),
  ('flooring',        '{"da":"Gulv","en":"Flooring","zh":"地板"}', 'm2', 30),
  ('gardening',       '{"da":"Have og grønne områder","en":"Gardening","zh":"园艺"}', 'hour', 40),
  ('moving',          '{"da":"Flytning og fraflytning","en":"Moving and move-out","zh":"搬家和退租"}', 'job', 50),
  ('plumbing-electrical', '{"da":"VVS og el","en":"Plumbing and electrical","zh":"水电维修"}', 'hour', 60),
  ('window-cleaning', '{"da":"Vinduespudsning","en":"Window cleaning","zh":"窗户清洁"}', 'item', 70),
  ('pest-control',    '{"da":"Skadedyrsbekæmpelse","en":"Pest control","zh":"消杀"}', 'job', 80),
  ('training',        '{"da":"Uddannelse og kurser","en":"Education and training","zh":"教育培训"}', 'person', 90);

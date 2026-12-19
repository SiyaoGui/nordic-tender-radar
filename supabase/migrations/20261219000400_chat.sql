-- Tendernord v0.1 · 4/6 聊天
-- 一对公司一个会话，里面每笔合作是一张卡片。卡片只存引用（哪笔合作、哪张报价），显示时读当前状态。

create table public.conversations (
  id uuid primary key default gen_random_uuid(),
  company_a_id uuid not null references public.companies (id) on delete cascade,
  company_b_id uuid not null references public.companies (id) on delete cascade,
  last_message_at timestamptz,
  last_message_preview text check (length(last_message_preview) <= 200),
  created_at timestamptz not null default now(),
  check (company_a_id < company_b_id), -- 一对公司只有一种写法
  unique (company_a_id, company_b_id)
);
create index conversations_b_idx on public.conversations (company_b_id);

-- 会话成员：未读数按每个成员单独算；会话能分配给员工（团队收件箱）
create table public.conversation_members (
  conversation_id uuid not null references public.conversations (id) on delete cascade,
  user_id uuid not null references public.users (id) on delete cascade,
  company_id uuid not null references public.companies (id) on delete cascade,
  unread_count int not null default 0 check (unread_count >= 0),
  last_read_at timestamptz,
  is_assigned boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (conversation_id, user_id)
);
create index conversation_members_user_idx on public.conversation_members (user_id);

-- 成员的公司必须是会话双方之一，且用户确实是该公司成员
create function private.check_conversation_member() returns trigger
language plpgsql set search_path = '' as $$
begin
  if not exists (
    select 1 from public.conversations c
    where c.id = new.conversation_id and new.company_id in (c.company_a_id, c.company_b_id)
  ) then
    raise exception 'company_not_in_conversation';
  end if;
  if not exists (select 1 from public.memberships m where m.user_id = new.user_id and m.company_id = new.company_id) then
    raise exception 'user_not_in_company';
  end if;
  return new;
end $$;
create trigger conversation_members_check before insert or update of company_id, user_id, conversation_id
  on public.conversation_members for each row execute function private.check_conversation_member();

create table public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations (id) on delete cascade,
  sender_user_id uuid references public.users (id) on delete set null,
  sender_company_id uuid references public.companies (id) on delete set null,
  kind public.message_kind not null,
  body text check (length(body) <= 10000),
  attachment jsonb check (attachment is null or jsonb_typeof(attachment) = 'object'), -- Storage 路径、类型、大小，或位置坐标
  card_kind public.card_kind,
  deal_id uuid references public.deals (id) on delete set null,
  quote_id uuid references public.quotes (id) on delete set null,
  created_at timestamptz not null default now(),
  check (kind <> 'text' or (body is not null and length(btrim(body)) > 0)),
  check (kind not in ('image', 'file', 'location') or attachment is not null),
  check ((kind = 'card') = (card_kind is not null)),
  check (kind <> 'card' or deal_id is not null),
  check (card_kind <> 'quote' or quote_id is not null),
  check (kind = 'system' or sender_company_id is not null)
);
create index messages_conversation_idx on public.messages (conversation_id, created_at desc);
create index messages_deal_idx on public.messages (deal_id) where deal_id is not null;

-- 新消息：更新会话的最后一条，给其他成员加未读
create function private.after_message_insert() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.conversations
     set last_message_at = new.created_at,
         last_message_preview = left(coalesce(case when new.kind = 'text' then new.body end, '[' || new.kind::text || ']'), 200)
   where id = new.conversation_id;
  update public.conversation_members
     set unread_count = unread_count + 1
   where conversation_id = new.conversation_id
     and user_id is distinct from new.sender_user_id;
  return null;
end $$;
create trigger messages_after_insert after insert on public.messages
  for each row execute function private.after_message_insert();

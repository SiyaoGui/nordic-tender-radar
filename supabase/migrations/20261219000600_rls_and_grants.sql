-- Tendernord v0.1 · 6/6 行级安全（RLS）和权限
-- 原则：
--   1. 一家公司只能看到自己的数据；私密字段只对签约双方开放。
--   2. 状态、钱、信用相关的表，客户端只读；写入走服务端函数（service_role 或 security definer）。
--   3. 先收回 Supabase 默认给 anon/authenticated 的全部表权限，再按列逐个授予。
--      以后新增的表也要在迁移里显式授权。

-- ---------------------------------------------------------------- 辅助函数
create function private.my_company_ids() returns uuid[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(m.company_id), '{}') from public.memberships m where m.user_id = auth.uid()
$$;

create function private.is_member(p_company uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.memberships m where m.user_id = auth.uid() and m.company_id = p_company)
$$;

create function private.has_role(p_company uuid, p_roles public.member_role[]) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.memberships m
    where m.user_id = auth.uid() and m.company_id = p_company and m.role = any (p_roles))
$$;

create function private.is_staff() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.platform_staff s where s.user_id = auth.uid())
$$;

create function private.is_deal_party(p_deal uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.deals d
    join public.memberships m on m.user_id = auth.uid()
     and m.company_id in (d.poster_company_id, d.receiver_company_id)
    where d.id = p_deal)
$$;

-- 防绕单：终端客户信息只给发单方，以及签下的那一家接单方（一条帖子最多一家）
create function private.can_see_post_private(p_post uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
      select 1 from public.posts p
      join public.memberships m on m.company_id = p.company_id and m.user_id = auth.uid()
      where p.id = p_post)
    or exists (
      select 1 from public.deals d
      join public.memberships m on m.company_id = d.receiver_company_id and m.user_id = auth.uid()
      where d.post_id = p_post and private.is_committed_status(d.status))
$$;

create function private.is_conversation_participant(p_conversation uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.conversations c
    join public.memberships m on m.user_id = auth.uid() and m.company_id in (c.company_a_id, c.company_b_id)
    where c.id = p_conversation)
$$;

-- 能看到某个用户的名字：自己、同公司同事、同一会话里的人
create function private.can_see_user(p_user uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_user = auth.uid()
    or exists (
      select 1 from public.memberships a join public.memberships b on a.company_id = b.company_id
      where a.user_id = auth.uid() and b.user_id = p_user)
    or exists (
      select 1 from public.conversation_members cm
      where cm.user_id = p_user and private.is_conversation_participant(cm.conversation_id))
$$;

/*
  「约 N 公里」：从调用人自己公司的地址到帖子所在网格点的距离。5 公里以内四舍五入到整公里（最少 1），
  再远按 5 公里一档。只用约 2 公里的网格点，不用精确位置；签约前前端只拿得到邮编和这个数。
*/
create function public.post_distance_km(p_post_id uuid, p_from_company_id uuid) returns int
language sql stable security definer set search_path = '' as $$
  select case when d < 4.5 then greatest(1, round(d)::int) else (round(d / 5) * 5)::int end
  from (select extensions.st_distance(p.grid_location, c.location) / 1000 as d
  from public.posts p
  join public.companies c on c.id = p_from_company_id
  where p.id = p_post_id
    and private.is_member(p_from_company_id)
    and c.verification_status = 'verified' -- 公司地址由服务端按 CVR 填，认证过的公司才有固定的参照点
    and (p.status = 'open' or private.is_member(p.company_id))
    and p.grid_location is not null and c.location is not null) x
$$;

revoke all on all functions in schema private from public;
grant execute on function
  private.my_company_ids(), private.is_member(uuid), private.has_role(uuid, public.member_role[]),
  private.is_staff(), private.is_deal_party(uuid), private.can_see_post_private(uuid),
  private.is_conversation_participant(uuid), private.can_see_user(uuid),
  private.valid_commission_terms(jsonb), private.public_fields_ok(jsonb), private.deal_type_open(public.post_type)
to anon, authenticated, service_role;

revoke all on function public.transition_deal(uuid, public.deal_status, uuid, jsonb, text) from public, anon;
grant execute on function public.transition_deal(uuid, public.deal_status, uuid, jsonb, text) to authenticated, service_role;
revoke all on function public.express_interest(uuid, uuid, text) from public, anon;
grant execute on function public.express_interest(uuid, uuid, text) to authenticated;
revoke all on function public.submit_completion(uuid, numeric, uuid, jsonb) from public, anon;
grant execute on function public.submit_completion(uuid, numeric, uuid, jsonb) to authenticated;
revoke all on function public.mark_payment_sent(uuid, text, uuid) from public, anon;
grant execute on function public.mark_payment_sent(uuid, text, uuid) to authenticated;
revoke all on function public.post_distance_km(uuid, uuid) from public, anon;
grant execute on function public.post_distance_km(uuid, uuid) to authenticated;

-- ---------------------------------------------------------------- 先全部收回
revoke all on all tables in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;

-- 以后新建的表、函数、序列默认也不对客户端开放（Supabase 默认是全开的）
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke all on sequences from anon, authenticated;
alter default privileges in schema public revoke execute on functions from public, anon, authenticated;
alter default privileges in schema private revoke execute on functions from public;
alter default privileges revoke execute on functions from public; -- Postgres 本身默认给 PUBLIC 执行权

do $$
declare t text;
begin
  foreach t in array array[
    'users', 'companies', 'memberships', 'platform_staff', 'categories', 'invites',
    'posts', 'post_private_fields', 'deals', 'deal_events', 'agreements', 'quotes',
    'deal_transitions', 'conversations', 'conversation_members', 'messages',
    'reviews', 'trust_scores', 'settlements', 'notifications', 'tender_signals', 'price_index'
  ] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('alter table public.%I force row level security', t);
  end loop;
end $$;

-- ---------------------------------------------------------------- users
grant select (id, display_name, locale, created_at) on public.users to authenticated;
grant update (display_name, locale) on public.users to authenticated;
create policy users_select on public.users for select to authenticated
  using (private.can_see_user(id));
create policy users_update_self on public.users for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

-- 自己的完整资料（含营销同意时间），别人的这几列看不到
create function public.my_profile() returns public.users
language sql stable security definer set search_path = '' as $$
  select * from public.users where id = auth.uid()
$$;
revoke all on function public.my_profile() from public, anon;
grant execute on function public.my_profile() to authenticated;

-- 营销同意（markedsføringsloven §10）：时间由服务端记，客户端不能倒填
create function public.set_marketing_consent(p_consent boolean) returns public.users
language sql volatile security definer set search_path = '' as $$
  update public.users set marketing_opt_in_at = case when p_consent then now() end
   where id = auth.uid()
  returning *
$$;
revoke all on function public.set_marketing_consent(boolean) from public, anon;
grant execute on function public.set_marketing_consent(boolean) to authenticated;

-- ---------------------------------------------------------------- categories（公开）
grant select on public.categories to anon, authenticated;
create policy categories_select on public.categories for select to anon, authenticated
  using (is_active);

-- ---------------------------------------------------------------- companies
-- 公开资料：认证过的公司谁都能看（公开页要被搜索引擎收录）；stripe_account_id、保险文件路径不对客户端开放
grant select (id, cvr, name, address, postcode, city, location, service_postcodes, cvr_industry_code,
              category_ids, founded_on, moms_registered, verification_status, verified_at,
              insurance_valid_until, logo_path, created_at)
  on public.companies to anon, authenticated;
-- 地址和坐标由服务端按 CVR 登记的地址填（第 2 步），客户端不能改：距离要有固定的参照点
grant update (service_postcodes, category_ids, logo_path)
  on public.companies to authenticated;
create policy companies_select_public on public.companies for select to anon, authenticated
  using (verification_status = 'verified');
create policy companies_select_member on public.companies for select to authenticated
  using (private.is_member(id) or private.is_staff());
create policy companies_update_manager on public.companies for update to authenticated
  using (private.has_role(id, array['owner', 'admin']::public.member_role[]))
  with check (private.has_role(id, array['owner', 'admin']::public.member_role[]));
-- 新建公司在第 2 步由服务端函数完成（CVR 校验 + 第一位老板），客户端不能直接插入

-- ---------------------------------------------------------------- memberships
-- 加人只能走服务端（第 2 步：邀请链接，被邀请人自己接受），客户端不能把任何人直接塞进公司
grant select, delete on public.memberships to authenticated;
grant update (role) on public.memberships to authenticated;
create policy memberships_select on public.memberships for select to authenticated
  using (user_id = auth.uid() or private.is_member(company_id) or private.is_staff());
create policy memberships_update on public.memberships for update to authenticated
  using (
    private.has_role(company_id, array['owner']::public.member_role[])
    or (private.has_role(company_id, array['admin']::public.member_role[]) and role <> 'owner'))
  with check (
    private.has_role(company_id, array['owner']::public.member_role[])
    or (private.has_role(company_id, array['admin']::public.member_role[]) and role <> 'owner'));
create policy memberships_delete on public.memberships for delete to authenticated
  using (
    user_id = auth.uid() -- 自己退出
    or private.has_role(company_id, array['owner']::public.member_role[])
    or (private.has_role(company_id, array['admin']::public.member_role[]) and role <> 'owner'));

-- ---------------------------------------------------------------- platform_staff
grant select on public.platform_staff to authenticated;
create policy platform_staff_select_self on public.platform_staff for select to authenticated
  using (user_id = auth.uid());

-- ---------------------------------------------------------------- invites
grant select (id, inviter_company_id, inviter_user_id, code, source_post_id, accepted_company_id, accepted_at, expires_at, created_at)
  on public.invites to authenticated;
grant insert (inviter_company_id, inviter_user_id, source_post_id) on public.invites to authenticated;
create policy invites_select on public.invites for select to authenticated
  using (private.is_member(inviter_company_id));
create policy invites_insert on public.invites for insert to authenticated
  with check (private.is_member(inviter_company_id) and inviter_user_id = auth.uid()
    and (source_post_id is null or exists (
      select 1 from public.posts p where p.id = invites.source_post_id and p.company_id = invites.inviter_company_id)));

-- ---------------------------------------------------------------- posts
-- 签约前不露位置：精确坐标（location）、网格点（grid_location）、发帖人都不开放读取，连发帖公司自己也读不到坐标
-- （位置只写不读）。前端拿到的只有邮编、区域名，和 post_distance_km 算出的「约 N 公里」。
grant select (id, company_id, type, category_id, title, description, public_fields, photo_paths, region, postcode,
              starts_on, ends_on, commission_terms, budget_amount, currency, end_customer_consent, status, interest_count,
              published_at, created_at, updated_at)
  on public.posts to anon, authenticated;
-- 公开时间（published_at）、同意时间由服务端记，不在授权里
grant insert (id, company_id, author_user_id, type, category_id, title, description, public_fields, photo_paths,
              region, postcode, location, starts_on, ends_on, commission_terms, budget_amount, currency,
              end_customer_consent, status)
  on public.posts to authenticated;
grant update (category_id, title, description, public_fields, photo_paths, region, postcode, location,
              starts_on, ends_on, commission_terms, budget_amount, end_customer_consent, status)
  on public.posts to authenticated;
create policy posts_select_open on public.posts for select to anon, authenticated
  using (status = 'open' and exists (
    select 1 from public.companies c where c.id = posts.company_id and c.verification_status = 'verified'));
create policy posts_select_own on public.posts for select to authenticated
  using (private.is_member(company_id) or private.is_staff());
create policy posts_insert on public.posts for insert to authenticated
  with check (
    private.has_role(company_id, array['owner', 'admin', 'dispatcher']::public.member_role[])
    and author_user_id = auth.uid()
    and status in ('draft', 'open')
    and private.deal_type_open(type)); -- v1 只开转单和找分包
create policy posts_update on public.posts for update to authenticated
  using (private.has_role(company_id, array['owner', 'admin', 'dispatcher']::public.member_role[]))
  with check (private.has_role(company_id, array['owner', 'admin', 'dispatcher']::public.member_role[]));

-- ---------------------------------------------------------------- post_private_fields（防绕单）
grant select on public.post_private_fields to authenticated;
grant insert (post_id, end_customer_name, end_customer_phone, end_customer_email, street_address, extra, delete_after)
  on public.post_private_fields to authenticated;
grant update (end_customer_name, end_customer_phone, end_customer_email, street_address, extra, delete_after)
  on public.post_private_fields to authenticated;
create policy post_private_select on public.post_private_fields for select to authenticated
  using (private.can_see_post_private(post_id) or private.is_staff());
create policy post_private_insert on public.post_private_fields for insert to authenticated
  with check (exists (
    select 1 from public.posts p where p.id = post_private_fields.post_id
      and private.has_role(p.company_id, array['owner', 'admin', 'dispatcher']::public.member_role[])));
create policy post_private_update on public.post_private_fields for update to authenticated
  using (exists (
    select 1 from public.posts p where p.id = post_private_fields.post_id
      and private.has_role(p.company_id, array['owner', 'admin', 'dispatcher']::public.member_role[])));

-- 点感兴趣走 public.express_interest（建一笔洽谈中的合作），没有单独的「感兴趣」表

-- ---------------------------------------------------------------- 合作：客户端只读，写入走服务端
-- 每笔合作只有两家公司：发单方和这一家接单方。同帖的其他候选公司互相看不到。
grant select on public.deals, public.deal_events, public.agreements, public.quotes to authenticated;
create policy deals_select on public.deals for select to authenticated
  using (private.is_member(poster_company_id) or private.is_member(receiver_company_id) or private.is_staff());
create policy deal_events_select on public.deal_events for select to authenticated
  using (private.is_deal_party(deal_id) or private.is_staff());
-- 协议和报价跟着合作走：每笔合作只有发单方和这一家接单方两方，候选公司之间互相看不到
create policy agreements_select on public.agreements for select to authenticated
  using (private.is_deal_party(deal_id) or private.is_staff());
create policy quotes_select on public.quotes for select to authenticated
  using (private.is_deal_party(deal_id) or private.is_staff());

grant select on public.deal_transitions to anon, authenticated;
create policy deal_transitions_select on public.deal_transitions for select to anon, authenticated using (true);

-- ---------------------------------------------------------------- 聊天
grant select on public.conversations to authenticated;
create policy conversations_select on public.conversations for select to authenticated
  using (private.is_member(company_a_id) or private.is_member(company_b_id) or private.is_staff());

grant select on public.conversation_members to authenticated;
grant update (unread_count, last_read_at) on public.conversation_members to authenticated;
create policy conversation_members_select on public.conversation_members for select to authenticated
  using (user_id = auth.uid() or private.is_member(company_id));
-- 只能把自己的未读清零（或减少），不能改别人的
create policy conversation_members_update_self on public.conversation_members for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid() and unread_count = 0);

grant select on public.messages to authenticated;
grant insert (id, conversation_id, sender_user_id, sender_company_id, kind, body, attachment) on public.messages to authenticated;
create policy messages_select on public.messages for select to authenticated
  using (private.is_conversation_participant(conversation_id));
-- 客户端只能发文字、图片、文件、位置；卡片和系统消息由服务端发
create policy messages_insert on public.messages for insert to authenticated
  with check (
    sender_user_id = auth.uid()
    and kind in ('text', 'image', 'file', 'location')
    and private.is_member(sender_company_id)
    and exists (select 1 from public.conversations c
                where c.id = messages.conversation_id and messages.sender_company_id in (c.company_a_id, c.company_b_id)));

-- ---------------------------------------------------------------- 评价、信用（公开）
-- 公开评价不带合作编号：不然没选中的公司能把编号对上赢家
grant select (id, reviewer_company_id, reviewee_company_id, score, body, created_at) on public.reviews to anon, authenticated;
grant insert (deal_id, reviewer_company_id, reviewee_company_id, reviewer_user_id, score, body) on public.reviews to authenticated;
create policy reviews_select on public.reviews for select to anon, authenticated using (true);
create policy reviews_insert on public.reviews for insert to authenticated
  with check (
    reviewer_user_id = auth.uid()
    and private.has_role(reviewer_company_id, array['owner', 'admin', 'dispatcher']::public.member_role[]));

grant select on public.trust_scores to anon, authenticated;
create policy trust_scores_select on public.trust_scores for select to anon, authenticated using (true);

-- ---------------------------------------------------------------- 结算（只读）
grant select on public.settlements to authenticated;
create policy settlements_select on public.settlements for select to authenticated
  using (private.is_member(payer_company_id) or private.is_member(payee_company_id) or private.is_staff());

-- ---------------------------------------------------------------- 通知
grant select on public.notifications to authenticated;
grant update (read_at) on public.notifications to authenticated;
create policy notifications_select on public.notifications for select to authenticated
  using (user_id = auth.uid());
create policy notifications_update on public.notifications for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- ---------------------------------------------------------------- 招标信号、行情价格（公开）
grant select on public.tender_signals to anon, authenticated;
create policy tender_signals_select on public.tender_signals for select to anon, authenticated using (true);

grant select on public.price_index to anon, authenticated;
create policy price_index_select on public.price_index for select to anon, authenticated
  using (sample_size >= 5); -- 样本太少不显示

-- ---------------------------------------------------------------- 实时推送
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table public.messages, public.conversation_members, public.deals, public.notifications;
  end if;
end $$;

-- ---------------------------------------------------------------- 定时任务
-- 每小时跑一次：满 7 天没人确认的，自动确认完工、自动结清。Supabase 上有 pg_cron；本地测试没有就跳过。
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.schedule('tendernord-due-transitions', '17 * * * *', 'select private.run_due_transitions()');
  end if;
end $$;

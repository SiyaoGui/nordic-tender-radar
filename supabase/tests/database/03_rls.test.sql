begin;
\ir ../helpers/fixtures.psql
select plan(60);

-- 会话：A 和 B 之间一个（company_a_id < company_b_id）
insert into public.conversations (id, company_a_id, company_b_id)
values ('c0c00000-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000000', 'bbbbbbbb-0000-0000-0000-000000000000');
insert into public.conversation_members (conversation_id, user_id, company_id) values
  ('c0c00000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000000'),
  ('c0c00000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-000000000002', 'aaaaaaaa-0000-0000-0000-000000000000'),
  ('c0c00000-0000-0000-0000-000000000001', 'b0000000-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000000');
insert into public.price_index (category_id, region, pricing_unit, month, median_price, sample_size) values
  ((select id from public.categories where slug = 'cleaning'), 'København', 'm2', '2026-11-01', 32, 12),
  ((select id from public.categories where slug = 'flooring'), 'København', 'm2', '2026-11-01', 180, 3);
insert into public.tender_signals (source, notice_number, notice_kind, title, buyer_name, buyer_country, winner_names, amount, currency, cpv_codes)
values ('ted', '771876-2026', 'award', 'Cleaning services', 'Roskilde Universitet', 'DNK', '{ProfilService A/S}', 50501953, 'DKK', '{90910000}');

-- ---------------------------------------------------------------- 匿名访问者（公开页）
select pg_temp.login_anon();
select results_eq('select name from public.companies order by cvr',
  array['A Rengøring ApS', 'B Gulv ApS', 'C Maler ApS'], '匿名：只看到已认证的公司');
select throws_ok('select location from public.posts', '42501', null, '匿名：读不到帖子的精确位置');
select throws_ok('select author_user_id from public.posts', '42501', null, '匿名：读不到发帖人');
select is((select extensions.st_astext(approx_location::extensions.geometry) from public.posts where id = '99999999-0000-0000-0000-000000000001'),
  'POINT(12.55 55.69)', '匿名：只看到约 500 米网格上的大致位置');
select results_eq('select title from public.posts order by title',
  array['Gulvafslibning 80 m2, Nørrebro', 'Malerarbejde, 3 lejligheder'], '匿名：只看到已认证公司的公开帖子，不含草稿');
select throws_ok('select * from public.post_private_fields', '42501', null, '匿名：读不到私密字段');
select throws_ok('select * from public.messages', '42501', null, '匿名：读不到消息');
select is((select count(*) from public.categories), 9::bigint, '匿名：能读行业');
select is((select count(*) from public.tender_signals), 1::bigint, '匿名：能读招标信号');
select is((select count(*) from public.price_index), 1::bigint, '行情价格：样本太少（3）的不显示');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000001', 'negotiating')$$, '42501', null, '匿名：不能调状态函数');
select pg_temp.logout();

-- ---------------------------------------------------------------- 公司隔离
select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select is((select count(*) from public.deals), 0::bigint, 'C：看不到 A、B 的合作');
select is((select count(*) from public.post_private_fields), 0::bigint, 'C：看不到终端客户信息');
select results_eq('select company_id from public.memberships', $$values ('cccccccc-0000-0000-0000-000000000000'::uuid)$$, 'C：只看到自己公司的成员');
select is((select count(*) from public.users where id = 'a0000000-0000-0000-0000-000000000001'), 0::bigint, 'C：看不到 A 的员工资料');
select is((select count(*) from public.conversations), 0::bigint, 'C：看不到 A、B 的会话');
select is((select count(*) from public.posts where status = 'draft'), 0::bigint, 'C：看不到别人的草稿');
select pg_temp.logout();

select pg_temp.login('a0000000-0000-0000-0000-000000000003');
select is((select count(*) from public.deals), 2::bigint, 'A 的工人：看得到本公司的合作');
select is((select count(*) from public.posts where status = 'draft'), 1::bigint, 'A 的工人：看得到本公司的草稿');
select is((select count(*) from public.users), 5::bigint, 'A 的工人：看得到 3 位同事、自己和会话里的 B 老板');
select is((select count(*) from public.users where id = 'c0000000-0000-0000-0000-000000000001'), 0::bigint, 'A 的工人：看不到没打过交道的 C');
select throws_ok($$insert into public.posts (company_id, author_user_id, type, title, status)
  values ('aaaaaaaa-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-000000000003', 'subcontract', 'x', 'open')$$,
  '42501', null, '工人不能发帖');
select pg_temp.logout();

select pg_temp.login('a0000000-0000-0000-0000-000000000002');
select lives_ok($$insert into public.posts (company_id, author_user_id, type, title, status)
  values ('aaaaaaaa-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-000000000002', 'subcontract', 'Hjælp til flytning', 'open')$$,
  '调度能发帖');
select throws_ok($$insert into public.posts (company_id, author_user_id, type, title, status)
  values ('bbbbbbbb-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-000000000002', 'subcontract', 'x', 'open')$$,
  '42501', null, '不能以别的公司名义发帖');
select pg_temp.logout();

-- ---------------------------------------------------------------- 防绕单：签约前接单方看不到终端客户信息
select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select is((select count(*) from public.post_private_fields), 0::bigint, 'B：还没参与，看不到终端客户信息');
select lives_ok($$insert into public.post_interests (post_id, company_id, user_id)
  values ('99999999-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000000', 'b0000000-0000-0000-0000-000000000001')$$, 'B：点感兴趣');
select is((select interest_count from public.posts where id = '99999999-0000-0000-0000-000000000001'), 1, '帖子显示「1 家公司感兴趣」');
select pg_temp.logout();

select pg_temp.login('d0000000-0000-0000-0000-000000000001');
select throws_ok($$insert into public.post_interests (post_id, company_id, user_id)
  values ('99999999-0000-0000-0000-000000000001', 'dddddddd-0000-0000-0000-000000000000', 'd0000000-0000-0000-0000-000000000001')$$,
  '42501', null, '未认证的公司不能点感兴趣');
select pg_temp.logout();

select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select throws_ok($$insert into public.post_interests (post_id, company_id, user_id)
  values ('99999999-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-000000000001')$$,
  '42501', null, '不能对自己的帖子点感兴趣');
select is((select count(*) from public.post_interests), 1::bigint, '发单方看得到谁感兴趣');
select pg_temp.logout();

update public.deals set receiver_company_id = 'bbbbbbbb-0000-0000-0000-000000000000' where id = 'de000000-0000-0000-0000-000000000001';
select pg_temp.force_status('de000000-0000-0000-0000-000000000001', 'negotiating');

select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select is((select count(*) from public.post_private_fields), 0::bigint, 'B：洽谈中、已被选定，但还没签返佣协议，仍然看不到');
select is((select count(*) from public.deals), 1::bigint, 'B：看得到自己参与的合作');
select pg_temp.logout();

select pg_temp.force_status('de000000-0000-0000-0000-000000000001', 'signed');

select pg_temp.login('b0000000-0000-0000-0000-000000000003');
select is((select end_customer_phone from public.post_private_fields), '+45 12 34 56 78', 'B 的工人：签约后看得到客户电话和地址');
update public.post_private_fields set end_customer_phone = 'x'; -- 行级安全让这条更新影响 0 行
select pg_temp.logout();
select is((select end_customer_phone from public.post_private_fields), '+45 12 34 56 78', 'B：改不了发单方的客户信息');

select pg_temp.login('50000000-0000-0000-0000-000000000001');
select is((select count(*) from public.deals), 2::bigint, '平台运营：看得到全部合作（处理纠纷用）');
select pg_temp.logout();

-- ---------------------------------------------------------------- 聊天
select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select lives_ok($$insert into public.messages (conversation_id, sender_user_id, sender_company_id, kind, body)
  values ('c0c00000-0000-0000-0000-000000000001', 'b0000000-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000000', 'text', 'Hej, vi kan tage den på mandag')$$,
  'B：在会话里发文字');
select throws_ok($$insert into public.messages (conversation_id, sender_user_id, sender_company_id, kind, card_kind, deal_id)
  values ('c0c00000-0000-0000-0000-000000000001', 'b0000000-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000000', 'card', 'settlement', 'de000000-0000-0000-0000-000000000001')$$,
  '42501', null, '客户端不能自己发卡片（卡片由服务端发）');
select throws_ok($$insert into public.messages (conversation_id, sender_user_id, sender_company_id, kind, body)
  values ('c0c00000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000000', 'text', 'fake')$$,
  '42501', null, '不能冒充别人发消息');
select pg_temp.logout();

select is((select unread_count from public.conversation_members where user_id = 'a0000000-0000-0000-0000-000000000001'), 1, 'A 老板未读 +1');
select is((select unread_count from public.conversation_members where user_id = 'b0000000-0000-0000-0000-000000000001'), 0, '发送人自己不加未读');
select is((select last_message_preview from public.conversations), 'Hej, vi kan tage den på mandag', '会话的最后一条消息已更新');

select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select throws_ok($$insert into public.messages (conversation_id, sender_user_id, sender_company_id, kind, body)
  values ('c0c00000-0000-0000-0000-000000000001', 'c0000000-0000-0000-0000-000000000001', 'cccccccc-0000-0000-0000-000000000000', 'text', 'spam')$$,
  '42501', null, 'C：不能往别人的会话里发消息');
select is((select count(*) from public.messages), 0::bigint, 'C：读不到别人的消息');
select pg_temp.logout();

select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select throws_ok($$update public.conversation_members set unread_count = 5 where user_id = 'a0000000-0000-0000-0000-000000000001'$$,
  '42501', null, '只能把自己的未读清零，不能乱改');
update public.conversation_members set unread_count = 0, last_read_at = now() where user_id = 'a0000000-0000-0000-0000-000000000001';
update public.conversation_members set unread_count = 0 where user_id = 'b0000000-0000-0000-0000-000000000001'; -- 静默无效
select pg_temp.logout();
select is((select unread_count from public.conversation_members where user_id = 'a0000000-0000-0000-0000-000000000001'), 0, '清零自己的未读');

-- ---------------------------------------------------------------- 成员和角色
select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select throws_ok($$insert into public.memberships (user_id, company_id, role)
  values ('b0000000-0000-0000-0000-000000000003', 'cccccccc-0000-0000-0000-000000000000', 'owner')$$, '42501', null, '老板不能把别人直接拉进公司（要走邀请）');
select throws_ok($$insert into public.memberships (user_id, company_id, role)
  values ('c0000000-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000000', 'owner')$$, '42501', null, '不能自己加入别的公司');
select throws_ok($$insert into public.invites (inviter_company_id, inviter_user_id, source_post_id)
  values ('cccccccc-0000-0000-0000-000000000000', 'c0000000-0000-0000-0000-000000000001', '99999999-0000-0000-0000-000000000001')$$,
  '42501', null, '邀请不能挂在别人的帖子上');
select pg_temp.logout();
select pg_temp.login('a0000000-0000-0000-0000-000000000004');
select throws_ok($$update public.memberships set role = 'owner' where user_id = 'a0000000-0000-0000-0000-000000000003'$$, '42501', null, '管理员不能任命老板');
select pg_temp.logout();

select throws_ok($$delete from public.memberships where user_id = 'a0000000-0000-0000-0000-000000000001'$$,
  'P0001', 'last_owner', '最后一位老板不能移除');

-- ---------------------------------------------------------------- 报价：候选人之间互相看不到
insert into public.quotes (deal_id, issuer_company_id, subtotal, total) values
  ('de000000-0000-0000-0000-000000000002', 'cccccccc-0000-0000-0000-000000000000', 10000, 10000),
  ('de000000-0000-0000-0000-000000000002', 'bbbbbbbb-0000-0000-0000-000000000000', 12500, 12500);
update public.deals set receiver_company_id = 'bbbbbbbb-0000-0000-0000-000000000000' where id = 'de000000-0000-0000-0000-000000000002';
select pg_temp.login('b0000000-0000-0000-0000-000000000003');
select results_eq('select total from public.quotes', array[12500.00::numeric], 'B：只看到自己的报价，看不到 C 的');
select pg_temp.logout();
select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select results_eq('select total from public.quotes', array[10000.00::numeric], 'C：没被选中也能看到自己的报价');
select pg_temp.logout();
select pg_temp.login('a0000000-0000-0000-0000-000000000002');
select is((select count(*) from public.quotes), 2::bigint, '发单方看得到全部报价');
select pg_temp.logout();

-- ---------------------------------------------------------------- 帖子：有合作在进行时不能乱改
select throws_ok($$update public.posts set commission_terms = '{"kind":"percent","value":50}' where id = '99999999-0000-0000-0000-000000000001'$$,
  'P0001', 'post_has_active_deal', '签约后不能改返佣条件');
select throws_ok($$update public.posts set status = 'draft' where id = '99999999-0000-0000-0000-000000000002'$$,
  'P0001', 'post_cannot_return_to_draft', '公开过的帖子不能撤回成草稿');

-- ---------------------------------------------------------------- 营销同意
select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select throws_ok($$update public.users set marketing_opt_in_at = '2020-01-01' where id = auth.uid()$$, '42501', null, '不能自己倒填营销同意时间');
select ok((public.set_marketing_consent(true)).marketing_opt_in_at is not null, '通过函数同意，时间由服务端记');
select ok((public.set_marketing_consent(false)).marketing_opt_in_at is null, '撤回同意');
select pg_temp.logout();

-- ---------------------------------------------------------------- 营销法第 10 条、评价前提
select throws_ok($$insert into public.notifications (user_id, kind, is_marketing) values ('c0000000-0000-0000-0000-000000000001', 'newsletter', true)$$,
  'P0001', 'marketing_consent_missing', '没单独同意的用户不能收营销通知');
select throws_ok($$insert into public.reviews (deal_id, reviewer_company_id, reviewee_company_id, score)
  values ('de000000-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000000', 'bbbbbbbb-0000-0000-0000-000000000000', 5)$$,
  'P0001', 'review_requires_settled_deal', '结清之前不能评价');

select * from finish();
rollback;

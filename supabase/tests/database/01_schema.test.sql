begin;
\ir ../helpers/fixtures.psql
select plan(23);

select tables_are('public', array[
  'users', 'companies', 'memberships', 'platform_staff', 'categories', 'invites',
  'posts', 'post_private_fields', 'deals', 'deal_events', 'agreements', 'quotes',
  'deal_transitions', 'conversations', 'conversation_members', 'messages',
  'reviews', 'trust_scores', 'settlements', 'notifications', 'tender_signals', 'price_index'
], 'public 里正好是这 22 张表');

select is(
  (select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r' and not (c.relrowsecurity and c.relforcerowsecurity)),
  0::bigint, '每张表都开了并强制行级安全');

select enum_has_labels('public', 'deal_status', array[
  'negotiating', 'signed', 'scheduled', 'in_progress', 'awaiting_completion',
  'awaiting_settlement', 'settled', 'reviewed', 'closed', 'cancelled', 'disputed'], '11 个合作状态，从洽谈中开始，顺序与 core 一致');
select enum_has_labels('public', 'post_status', array['draft', 'open', 'closed'], '帖子状态：open 就是招募中');
select enum_has_labels('public', 'member_role', array['owner', 'admin', 'dispatcher', 'worker'], '4 个成员角色');
select enum_has_labels('public', 'post_type', array['referral', 'subcontract', 'long_term', 'request', 'joint_bid', 'group_purchase', 'training'], '7 种合作类型');

select is((select count(*) from public.deal_transitions), 19::bigint, '规则表 19 条（由 core 生成）');
select results_eq($$select template || ':' || deal_type || ':' || customer_responsible from private.agreement_templates order by template$$,
  array['referral_v1:referral:receiver', 'subcontract_v1:subcontract:poster'], '两套协议：转单由接单方负责，分包由发单方负责');
select results_eq($$select name || ':' || days from private.deal_timers order by name$$,
  array['auto_confirm_completion:7', 'auto_settle:7'], '自动确认完工、自动结清都是 7 天');
select is((select count(*) from public.categories), 9::bigint, '第一版 9 个行业');
select is((select display_name from public.users where id = 'a0000000-0000-0000-0000-000000000001'), 'A Owner', '新登录账号自动建资料行');

select pg_temp.login_anon();
select throws_ok('select * from public.deals', '42501', null, '匿名访问者不能读合作');
select throws_ok('select stripe_account_id from public.companies', '42501', null, '匿名访问者读不到 Stripe 账户');
select pg_temp.logout();

select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select throws_ok($$insert into public.deals (post_id, type, poster_company_id, receiver_company_id) values
  ('99999999-0000-0000-0000-000000000001', 'referral', 'aaaaaaaa-0000-0000-0000-000000000000', 'cccccccc-0000-0000-0000-000000000000')$$,
  '42501', null, '客户端不能直接建合作（要走 express_interest）');
select throws_ok($$update public.deals set status = 'settled'$$, '42501', null, '客户端不能直接改合作状态');
select throws_ok($$select private.apply_transition('de000000-0000-0000-0000-000000000001', 'signed', 'system', null, null)$$,
  '42501', null, '客户端不能调用内部状态函数');
select throws_ok('select stripe_account_id from public.companies', '42501', null, '登录用户也读不到 Stripe 账户');
select throws_ok($$insert into public.companies (cvr, name) values ('55555555', 'X')$$, '42501', null, '客户端不能直接建公司');
select pg_temp.logout();

select throws_ok($$insert into public.companies (cvr, name) values ('1234', 'Bad CVR')$$, '23514', null, 'CVR 必须是 8 位数字');

-- 以后新建的表和函数默认不对客户端开放
create table public.future_t (id int);
create function public.future_f() returns int language sql as 'select 1';
select ok(not has_table_privilege('anon', 'public.future_t', 'select')
          and not has_table_privilege('authenticated', 'public.future_t', 'insert'), '新表默认不对 anon、authenticated 开放');
select ok(not has_function_privilege('anon', 'public.future_f()', 'execute'), '新函数默认匿名不能调用');
select is(
  (select array_agg(p.proname::text order by p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and has_function_privilege('authenticated', p.oid, 'execute') and p.proname <> 'future_f'),
  array['express_interest', 'mark_payment_sent', 'my_profile', 'post_distance_km', 'set_marketing_consent', 'submit_completion', 'transition_deal'],
  'public 里客户端能调用的函数只有这七个');
select is(
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute') and p.proname <> 'future_f'),
  0::bigint, '匿名访问者一个函数都调不了');

select * from finish();
rollback;

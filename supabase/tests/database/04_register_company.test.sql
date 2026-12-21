begin;
\ir ../helpers/fixtures.psql
select plan(39);

insert into auth.users (id, email, raw_user_meta_data) values
  ('e0000000-0000-0000-0000-000000000001', 'e-owner@example.test', '{"locale":"zh"}'),
  ('e0000000-0000-0000-0000-000000000002', 'e-other@example.test', '{}');
select is((select locale from public.users where id = 'e0000000-0000-0000-0000-000000000001'), 'zh', '注册时选的语言存进资料');

-- ---------------------------------------------------------------- 客户端碰不到
select pg_temp.login('e0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.register_company(auth.uid(), '55555555', true)$$, '42501', null, '登录用户不能直接调 register_company');
select throws_ok($$select public.cvr_lookup_store('55555555', '{"name":"Fake"}')$$, '42501', null, '登录用户不能往 CVR 缓存里写假资料');
select throws_ok($$select public.cvr_lookup_start(auth.uid(), '55555555', 45)$$, '42501', null, '登录用户不能直接查缓存');
select throws_ok('select * from private.cvr_cache', '42501', null, '登录用户读不到 CVR 缓存');
select pg_temp.logout();
select pg_temp.login_anon();
select throws_ok($$select public.register_company('e0000000-0000-0000-0000-000000000001', '55555555', true)$$, '42501', null, '匿名也不行');
select pg_temp.logout();

-- ---------------------------------------------------------------- 正常注册
select pg_temp.login_service();
select throws_ok($$select public.cvr_lookup_start('e0000000-0000-0000-0000-000000000001', '5555', 45)$$, 'P0001', 'invalid_cvr', 'CVR 格式不对');
select is(public.cvr_lookup_start('e0000000-0000-0000-0000-000000000001', '55555555', 45), null::jsonb, '第一次查：没有缓存');
select throws_ok($$select public.register_company('e0000000-0000-0000-0000-000000000001', '55555555', true)$$,
  'P0001', 'cvr_not_looked_up', '没查过 CVR 不能注册');
select public.cvr_lookup_store('55555555', '{"name":"E Rengøring ApS","address":"Jagtvej 1","postcode":"2200","city":"København N","industryCode":"812100","companyForm":"Anpartsselskab","foundedOn":"2020-03-01","endedOn":null}');
select is(public.cvr_lookup_start('e0000000-0000-0000-0000-000000000001', '55555555', 45)->>'name', 'E Rengøring ApS', '再查：用缓存，不再请求外部接口');
select throws_ok($$select public.register_company('e0000000-0000-0000-0000-000000000001', '55555555', null)$$,
  'P0001', 'moms_answer_required', '必须回答是否注册了 moms');
select lives_ok($$select public.register_company('e0000000-0000-0000-0000-000000000001', '55555555', true)$$, '注册公司');
select throws_ok($$select public.register_company('e0000000-0000-0000-0000-000000000001', '55555555', true)$$,
  'P0001', 'already_registered', '自己已经注册过');
select throws_ok($$select public.register_company('e0000000-0000-0000-0000-000000000002', '55555555', true)$$,
  'P0001', 'cvr_taken', '一个 CVR 只能注册一次');
select pg_temp.logout();

select results_eq($$select name, address, postcode, city, cvr_industry_code, company_form, founded_on, moms_registered, verification_status::text, location is null
                    from public.companies where cvr = '55555555'$$,
  $$values ('E Rengøring ApS', 'Jagtvej 1', '2200', 'København N', '812100', 'Anpartsselskab', '2020-03-01'::date, true, 'pending', true)$$,
  '公司资料来自 CVR，状态是待审核');
select results_eq($$select role::text from public.memberships where user_id = 'e0000000-0000-0000-0000-000000000001'$$, array['owner'], '注册人是老板');

-- ---------------------------------------------------------------- 待审核的公司别人看不到，自己看得到
select pg_temp.login('e0000000-0000-0000-0000-000000000001');
select is((select name from public.companies where cvr = '55555555'), 'E Rengøring ApS', '老板看得到自己待审核的公司');
select throws_ok($$update public.companies set verification_status = 'verified', verified_at = now() where cvr = '55555555'$$,
  '42501', null, '老板不能自己给自己通过审核');
select throws_ok($$update public.companies set name = 'x' where cvr = '55555555'$$, '42501', null, '公司名不能自己改');
select pg_temp.logout();
select pg_temp.login('e0000000-0000-0000-0000-000000000002');
select is((select count(*) from public.companies where cvr = '55555555'), 0::bigint, '别的用户看不到待审核的公司');
select pg_temp.logout();

-- ---------------------------------------------------------------- 不能注册的情况
select pg_temp.login_service();
select public.cvr_lookup_store('66666666', '{"name":"Lukket ApS","endedOn":"2024-01-31"}');
select throws_ok($$select public.register_company('e0000000-0000-0000-0000-000000000002', '66666666', true)$$,
  'P0001', 'company_ended', '已经注销的公司不能注册');
select pg_temp.logout();
update private.cvr_cache set fetched_at = now() - interval '25 hours' where cvr = '55555555';
select pg_temp.login_service();
select is(public.cvr_lookup_start('e0000000-0000-0000-0000-000000000002', '55555555', 45), null::jsonb, '缓存超过 24 小时就重新查');

-- 查无此号也缓存，不能拿来注册
select public.cvr_lookup_store('88888888', '{"notFound":true}');
select is(public.cvr_lookup_start('e0000000-0000-0000-0000-000000000001', '88888888', 45), '{"notFound":true}'::jsonb, '查无此号：24 小时内不再请求外部接口');
select throws_ok($$select public.register_company('e0000000-0000-0000-0000-000000000001', '88888888', true)$$, 'P0001', 'cvr_not_looked_up', '查无此号的不能注册');

-- 全站每天的外部请求上限
select throws_ok($$select public.cvr_lookup_start('e0000000-0000-0000-0000-000000000001', '77777777', 1)$$, 'P0001', 'cvr_busy', '全站今天的外部次数用完了就先停');
select lives_ok($$select public.cvr_lookup_start('e0000000-0000-0000-0000-000000000001', '66666666', 0)$$, '有缓存的照样能查');

-- 抢注：一个人名下最多 3 家待审核
select public.cvr_lookup_store('7000000' || i, jsonb_build_object('name', 'Firma ' || i)) from generate_series(1, 4) i;
select public.register_company('e0000000-0000-0000-0000-000000000002', '7000000' || i, false) from generate_series(1, 3) i;
select throws_ok($$select public.register_company('e0000000-0000-0000-0000-000000000002', '70000004', false)$$,
  'P0001', 'too_many_companies', '一个人名下最多 3 家待审核的公司');

select pg_temp.logout();
-- 冒名注册被拒绝后，真正的老板能注册
update public.companies set verification_status = 'rejected' where cvr = '70000001';
select pg_temp.login_service();
select lives_ok($$select public.register_company('e0000000-0000-0000-0000-000000000001', '70000001', true)$$, '冒名的被拒绝后，真正的老板能注册同一个 CVR');
select lives_ok($$select public.register_company('e0000000-0000-0000-0000-000000000002', '70000004', false)$$, '被拒绝的不再占「3 家待审核」的名额');
select pg_temp.logout();
select results_eq($$select m.user_id, c.verification_status::text from public.companies c join public.memberships m on m.company_id = c.id where c.cvr = '70000001'$$,
  $$values ('e0000000-0000-0000-0000-000000000001'::uuid, 'pending')$$, '公司归新注册的人，重新待审核');
select pg_temp.login_service();

-- 接口没给出结果的不算次数
select public.cvr_lookup_start('e0000000-0000-0000-0000-000000000002', '55555555', 45);
select public.cvr_lookup_failed('e0000000-0000-0000-0000-000000000002', '55555555');

-- 次数限制
select public.cvr_lookup_start('e0000000-0000-0000-0000-000000000002', '55555555', 45) from generate_series(1, 9);
select throws_ok($$select public.cvr_lookup_start('e0000000-0000-0000-0000-000000000002', '55555555', 45)$$,
  'P0001', 'too_many_lookups', '一个用户 24 小时内最多查 10 次（接口失败的那次不算）');
select throws_ok($$select public.cvr_lookup_start('e0000000-0000-0000-0000-0000000000ff', '55555555', 45)$$, 'P0001', 'user_not_found', '用户必须存在');
select pg_temp.logout();

-- GDPR：删除用户，查询记录一起删，公司保留给运营处理
select throws_ok($$delete from auth.users where id = 'e0000000-0000-0000-0000-000000000002'$$, 'P0001', 'last_owner',
  '名下还有公司的唯一老板不能直接删账号，要先处理公司');
delete from public.companies where cvr like '7000000%';
delete from auth.users where id = 'e0000000-0000-0000-0000-000000000002';
select is((select count(*) from private.cvr_lookups where user_id = 'e0000000-0000-0000-0000-000000000002'), 0::bigint, '删除用户后查询记录也删掉');


-- 每天清理
insert into auth.users (id, email, created_at) values ('e0000000-0000-0000-0000-0000000000a1', 'never@example.test', now() - interval '8 days'),
  ('e0000000-0000-0000-0000-0000000000a2', 'new@example.test', now());
insert into auth.users (id, email, created_at, email_confirmed_at) values ('e0000000-0000-0000-0000-0000000000a3', 'real@example.test', now() - interval '8 days', now() - interval '8 days');
update private.cvr_cache set fetched_at = now() - interval '3 days' where cvr = '66666666';
update auth.users set email_confirmed_at = now() where id::text not like 'e0000000-0000-0000-0000-0000000000a%';
select lives_ok('select private.daily_cleanup()', '每天清理能跑');
select results_eq($$select email::text from auth.users where id::text like 'e0000000-0000-0000-0000-0000000000a%' order by email$$,
  array['new@example.test', 'real@example.test'], '7 天没点开登录邮件的邮箱删掉，刚来的和确认过的留着');
select ok(not exists (select 1 from private.cvr_cache where cvr = '66666666') and exists (select 1 from private.cvr_cache where cvr = '88888888'),
  '过期的 CVR 资料删掉');
select is((select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname in ('cvr_lookup_start', 'cvr_lookup_failed', 'cvr_lookup_store', 'register_company')
             and (has_function_privilege('authenticated', p.oid, 'execute') or not has_function_privilege('service_role', p.oid, 'execute'))),
  0::bigint, '注册用的 4 个函数只有服务端能调');
select is((select data ? 'notFound' from private.cvr_cache where cvr = '88888888'), true, '没过期的缓存还在');

select * from finish();
rollback;

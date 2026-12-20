begin;
\ir ../helpers/fixtures.psql
select plan(91);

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

-- ================================================================ 签约前不露位置：全库扫描
-- 1) public 里每一个坐标类型的列，匿名和登录用户都不能读。唯一例外是公司自己的营业地址（CVR 公开数据）。
create temp table geo_columns as
select c.relname::text collate "default" as tbl, a.attname::text collate "default" as col
from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
join pg_type t on t.oid = a.atttypid
where n.nspname = 'public' and c.relkind in ('r', 'v', 'm') and a.attnum > 0 and not a.attisdropped
  and t.typname in ('geography', 'geometry');
select results_eq('select tbl || ''.'' || col from geo_columns order by 1',
  array['companies.location', 'posts.grid_location', 'posts.location'], '库里的坐标列只有这三个（新增坐标列要先过这道检查）');
select is((select count(*) from geo_columns g, unnest(array['anon', 'authenticated']) r(role)
           where (g.tbl, g.col) <> ('companies', 'location')
             and has_column_privilege(r.role, format('public.%I', g.tbl), g.col, 'select')),
  0::bigint, '帖子的精确坐标和网格坐标：匿名、登录用户都没有读取权限');
-- 2) 地址类的列只在 post_private_fields（签约后才解锁）和公司资料里
select results_eq($$select (c.relname::text || '.' || a.attname::text) collate "default"
  from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind = 'r' and a.attnum > 0 and not a.attisdropped
    and a.attname ~ '(address|street|^lat($|_)|_lat$|^lng|_lng$|^lon($|_)|longitude|latitude)' order by 1$$,
  array['companies.address', 'post_private_fields.street_address'], '地址列只有公司地址和签约后才解锁的私密字段');
-- 3) 客户端能调用的函数，返回值里都没有坐标
select is((select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public'
             and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))
             and (p.prorettype in (select oid from pg_type where typname in ('geography', 'geometry'))
                  or exists (select 1 from pg_type rt join pg_attribute ra on ra.attrelid = rt.typrelid
                             join pg_type at on at.oid = ra.atttypid
                             where rt.oid = p.prorettype and at.typname in ('geography', 'geometry')))),
  0::bigint, '客户端能调用的函数都不返回坐标');
-- 4) 没有视图（视图会绕过列权限，以后加视图要先过这道检查）
select is((select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'public' and c.relkind in ('v', 'm')), 0::bigint, 'public 里没有视图');
-- 5) 实时推送的表里没有帖子
select ok(not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename in ('posts', 'post_private_fields')),
  '帖子和私密字段不在实时推送里');

-- ================================================================ 匿名访问者（公开页）
select pg_temp.login_anon();
select results_eq('select name from public.companies order by cvr',
  array['A Rengøring ApS', 'B Gulv ApS', 'C Maler ApS'], '匿名：只看到已认证的公司');
select results_eq('select title || '' · '' || postcode from public.posts order by title',
  array['Gulvafslibning 80 m2, Nørrebro · 2200', 'Malerarbejde, 3 lejligheder · 2100'], '匿名：看到已认证公司的公开帖子和邮编，不含草稿');
select throws_ok('select location from public.posts', '42501', null, '匿名：读不到帖子的精确坐标');
select throws_ok('select grid_location from public.posts', '42501', null, '匿名：读不到帖子的网格坐标');
select throws_ok('select author_user_id from public.posts', '42501', null, '匿名：读不到发帖人');
select throws_ok('select * from public.posts', '42501', null, '匿名：不能 select *（带出坐标列）');
select throws_ok('select * from public.post_private_fields', '42501', null, '匿名：读不到私密字段');
select throws_ok('select * from public.messages', '42501', null, '匿名：读不到消息');
select throws_ok($$select public.post_distance_km('99999999-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  '42501', null, '匿名：拿不到距离');
select is((select count(*) from public.categories), 9::bigint, '匿名：能读行业');
select is((select count(*) from public.tender_signals), 1::bigint, '匿名：能读招标信号');
select is((select count(*) from public.price_index), 1::bigint, '行情价格：样本太少（3）的不显示');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000001', 'signed')$$, '42501', null, '匿名：不能调状态函数');
select pg_temp.logout();

-- ================================================================ 距离：只给「约 N 公里」
select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select is(public.post_distance_km('99999999-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000000'), 3,
  'B：从自己公司到帖子大约 3 公里（按约 1 公里的网格算，四舍五入到整公里）');
select is(public.post_distance_km('99999999-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000000'), null::int,
  'B：不能拿别家公司的地址当参照点');
select throws_ok($$update public.companies set location = extensions.st_setsrid(extensions.st_makepoint(12.55, 55.69), 4326)::extensions.geography
  where id = 'bbbbbbbb-0000-0000-0000-000000000000'$$, '42501', null, 'B：不能自己改公司坐标去三角定位（坐标由服务端按 CVR 地址填）');
select throws_ok($$update public.companies set address = 'x' where id = 'bbbbbbbb-0000-0000-0000-000000000000'$$, '42501', null,
  'B：公司地址也由服务端填');
select throws_ok('select location from public.posts', '42501', null, 'B：签约前读不到帖子的坐标');
select pg_temp.logout();
select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select throws_ok('select location from public.posts', '42501', null, '发帖公司自己也读不到坐标（位置只写不读，地址在私密字段里）');
select pg_temp.logout();
update public.companies set location = extensions.st_setsrid(extensions.st_makepoint(12.53, 55.70), 4326)::extensions.geography
 where id = 'dddddddd-0000-0000-0000-000000000000';
select pg_temp.login('d0000000-0000-0000-0000-000000000001');
select is(public.post_distance_km('99999999-0000-0000-0000-000000000001', 'dddddddd-0000-0000-0000-000000000000'), null::int,
  '没认证的公司拿不到距离');
select pg_temp.logout();
-- 远一点的：5 公里以上按 5 公里一档
update public.companies set location = extensions.st_setsrid(extensions.st_makepoint(12.08, 55.64), 4326)::extensions.geography
 where id = 'cccccccc-0000-0000-0000-000000000000';
select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select ok(public.post_distance_km('99999999-0000-0000-0000-000000000001', 'cccccccc-0000-0000-0000-000000000000') % 5 = 0,
  '5 公里以外只给 5 公里一档（如「约 30 公里」）');
select pg_temp.logout();
select is((select extensions.st_astext(grid_location::extensions.geometry, 6) from public.posts where id = '99999999-0000-0000-0000-000000000001'),
  'POINT(12.565 55.7)', '网格约 2 × 2 公里（经度 0.035°、纬度 0.02°）');

-- ================================================================ 公司隔离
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

-- ================================================================ 发帖规则
select pg_temp.login('a0000000-0000-0000-0000-000000000002');
select lives_ok($$insert into public.posts (company_id, author_user_id, type, title, status)
  values ('aaaaaaaa-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-000000000002', 'subcontract', 'Hjælp til flytning', 'open')$$,
  '调度能发帖');
select throws_ok($$insert into public.posts (company_id, author_user_id, type, title, status)
  values ('bbbbbbbb-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-000000000002', 'subcontract', 'x', 'open')$$,
  '42501', null, '不能以别的公司名义发帖');
select throws_ok($$insert into public.posts (company_id, author_user_id, type, title, commission_terms, status)
  values ('aaaaaaaa-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-000000000002', 'referral', 'Gulv', '{"kind":"percent","value":10}', 'open')$$,
  '23514', null, '发转单必须勾选「客户已同意把联系方式交给合作公司」');
select throws_ok($$insert into public.posts (company_id, author_user_id, type, title, status)
  values ('aaaaaaaa-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-000000000002', 'referral', 'Gulv', 'open')$$,
  '23514', null, '发转单必须写返佣条件');
select throws_ok($$insert into public.posts (company_id, author_user_id, type, title, public_fields, status)
  values ('aaaaaaaa-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-000000000002', 'subcontract', 'x', '{"street_address":"Jagtvej 1"}', 'open')$$,
  '23514', null, '公开字段里不能放地址');
select throws_ok($$insert into public.posts (company_id, author_user_id, type, title, public_fields, status)
  values ('aaaaaaaa-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-000000000002', 'subcontract', 'x', '{"lat":55.69,"lng":12.55}', 'open')$$,
  '23514', null, '公开字段里不能放坐标');
select throws_ok($$insert into public.posts (company_id, author_user_id, type, title, public_fields, status)
  values ('aaaaaaaa-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-000000000002', 'subcontract', 'x', '{"opgave":{"kunde":{"tlf":"12345678"}}}', 'open')$$,
  '23514', null, '公开字段里嵌套的客户信息也查得出来');
select throws_ok($$insert into public.posts (company_id, author_user_id, type, title, public_fields, status)
  values ('aaaaaaaa-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-000000000002', 'subcontract', 'x', '{"rooms":[{"adr":"Jagtvej 1"}]}', 'open')$$,
  '23514', null, '数组里的、丹麦语缩写的地址也查得出来');
select lives_ok($$insert into public.posts (company_id, author_user_id, type, title, public_fields, status)
  values ('aaaaaaaa-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-000000000002', 'subcontract', 'Gulv 80 m2', '{"area_m2":80,"rooms":3}', 'draft')$$,
  '正常的公开字段（面积、房间数）可以发');
select throws_ok($$insert into public.posts (company_id, author_user_id, type, title, status)
  values ('aaaaaaaa-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-000000000002', 'request', 'x', 'open')$$,
  '42501', null, 'v1 只开转单和找分包，别的类型发不了');
select throws_ok($$insert into public.posts (company_id, author_user_id, type, title, status, published_at)
  values ('aaaaaaaa-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-000000000002', 'subcontract', 'x', 'open', '2099-01-01')$$,
  '42501', null, '公开时间不能自己填（防止把帖子顶在最前面）');
select throws_ok($$insert into public.posts (company_id, author_user_id, type, title, end_customer_consent, end_customer_consent_at, status)
  values ('aaaaaaaa-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-000000000002', 'subcontract', 'x', true, '2020-01-01', 'draft')$$,
  '42501', null, '同意时间不能自己填');
insert into public.posts (id, company_id, author_user_id, type, title, commission_terms, end_customer_consent, status)
values ('99999999-0000-0000-0000-0000000000f1', 'aaaaaaaa-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-000000000002',
        'referral', 'Vinduespudsning', '{"kind":"percent","value":8}', true, 'open');
select pg_temp.logout();
select results_eq($$select end_customer_consent_at is not null, end_customer_consent_by, published_at is not null from public.posts
                    where id = '99999999-0000-0000-0000-0000000000f1'$$,
  $$values (true, 'a0000000-0000-0000-0000-000000000002'::uuid, true)$$, '勾选同意：服务端记下时间和勾选人；公开时间也由服务端记');

-- ================================================================ 防绕单：每家一笔，签约前看不到客户信息，候选人互相看不到
select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select public.express_interest('99999999-0000-0000-0000-000000000001', 'cccccccc-0000-0000-0000-000000000000');
select is((select count(*) from public.deals), 1::bigint, 'C：只看到自己这一笔');
select pg_temp.logout();
select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select is((select count(*) from public.deals where post_id = '99999999-0000-0000-0000-000000000001'), 1::bigint, 'B：看不到 C 那一笔');
select is((select count(*) from public.post_private_fields), 0::bigint, 'B：洽谈中，看不到终端客户信息');
select pg_temp.logout();
select pg_temp.login('a0000000-0000-0000-0000-000000000002');
select is((select count(*) from public.deals where post_id = '99999999-0000-0000-0000-000000000001'), 2::bigint, '发单方看得到两家');
select pg_temp.logout();

-- 报价：每家只看得到自己的
insert into public.quotes (deal_id, issuer_company_id, subtotal, total)
select id, receiver_company_id, case receiver_company_id when 'bbbbbbbb-0000-0000-0000-000000000000' then 12500 else 10000 end,
       case receiver_company_id when 'bbbbbbbb-0000-0000-0000-000000000000' then 12500 else 10000 end
from public.deals where post_id = '99999999-0000-0000-0000-000000000001';
select pg_temp.login('b0000000-0000-0000-0000-000000000003');
select results_eq('select total from public.quotes', array[12500.00::numeric], 'B：只看到自己的报价，看不到 C 的');
select pg_temp.logout();
select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select results_eq('select total from public.quotes', array[10000.00::numeric], 'C：只看到自己的报价');
select pg_temp.logout();
-- 还价：发单方在 B 那一笔上开的报价，B 看得到，C 看不到
insert into public.quotes (deal_id, issuer_company_id, subtotal, total)
values ('de000000-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000000', 11000, 11000);
select throws_ok($$insert into public.quotes (deal_id, issuer_company_id, subtotal, total)
  values ('de000000-0000-0000-0000-000000000001', 'cccccccc-0000-0000-0000-000000000000', 9000, 9000)$$,
  'P0001', 'quote_issuer_not_party', '报价只能由这笔合作的两家之一开');
select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select results_eq('select total from public.quotes order by total', array[11000.00::numeric, 12500.00], 'B：看得到自己的报价和发单方的还价');
select pg_temp.logout();
select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select results_eq('select total from public.quotes', array[10000.00::numeric], 'C：看不到 B 那一笔上的报价和还价');
select pg_temp.logout();
select pg_temp.login('a0000000-0000-0000-0000-000000000002');
select is((select count(*) from public.quotes), 3::bigint, '发单方看得到全部报价');
select throws_ok($$update public.posts set commission_terms = '{"kind":"percent","value":50}' where id = '99999999-0000-0000-0000-000000000001'$$,
  'P0001', 'post_has_active_deal', '还有在谈的合作时，不能改返佣条件');
select throws_ok($$update public.posts set status = 'draft' where id = '99999999-0000-0000-0000-000000000002'$$,
  'P0001', 'post_cannot_return_to_draft', '公开过的帖子不能撤回成草稿');
select pg_temp.logout();

-- 签约：B 解锁客户信息；C 那一笔关闭，仍然看不到
select pg_temp.agree('de000000-0000-0000-0000-000000000001', 'referral_v1', 'bbbbbbbb-0000-0000-0000-000000000000',
                     'a0000000-0000-0000-0000-000000000001', 'b0000000-0000-0000-0000-000000000001');
select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select public.transition_deal('de000000-0000-0000-0000-000000000001', 'signed', 'bbbbbbbb-0000-0000-0000-000000000000');
select pg_temp.logout();
select pg_temp.login('b0000000-0000-0000-0000-000000000003');
select is((select end_customer_phone || ' · ' || street_address from public.post_private_fields), '+45 12 34 56 78 · Jagtvej 1, 3. tv',
  'B 的工人：签约后看得到客户电话和地址');
update public.post_private_fields set end_customer_phone = 'x'; -- 行级安全让这条更新影响 0 行
select pg_temp.logout();
select is((select end_customer_phone from public.post_private_fields), '+45 12 34 56 78', 'B：改不了发单方的客户信息');
select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select is((select count(*) from public.post_private_fields), 0::bigint, 'C：没被选中，看不到客户信息');
select is((select end_reason from public.deals), 'other_company_selected', 'C：自己那一笔显示「已选定其他公司」');
select pg_temp.logout();

select pg_temp.login('50000000-0000-0000-0000-000000000001');
select is((select count(*) from public.deals), 3::bigint, '平台运营：看得到全部合作（处理纠纷用）');
select pg_temp.logout();

-- ================================================================ 聊天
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

-- ================================================================ 成员和角色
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

-- ================================================================ 营销同意、评价前提
select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select throws_ok($$update public.users set marketing_opt_in_at = '2020-01-01' where id = auth.uid()$$, '42501', null, '不能自己倒填营销同意时间');
select ok((public.set_marketing_consent(true)).marketing_opt_in_at is not null, '通过函数同意，时间由服务端记');
select ok((public.set_marketing_consent(false)).marketing_opt_in_at is null, '撤回同意');
select pg_temp.logout();
select throws_ok($$insert into public.notifications (user_id, kind, is_marketing) values ('c0000000-0000-0000-0000-000000000001', 'newsletter', true)$$,
  'P0001', 'marketing_consent_missing', '没单独同意的用户不能收营销通知');
select pg_temp.login_anon();
select throws_ok('select deal_id from public.reviews', '42501', null, '公开评价不带合作编号');
select lives_ok('select score, body, reviewee_company_id from public.reviews', '公开评价本身谁都能看');
select pg_temp.logout();
select throws_ok($$insert into public.reviews (deal_id, reviewer_company_id, reviewee_company_id, score)
  values ('de000000-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000000', 'bbbbbbbb-0000-0000-0000-000000000000', 5)$$,
  'P0001', 'review_requires_settled_deal', '结清之前不能评价');

select * from finish();
rollback;

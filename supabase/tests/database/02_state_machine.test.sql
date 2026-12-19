begin;
\ir ../helpers/fixtures.psql
select plan(50);

-- ---------------------------------------------------------------- 1. 全部 12×12 状态对 × 4 种操作人
-- 事实全部成立（已选定接单方、双方同意协议、填了金额），逐一尝试，记录成功与否，
-- 再和规则表 + 身份推算出来的期望比对。
select pg_temp.force_status('de000000-0000-0000-0000-000000000001', 'negotiating');
update public.deals set receiver_company_id = 'bbbbbbbb-0000-0000-0000-000000000000', amount = 12000
 where id = 'de000000-0000-0000-0000-000000000001';
insert into public.agreements (deal_id, kind, receiver_company_id, terms, poster_accepted_at, poster_accepted_by, receiver_accepted_at, receiver_accepted_by)
values ('de000000-0000-0000-0000-000000000001', 'commission', 'bbbbbbbb-0000-0000-0000-000000000000', '{"kind":"percent","value":10}',
        now(), 'a0000000-0000-0000-0000-000000000001', now(), 'b0000000-0000-0000-0000-000000000001');

create temp table matrix (from_status public.deal_status, to_status public.deal_status, actor text, ok boolean, err text);
do $$
declare
  f public.deal_status; t public.deal_status; a text;
  v_actor text; v_company uuid; v_user uuid;
begin
  foreach f in array enum_range(null::public.deal_status) loop
    foreach t in array enum_range(null::public.deal_status) loop
      foreach a in array array['system', 'platform', 'poster', 'receiver', 'outsider'] loop
        v_actor := case when a in ('system', 'platform') then a else 'company' end;
        v_company := case a when 'poster' then 'aaaaaaaa-0000-0000-0000-000000000000'::uuid
                            when 'receiver' then 'bbbbbbbb-0000-0000-0000-000000000000'::uuid
                            when 'outsider' then 'cccccccc-0000-0000-0000-000000000000'::uuid end;
        v_user := case a when 'poster' then 'a0000000-0000-0000-0000-000000000001'::uuid
                         when 'receiver' then 'b0000000-0000-0000-0000-000000000001'::uuid
                         when 'outsider' then 'c0000000-0000-0000-0000-000000000001'::uuid end;
        begin
          perform pg_temp.force_status('de000000-0000-0000-0000-000000000001', f);
          perform private.apply_transition('de000000-0000-0000-0000-000000000001', t, v_actor, v_company, v_user);
          raise exception 'rollback_probe'; -- 成功了也回滚这一次，下一组从干净的状态开始
        exception when others then
          insert into matrix values (f, t, a, sqlerrm = 'rollback_probe', nullif(sqlerrm, 'rollback_probe'));
        end;
      end loop;
    end loop;
  end loop;
end $$;

select is((select count(*) from matrix), 720::bigint, '12×12 状态对 × 5 种操作人，全部试过');

-- 转单里：发单方 = poster + payee，接单方 = receiver + payer
create temp table expected as
select m.from_status, m.to_status, m.actor,
  exists (
    select 1 from public.deal_transitions r
    where r.from_status = m.from_status and r.to_status = m.to_status
      and r.actors && case m.actor when 'system' then array['system'] when 'platform' then array['platform']
                                   when 'poster' then array['poster', 'payee'] when 'receiver' then array['receiver', 'payer']
                                   else array[]::text[] end
  ) as ok
from matrix m;

select is(
  (select count(*) from matrix m join expected e using (from_status, to_status, actor) where m.ok <> e.ok),
  0::bigint, '数据库函数的结果和规则表完全一致');
select is((select count(*) from matrix where ok), 39::bigint, '转单里一共 39 种（状态对, 操作人）组合能成功');
select is((select count(*) from matrix where from_status = to_status and err <> 'same_status'), 0::bigint, '同状态一律 same_status');
select is((select count(*) from matrix where from_status in ('reviewed', 'closed', 'cancelled') and from_status <> to_status and err <> 'from_terminal'),
  0::bigint, '终点状态一律 from_terminal');
select is((select count(*) from matrix m where not ok and m.from_status <> m.to_status and m.from_status not in ('reviewed', 'closed', 'cancelled')
           and not exists (select 1 from public.deal_transitions r where r.from_status = m.from_status and r.to_status = m.to_status)
           and err <> 'transition_not_allowed'), 0::bigint, '规则表里没有的变化一律 transition_not_allowed');
select is((select count(*) from matrix where actor = 'outsider' and ok), 0::bigint, '无关的公司什么都做不了');

-- 回到洽谈中，下面走真实用户的流程
select pg_temp.force_status('de000000-0000-0000-0000-000000000001', 'recruiting');
update public.deals set receiver_company_id = null, amount = null where id = 'de000000-0000-0000-0000-000000000001';
delete from public.agreements where deal_id = 'de000000-0000-0000-0000-000000000001';
select is((select count(*) from public.deal_events), 0::bigint, '每次试探都回滚了，没有留下日志');

-- ---------------------------------------------------------------- 2. 一笔转单从头走到尾（真实用户、真实权限）
create temp table walk_start as select coalesce(max(id), 0) as last_id from public.deal_events;
grant select on walk_start to authenticated, service_role;

select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000001', 'negotiating', 'aaaaaaaa-0000-0000-0000-000000000000')$$,
  'P0001', 'actor_not_allowed', '「招募中→洽谈中」只能由系统触发');
select pg_temp.logout();

select pg_temp.login_service();
select is((public.transition_deal('de000000-0000-0000-0000-000000000001', 'negotiating')).status, 'negotiating'::public.deal_status,
  '系统（service_role）：有公司感兴趣 → 洽谈中');
select pg_temp.logout();

select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000001', 'signed', 'aaaaaaaa-0000-0000-0000-000000000000')$$,
  'P0001', 'guard_failed: receiver_chosen', '没选定接单方不能签约');
select pg_temp.logout();

update public.deals set receiver_company_id = 'bbbbbbbb-0000-0000-0000-000000000000' where id = 'de000000-0000-0000-0000-000000000001';
-- 别人（C）留下的一份双方都同意的协议，不能被 B 拿来签约
insert into public.agreements (deal_id, kind, receiver_company_id, terms, poster_accepted_at, poster_accepted_by, receiver_accepted_at, receiver_accepted_by)
values ('de000000-0000-0000-0000-000000000001', 'commission', 'cccccccc-0000-0000-0000-000000000000', '{"kind":"percent","value":10}',
        now(), 'a0000000-0000-0000-0000-000000000001', now(), 'c0000000-0000-0000-0000-000000000001');
insert into public.agreements (id, deal_id, kind, receiver_company_id, terms, poster_accepted_at, poster_accepted_by)
values ('a9000000-0000-0000-0000-000000000001', 'de000000-0000-0000-0000-000000000001', 'commission', 'bbbbbbbb-0000-0000-0000-000000000000',
        '{"kind":"percent","value":10,"base":"job_amount_ex_moms","due_days":14}', now(), 'a0000000-0000-0000-0000-000000000001');

select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000001', 'signed', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'guard_failed: terms_agreed', '接单方还没同意返佣协议，不能签约（另一家公司的协议不算数）');
select pg_temp.logout();

select throws_ok($$update public.agreements set terms = '{"kind":"percent","value":5}' where id = 'a9000000-0000-0000-0000-000000000001'$$,
  'P0001', 'agreement_terms_frozen', '一方同意后协议条款不能改');
update public.agreements set receiver_accepted_at = now(), receiver_accepted_by = 'b0000000-0000-0000-0000-000000000003'
 where id = 'a9000000-0000-0000-0000-000000000001';
select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000001', 'signed', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'guard_failed: terms_agreed', '工人点的同意不算数，要老板或管理员同意');
select pg_temp.logout();
-- 测试里改正同意人（正式流程里第 4 步的服务端函数只允许老板或管理员同意）
alter table public.agreements disable trigger agreements_freeze;
update public.agreements set receiver_accepted_by = 'b0000000-0000-0000-0000-000000000001' where id = 'a9000000-0000-0000-0000-000000000001';
alter table public.agreements enable trigger agreements_freeze;
select throws_ok($$update public.agreements set receiver_accepted_at = null where id = 'a9000000-0000-0000-0000-000000000001'$$,
  'P0001', 'agreement_acceptance_final', '同意不能撤销');

select pg_temp.login('b0000000-0000-0000-0000-000000000003');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000001', 'signed', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'role_not_allowed', '工人不能签约');
select pg_temp.logout();

select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000001', 'signed', 'aaaaaaaa-0000-0000-0000-000000000000')$$,
  'P0001', 'not_a_member', '不能冒充别的公司');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000001', 'signed', 'cccccccc-0000-0000-0000-000000000000')$$,
  'P0001', 'actor_not_allowed', '无关公司不能签约');
select pg_temp.logout();

select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select is((public.transition_deal('de000000-0000-0000-0000-000000000001', 'signed', 'bbbbbbbb-0000-0000-0000-000000000000')).status,
  'signed'::public.deal_status, '接单方老板：双方同意协议 → 已签约');
select pg_temp.logout();

select pg_temp.login('b0000000-0000-0000-0000-000000000003');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000001', 'scheduled', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'role_not_allowed', '工人不能确认排期');
select pg_temp.logout();

select pg_temp.login('a0000000-0000-0000-0000-000000000002');
select is((public.transition_deal('de000000-0000-0000-0000-000000000001', 'scheduled', 'aaaaaaaa-0000-0000-0000-000000000000',
          '{"date":"2027-01-10","slot":"08-12"}')).status, 'scheduled'::public.deal_status, '发单方调度：确认排期 → 已排期');
select pg_temp.logout();

select pg_temp.login('b0000000-0000-0000-0000-000000000003');
select is((public.transition_deal('de000000-0000-0000-0000-000000000001', 'in_progress', 'bbbbbbbb-0000-0000-0000-000000000000')).status,
  'in_progress'::public.deal_status, '接单方工人：开工 → 进行中');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000001', 'awaiting_completion', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'guard_failed: final_amount_set', '没填最终金额不能交完工');
select pg_temp.logout();

update public.deals set amount = 12000 where id = 'de000000-0000-0000-0000-000000000001';

select pg_temp.login('b0000000-0000-0000-0000-000000000003');
select is((public.transition_deal('de000000-0000-0000-0000-000000000001', 'awaiting_completion', 'bbbbbbbb-0000-0000-0000-000000000000')).status,
  'awaiting_completion'::public.deal_status, '接单方工人：交完工 → 待确认完工');
select pg_temp.logout();

select pg_temp.login('a0000000-0000-0000-0000-000000000002');
select is((public.transition_deal('de000000-0000-0000-0000-000000000001', 'awaiting_settlement', 'aaaaaaaa-0000-0000-0000-000000000000')).status,
  'awaiting_settlement'::public.deal_status, '发单方调度：确认完工 → 待结返佣');
select pg_temp.logout();

select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000001', 'settled', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'actor_not_allowed', '付返佣的接单方不能自己标记已结清');
select pg_temp.logout();

select pg_temp.login('a0000000-0000-0000-0000-000000000002');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000001', 'settled', 'aaaaaaaa-0000-0000-0000-000000000000')$$,
  'P0001', 'role_not_allowed', '调度不能确认收到返佣');
select pg_temp.logout();

select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select is((public.transition_deal('de000000-0000-0000-0000-000000000001', 'settled', 'aaaaaaaa-0000-0000-0000-000000000000')).status,
  'settled'::public.deal_status, '发单方老板：收到返佣 → 已结清');
insert into public.reviews (deal_id, reviewer_company_id, reviewee_company_id, reviewer_user_id, score, body)
values ('de000000-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000000', 'bbbbbbbb-0000-0000-0000-000000000000',
        'a0000000-0000-0000-0000-000000000001', 5, 'Flot arbejde');
select pg_temp.logout();

select is((select status from public.deals where id = 'de000000-0000-0000-0000-000000000001'), 'settled'::public.deal_status, '只有一方评价，还是已结清');

select pg_temp.login('b0000000-0000-0000-0000-000000000001');
insert into public.reviews (deal_id, reviewer_company_id, reviewee_company_id, reviewer_user_id, score)
values ('de000000-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000000', 'aaaaaaaa-0000-0000-0000-000000000000',
        'b0000000-0000-0000-0000-000000000001', 5);
select pg_temp.logout();
set constraints all immediate; -- 评价触发器延迟到提交时跑，测试里手动触发

select is((select status from public.deals where id = 'de000000-0000-0000-0000-000000000001'), 'reviewed'::public.deal_status, '双方都评价 → 自动到已评价');

select results_eq(
  $$select from_status::text || '→' || to_status::text || ' ' || acting_as from public.deal_events
    where deal_id = 'de000000-0000-0000-0000-000000000001' and id > (select last_id from walk_start) order by id$$,
  array[
    'recruiting→negotiating system', 'negotiating→signed receiver', 'signed→scheduled poster',
    'scheduled→in_progress receiver', 'in_progress→awaiting_completion receiver',
    'awaiting_completion→awaiting_settlement poster', 'awaiting_settlement→settled payee', 'settled→reviewed system'],
  '合作日志按顺序记下了 8 次变化和每次的身份');
select is((select payload->'client'->>'date' from public.deal_events where deal_id = 'de000000-0000-0000-0000-000000000001' and action = 'confirm_schedule'
           and id > (select last_id from walk_start)), '2027-01-10', '日志里存了操作附带的数据（放在 client 下）');
select is((select payload->>'reason' from public.deal_events where deal_id = 'de000000-0000-0000-0000-000000000001' and action = 'close_reviews'
           and id > (select last_id from walk_start)), 'both_reviewed', '系统写的字段在顶层，客户端冒充不了');

-- GDPR：删除做过操作的用户，日志保留，操作人清空
delete from auth.users where id = 'a0000000-0000-0000-0000-000000000002';
select is((select count(*) from public.deal_events where action = 'confirm_schedule' and actor_user_id is null and id > (select last_id from walk_start)),
  1::bigint, '删除用户后合作日志还在，只是操作人被清空');

-- ---------------------------------------------------------------- 3. 日志只追加；直接改状态被挡住
select throws_ok('delete from public.deal_events', 'P0001', 'deal_events_append_only', '合作日志不能删（即使是数据库管理员）');
select throws_ok($$update public.deal_events set action = 'x'$$, 'P0001', 'deal_events_append_only', '合作日志不能改');
select throws_ok('truncate public.deal_events cascade', 'P0001', 'deal_events_append_only', '合作日志不能清空');
select throws_ok($$update public.deals set status = 'signed' where id = 'de000000-0000-0000-0000-000000000002'$$,
  'P0001', 'status_change_requires_transition_deal', '即使是数据库管理员，也不能绕过状态函数改状态');
select throws_ok($$insert into public.deals (post_id, type, poster_company_id, status) values
  ('99999999-0000-0000-0000-000000000002', 'subcontract', 'aaaaaaaa-0000-0000-0000-000000000000', 'signed')$$,
  'P0001', 'deal_must_start_recruiting', '新合作必须从招募中开始');
select throws_ok($$insert into public.deals (post_id, type, poster_company_id) values
  ('99999999-0000-0000-0000-000000000002', 'referral', 'aaaaaaaa-0000-0000-0000-000000000000')$$,
  '23503', null, '合作类型必须和帖子一致');

select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000002', 'closed', 'aaaaaaaa-0000-0000-0000-000000000000', '"x"')$$,
  'P0001', 'payload_invalid', '附带数据必须是对象');
select throws_ok(format($$select public.transition_deal('de000000-0000-0000-0000-000000000002', 'closed', 'aaaaaaaa-0000-0000-0000-000000000000', %L)$$,
  jsonb_build_object('note', repeat('x', 5000))), 'P0001', 'payload_invalid', '附带数据不能超过 4 KB');
select pg_temp.logout();

-- 分包签约：只认当前接单方开的、没过期的报价
select pg_temp.force_status('de000000-0000-0000-0000-000000000002', 'negotiating');
update public.deals set receiver_company_id = 'bbbbbbbb-0000-0000-0000-000000000000' where id = 'de000000-0000-0000-0000-000000000002';
insert into public.quotes (deal_id, issuer_company_id, subtotal, total, status)
values ('de000000-0000-0000-0000-000000000002', 'cccccccc-0000-0000-0000-000000000000', 1000, 1000, 'accepted');
insert into public.quotes (deal_id, issuer_company_id, subtotal, total, status, valid_until)
values ('de000000-0000-0000-0000-000000000002', 'bbbbbbbb-0000-0000-0000-000000000000', 1000, 1000, 'accepted', '2020-01-01');
select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000002', 'signed', 'aaaaaaaa-0000-0000-0000-000000000000')$$,
  'P0001', 'guard_failed: terms_agreed', '别家的报价、过期的报价都不能用来签约');
select pg_temp.logout();
select throws_ok($$insert into public.quotes (deal_id, issuer_company_id, subtotal, moms_amount, total)
  values ('de000000-0000-0000-0000-000000000002', 'cccccccc-0000-0000-0000-000000000000', 1000, 250, 1250)$$,
  'P0001', 'issuer_not_moms_registered', '没注册 moms 的公司报价不能加 moms');
update public.companies set moms_registered = true where id = 'bbbbbbbb-0000-0000-0000-000000000000';
select throws_ok($$insert into public.quotes (deal_id, issuer_company_id, subtotal, moms_amount, total)
  values ('de000000-0000-0000-0000-000000000002', 'bbbbbbbb-0000-0000-0000-000000000000', 1000, 200, 1200)$$,
  'P0001', 'moms_must_be_25_percent', '注册了 moms 的公司报价必须加 25%');

-- ---------------------------------------------------------------- 4. 分包：发单方付款，接单方确认收款；纠纷由平台裁定
update public.deals set receiver_company_id = 'bbbbbbbb-0000-0000-0000-000000000000', amount = 30000
 where id = 'de000000-0000-0000-0000-000000000002';
select pg_temp.force_status('de000000-0000-0000-0000-000000000002', 'awaiting_settlement');

select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000002', 'settled', 'aaaaaaaa-0000-0000-0000-000000000000')$$,
  'P0001', 'actor_not_allowed', '分包里付款的发单方不能自己标记已结清');
select is((public.transition_deal('de000000-0000-0000-0000-000000000002', 'disputed', 'aaaaaaaa-0000-0000-0000-000000000000')).status,
  'disputed'::public.deal_status, '发单方提出纠纷');
select pg_temp.logout();

select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000002', 'awaiting_settlement', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'actor_not_allowed', '纠纷只能由平台裁定');
select pg_temp.logout();

select pg_temp.login('50000000-0000-0000-0000-000000000001');
select is((public.transition_deal('de000000-0000-0000-0000-000000000002', 'awaiting_settlement')).status,
  'awaiting_settlement'::public.deal_status, '平台运营裁定后回到待付款');
select pg_temp.logout();

select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select is((public.transition_deal('de000000-0000-0000-0000-000000000002', 'settled', 'bbbbbbbb-0000-0000-0000-000000000000')).status,
  'settled'::public.deal_status, '分包里收款的接单方确认收款 → 已结清');
select pg_temp.logout();

select * from finish();
rollback;

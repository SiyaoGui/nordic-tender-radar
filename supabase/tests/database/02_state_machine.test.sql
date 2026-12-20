begin;
\ir ../helpers/fixtures.psql
select plan(110);

-- 常用的 id
create temp table ids as select
  'aaaaaaaa-0000-0000-0000-000000000000'::uuid as a, 'bbbbbbbb-0000-0000-0000-000000000000'::uuid as b,
  'cccccccc-0000-0000-0000-000000000000'::uuid as c, 'dddddddd-0000-0000-0000-000000000000'::uuid as d,
  '99999999-0000-0000-0000-000000000001'::uuid as post1, '99999999-0000-0000-0000-000000000002'::uuid as post2,
  'de000000-0000-0000-0000-000000000001'::uuid as d1, 'de000000-0000-0000-0000-000000000002'::uuid as d2;
grant select on ids to public;

-- ================================================================ 1. 全部 11×11 状态对 × 5 种操作人
-- 事实全部成立（双方老板同意了协议、填了金额、点完工和点「已付」都已满 8 天），逐一尝试，
-- 记录成功与否，再和规则表 + 身份推算出来的期望比对。每次尝试后回滚。
select pg_temp.agree('de000000-0000-0000-0000-000000000001', 'referral_v1', 'bbbbbbbb-0000-0000-0000-000000000000',
                     'a0000000-0000-0000-0000-000000000001', 'b0000000-0000-0000-0000-000000000001');
select set_config('tendernord.in_transition', 'on', true); -- 测试直接设定事实
update public.deals set amount = 12000, completion_submitted_at = now() - interval '8 days'
 where id = 'de000000-0000-0000-0000-000000000001';
select set_config('tendernord.in_transition', 'off', true);
insert into public.settlements (deal_id, payer_company_id, payee_company_id, commission_amount, due_on, payer_marked_paid_at, payment_reference)
values ('de000000-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000000', 'aaaaaaaa-0000-0000-0000-000000000000',
        1200, current_date, now() - interval '8 days', 'REF-1');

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

select is((select count(*) from matrix), 605::bigint, '11×11 状态对 × 5 种操作人，全部试过');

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
select is((select count(*) from matrix where ok), 36::bigint, '转单里一共 36 种（状态对, 操作人）组合能成功（core 单元测试同样是 36）');
select is((select count(*) from matrix where from_status = to_status and err <> 'same_status'), 0::bigint, '同状态一律 same_status');
select is((select count(*) from matrix where private.is_terminal_status(from_status) and from_status <> to_status and err <> 'from_terminal'),
  0::bigint, '终点状态一律 from_terminal');
select is((select count(*) from matrix m where not ok and m.from_status <> m.to_status and not private.is_terminal_status(m.from_status)
           and not exists (select 1 from public.deal_transitions r where r.from_status = m.from_status and r.to_status = m.to_status)
           and err <> 'transition_not_allowed'), 0::bigint, '规则表里没有的变化一律 transition_not_allowed');
select is((select count(*) from matrix where actor = 'outsider' and ok), 0::bigint, '无关的公司什么都做不了');
select is((select count(*) from public.deal_events), 0::bigint, '每次试探都回滚了，没有留下日志');

-- 复原 d1
delete from public.settlements where deal_id = 'de000000-0000-0000-0000-000000000001';
delete from public.agreements where deal_id = 'de000000-0000-0000-0000-000000000001';
select pg_temp.force_status('de000000-0000-0000-0000-000000000001', 'negotiating');
select set_config('tendernord.in_transition', 'on', true);
update public.deals set amount = null, completion_submitted_at = null where id = 'de000000-0000-0000-0000-000000000001';
select set_config('tendernord.in_transition', 'off', true);

-- ================================================================ 2. 点感兴趣：每家一笔
select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select is((public.express_interest('99999999-0000-0000-0000-000000000001', 'cccccccc-0000-0000-0000-000000000000', 'Kan starte mandag')).status,
  'negotiating'::public.deal_status, 'C 点感兴趣：开一笔自己的合作，从洽谈中开始');
select throws_ok($$select public.express_interest('99999999-0000-0000-0000-000000000001', 'cccccccc-0000-0000-0000-000000000000')$$,
  'P0001', 'already_interested', '同一家不能对同一条帖子开两笔');
select pg_temp.logout();
select is((select interest_count from public.posts where id = '99999999-0000-0000-0000-000000000001'), 2, '帖子显示「2 家公司感兴趣」（B 和 C）');

create temp table d3 as select id from public.deals
 where post_id = '99999999-0000-0000-0000-000000000001' and receiver_company_id = 'cccccccc-0000-0000-0000-000000000000';
grant select on d3 to public;

select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.express_interest('99999999-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000000')$$,
  'P0001', 'own_post', '不能对自己的帖子点感兴趣');
select pg_temp.logout();
select pg_temp.login('d0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.express_interest('99999999-0000-0000-0000-000000000001', 'dddddddd-0000-0000-0000-000000000000')$$,
  'P0001', 'company_not_verified', '未认证的公司不能点感兴趣');
select pg_temp.logout();
select pg_temp.login('b0000000-0000-0000-0000-000000000003');
select throws_ok($$select public.express_interest('99999999-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'not_allowed', '工人不能代表公司点感兴趣');
select throws_ok($$select public.express_interest('99999999-0000-0000-0000-000000000003', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'not_allowed', '（角色检查在前）');
select pg_temp.logout();
select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.express_interest('99999999-0000-0000-0000-000000000003', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'post_not_open', '草稿帖不能点感兴趣');
select pg_temp.logout();

-- ================================================================ 3. 协议：两套模板，只认这一家的
select throws_ok($$select pg_temp.agree('de000000-0000-0000-0000-000000000001', 'subcontract_v1', 'bbbbbbbb-0000-0000-0000-000000000000',
                     'a0000000-0000-0000-0000-000000000001', 'b0000000-0000-0000-0000-000000000001')$$,
  'P0001', 'agreement_template_mismatch', '转单只能用转单协议');
select throws_ok($$select pg_temp.agree('de000000-0000-0000-0000-000000000001', 'referral_v1', 'cccccccc-0000-0000-0000-000000000000',
                     'a0000000-0000-0000-0000-000000000001', 'c0000000-0000-0000-0000-000000000001')$$,
  'P0001', 'agreement_receiver_mismatch', '协议上的接单方必须是这笔合作的接单方');
select throws_ok($$insert into public.agreements (deal_id, template, receiver_company_id, clauses)
  values ('de000000-0000-0000-0000-000000000001', 'referral_v1', 'bbbbbbbb-0000-0000-0000-000000000000', pg_temp.clauses())$$,
  'P0001', 'agreement_commission_required', '转单协议必须写返佣条件');
select throws_ok($$insert into public.agreements (deal_id, template, receiver_company_id, commission_terms, clauses)
  values ('de000000-0000-0000-0000-000000000001', 'referral_v1', 'bbbbbbbb-0000-0000-0000-000000000000',
          '{"kind":"percent","value":10}', '[{"key":"payment","text":"x"}]')$$,
  'P0001', 'agreement_clauses_incomplete', '协议必须含全部必备条款（含「客户不接受换公司时可无责取消」）');
select throws_ok($$insert into public.agreements (deal_id, template, receiver_company_id, commission_terms, clauses)
  values ('de000000-0000-0000-0000-000000000001', 'referral_v1', 'bbbbbbbb-0000-0000-0000-000000000000',
          '{"kind":"percent","value":10,"base":"job_amount_incl_moms"}', pg_temp.clauses())$$,
  '23514', null, '返佣只能按订单不含 moms 的金额算');

-- C 的协议双方都同意了，但那是 C 那一笔的，不能让 B 签约
select pg_temp.agree((select id from d3), 'referral_v1', 'cccccccc-0000-0000-0000-000000000000',
                     'a0000000-0000-0000-0000-000000000001', 'c0000000-0000-0000-0000-000000000001');
select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000001', 'signed', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'guard_failed: terms_agreed', '别家的协议不算数');
select pg_temp.logout();

select throws_ok($$insert into public.agreements (deal_id, template, receiver_company_id, commission_terms, clauses,
                               poster_accepted_at, poster_accepted_by, receiver_accepted_at, receiver_accepted_by)
  values ('de000000-0000-0000-0000-000000000001', 'referral_v1', 'bbbbbbbb-0000-0000-0000-000000000000', '{"kind":"percent","value":10}',
          pg_temp.clauses(), now(), 'a0000000-0000-0000-0000-000000000001', now(), 'b0000000-0000-0000-0000-000000000003')$$,
  'P0001', 'agreement_acceptor_not_allowed', '工人不能代表公司同意协议');
select throws_ok($$insert into public.agreements (deal_id, template, receiver_company_id, commission_terms, clauses)
  values ('de000000-0000-0000-0000-000000000001', 'referral_v1', 'bbbbbbbb-0000-0000-0000-000000000000', '{"kind":"percent","value":10}',
          (select jsonb_agg(jsonb_build_object('key', k, 'text', '')) from unnest(private.required_agreement_clauses()) k))$$,
  'P0001', 'agreement_clauses_incomplete', '条款文字不能是空的');

insert into public.agreements (id, deal_id, template, receiver_company_id, commission_terms, clauses, poster_accepted_at, poster_accepted_by)
values ('a9000000-0000-0000-0000-000000000001', 'de000000-0000-0000-0000-000000000001', 'referral_v1',
        'bbbbbbbb-0000-0000-0000-000000000000', '{"kind":"percent","value":10,"base":"job_amount_ex_moms"}',
        pg_temp.clauses(), now(), 'a0000000-0000-0000-0000-000000000001');
select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000001', 'signed', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'guard_failed: terms_agreed', '接单方还没同意，不能签约');
select pg_temp.logout();
select throws_ok($$update public.agreements set commission_terms = '{"kind":"percent","value":5}' where id = 'a9000000-0000-0000-0000-000000000001'$$,
  'P0001', 'agreement_terms_immutable', '协议条款写进去就不能改，要改就另建一份');
select throws_ok($$update public.agreements set receiver_accepted_at = now(), receiver_accepted_by = 'b0000000-0000-0000-0000-000000000003'
  where id = 'a9000000-0000-0000-0000-000000000001'$$, 'P0001', 'agreement_acceptor_not_allowed', '工人点同意不算数');
select lives_ok($$update public.agreements set receiver_accepted_at = now(), receiver_accepted_by = 'b0000000-0000-0000-0000-000000000001'
  where id = 'a9000000-0000-0000-0000-000000000001'$$, 'B 老板同意');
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
  'P0001', 'deal_not_found', '别的候选公司动不了 B 的这一笔，也探不出它的状态');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000001', 'negotiating', 'cccccccc-0000-0000-0000-000000000000')$$,
  'P0001', 'deal_not_found', '（换一个目标状态，回答还是一样）');
select pg_temp.logout();

-- ================================================================ 4. 签约：同一个事务里关掉同帖其他几笔
select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select is((public.transition_deal('de000000-0000-0000-0000-000000000001', 'signed', 'bbbbbbbb-0000-0000-0000-000000000000')).status,
  'signed'::public.deal_status, 'B 老板：双方同意协议 → 已签约');
select pg_temp.logout();

select is((select status::text || '/' || end_reason from public.deals where id = (select id from d3)),
  'closed/other_company_selected', 'C 那一笔自动关闭，原因「已选定其他公司」');
select is((select status from public.posts where id = '99999999-0000-0000-0000-000000000001'), 'closed'::public.post_status,
  '帖子停止招募');
select is((select agreement_id from public.deals where id = 'de000000-0000-0000-0000-000000000001'),
  'a9000000-0000-0000-0000-000000000001'::uuid, '签约时记下满足条件的那份协议，结算按它算');
select throws_ok($$select pg_temp.agree('de000000-0000-0000-0000-000000000001', 'referral_v1', 'bbbbbbbb-0000-0000-0000-000000000000',
                     'a0000000-0000-0000-0000-000000000001', 'b0000000-0000-0000-0000-000000000001', '{"kind":"percent","value":1}')$$,
  'P0001', 'agreement_only_while_negotiating', '签约以后不能再塞一份新协议（比如把返佣改成 1%）');
select is((select count(*) from public.deal_events where deal_id = (select id from d3) and payload ? 'selected_deal_id'), 0::bigint,
  '没选中的那一笔日志里不记赢家的合作编号');

select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.transition_deal((select id from d3), 'signed', 'cccccccc-0000-0000-0000-000000000000')$$,
  'P0001', 'from_terminal', 'C 那一笔已经结束，不能再签');
select pg_temp.logout();

select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select throws_ok($$update public.posts set status = 'open' where id = '99999999-0000-0000-0000-000000000001'$$,
  'P0001', 'post_already_signed', '签下一家后不能重新招募');
select pg_temp.logout();

-- 唯一约束兜底：即使绕过函数，一条帖子也只能有一笔进入已签约
insert into public.deals (id, post_id, type, poster_company_id, receiver_company_id, commission_terms)
values ('de000000-0000-0000-0000-0000000000dd', '99999999-0000-0000-0000-000000000001', 'referral',
        'aaaaaaaa-0000-0000-0000-000000000000', 'dddddddd-0000-0000-0000-000000000000', '{"kind":"percent","value":10}');
select pg_temp.agree('de000000-0000-0000-0000-0000000000dd', 'referral_v1', 'dddddddd-0000-0000-0000-000000000000',
                     'a0000000-0000-0000-0000-000000000001', 'd0000000-0000-0000-0000-000000000001');
select throws_ok($$select pg_temp.force_status('de000000-0000-0000-0000-0000000000dd', 'signed')$$, '23505', null,
  '一条帖子最多一笔进入已签约（唯一约束）');
select pg_temp.force_status('de000000-0000-0000-0000-0000000000dd', 'closed');

-- ================================================================ 5. 排期、跳过进行中直接完工、7 天自动确认
select pg_temp.login('a0000000-0000-0000-0000-000000000002');
select is((public.transition_deal('de000000-0000-0000-0000-000000000001', 'scheduled', 'aaaaaaaa-0000-0000-0000-000000000000',
          '{"date":"2027-01-10","slot":"08-12"}')).status, 'scheduled'::public.deal_status, 'A 调度：确认排期');
select pg_temp.logout();

select pg_temp.login('b0000000-0000-0000-0000-000000000003');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000001', 'awaiting_completion', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'guard_failed: final_amount_set', '没填最终金额不能点完工');
select throws_ok($$select public.submit_completion('de000000-0000-0000-0000-000000000001', 12000.005, 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'invalid_amount', '金额最多两位小数');
select throws_ok($$select public.submit_completion('de000000-0000-0000-0000-000000000001', 0, 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'invalid_amount', '金额必须大于 0');
select is((public.submit_completion('de000000-0000-0000-0000-000000000001', 12000, 'bbbbbbbb-0000-0000-0000-000000000000')).status,
  'awaiting_completion'::public.deal_status, 'B 工人：从已排期直接点完工，填不含 moms 的金额 12 000（「进行中」不强制）');
select pg_temp.logout();
select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.submit_completion('de000000-0000-0000-0000-000000000001', 1, 'cccccccc-0000-0000-0000-000000000000')$$,
  'P0001', 'deal_not_found', '别的公司不能替 B 点完工');
select pg_temp.logout();
select throws_ok($$update public.deals set amount = 1 where id = 'de000000-0000-0000-0000-000000000001'$$,
  'P0001', 'amount_locked', '点完工以后金额锁住（即使是数据库管理员）');
select ok((select completion_submitted_at is not null from public.deals where id = 'de000000-0000-0000-0000-000000000001'), '记下点完工的时间');

select pg_temp.login_service();
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000001', 'awaiting_settlement')$$,
  'P0001', 'guard_failed: auto_confirm_due', '不到 7 天，系统不能自动确认完工');
select pg_temp.logout();
select is(private.run_due_transitions(), 0, '定时任务：没到期的不动');
select set_config('tendernord.in_transition', 'on', true); -- 把点完工的时间往前拨 8 天
update public.deals set completion_submitted_at = now() - interval '8 days' where id = 'de000000-0000-0000-0000-000000000001';
select set_config('tendernord.in_transition', 'off', true);
select is(private.run_due_transitions(), 1, '定时任务：满 7 天没人确认，自动算完工');
select is((select status from public.deals where id = 'de000000-0000-0000-0000-000000000001'), 'awaiting_settlement'::public.deal_status, '→ 待结返佣');

select results_eq($$select payer_company_id, payee_company_id, commission_amount, moms_amount, due_on, status::text from public.settlements
                    where deal_id = 'de000000-0000-0000-0000-000000000001'$$,
  $$values ('bbbbbbbb-0000-0000-0000-000000000000'::uuid, 'aaaaaaaa-0000-0000-0000-000000000000'::uuid, 1200.00::numeric(12,2),
            0.00::numeric(12,2), current_date + 14, 'pending')$$,
  '生成结算单：接单方付发单方 1 200（12 000 不含 moms × 10%），14 天内付；返佣的 moms 等会计确认，先记 0');

-- ================================================================ 6. 返佣两步：付款方点「已付」、收款方确认或 7 天自动结清
select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.mark_payment_sent('de000000-0000-0000-0000-000000000001', 'MP-1', 'cccccccc-0000-0000-0000-000000000000')$$,
  'P0001', 'deal_not_found', '别的公司碰不到这一笔，也探不出它的状态');
select pg_temp.logout();
select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.mark_payment_sent('de000000-0000-0000-0000-000000000001', 'MP-1', 'aaaaaaaa-0000-0000-0000-000000000000')$$,
  'P0001', 'actor_not_allowed', '收款方不能点「已付」');
select pg_temp.logout();
select pg_temp.login('b0000000-0000-0000-0000-000000000003');
select throws_ok($$select public.mark_payment_sent('de000000-0000-0000-0000-000000000001', 'MP-1', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'role_not_allowed', '工人不能点「已付」');
select pg_temp.logout();
select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.mark_payment_sent('de000000-0000-0000-0000-000000000001', '  ', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'payment_reference_required', '点「已付」必须填流水号或发票号');
select is((public.mark_payment_sent('de000000-0000-0000-0000-000000000001', 'MobilePay 4711', 'bbbbbbbb-0000-0000-0000-000000000000')).payment_reference,
  'MobilePay 4711', 'B 老板点「已付」，填了流水号');
select throws_ok($$select public.mark_payment_sent('de000000-0000-0000-0000-000000000001', 'MP-2', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'payment_already_marked', '不能重复点');
select pg_temp.logout();
select is((select status from public.deals where id = 'de000000-0000-0000-0000-000000000001'), 'awaiting_settlement'::public.deal_status,
  '点「已付」不改状态，只记字段');

select pg_temp.login_service();
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000001', 'settled')$$,
  'P0001', 'guard_failed: auto_settle_due', '不到 7 天，系统不能自动结清');
select pg_temp.logout();
update public.settlements set payer_marked_paid_at = now() - interval '8 days' where deal_id = 'de000000-0000-0000-0000-000000000001';
select is(private.run_due_transitions(), 1, '定时任务：点「已付」满 7 天没人确认也没提异议，自动结清');
select results_eq($$select d.status::text, s.status::text, s.paid_at is not null, s.payee_confirmed_at is null
                    from public.deals d join public.settlements s on s.deal_id = d.id where d.id = 'de000000-0000-0000-0000-000000000001'$$,
  $$values ('settled', 'paid', true, true)$$, '已结清；结算单标为已付；收款方没点确认');

-- ================================================================ 7. 评价不强制
select pg_temp.login('a0000000-0000-0000-0000-000000000001');
insert into public.reviews (deal_id, reviewer_company_id, reviewee_company_id, reviewer_user_id, score, body)
values ('de000000-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000000', 'bbbbbbbb-0000-0000-0000-000000000000',
        'a0000000-0000-0000-0000-000000000001', 5, 'Flot arbejde');
select pg_temp.logout();
set constraints all immediate; -- 评价触发器延迟到提交时跑，测试里手动触发
select is((select status from public.deals where id = 'de000000-0000-0000-0000-000000000001'), 'settled'::public.deal_status,
  '只有一方评价：停在已结清，合作已经算走完');
select pg_temp.login('b0000000-0000-0000-0000-000000000001');
insert into public.reviews (deal_id, reviewer_company_id, reviewee_company_id, reviewer_user_id, score)
values ('de000000-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000000', 'aaaaaaaa-0000-0000-0000-000000000000',
        'b0000000-0000-0000-0000-000000000001', 5);
select pg_temp.logout();
set constraints all immediate;
select is((select status from public.deals where id = 'de000000-0000-0000-0000-000000000001'), 'reviewed'::public.deal_status, '双方都评了 → 已评价');

-- ================================================================ 8. 合作日志
select results_eq(
  $$select coalesce(from_status::text, '∅') || '→' || to_status::text || ' ' || acting_as || ' ' || action from public.deal_events
    where deal_id = 'de000000-0000-0000-0000-000000000001' order by id$$,
  array[
    'negotiating→signed receiver sign', 'signed→scheduled poster confirm_schedule',
    'scheduled→awaiting_completion receiver submit_completion',
    'awaiting_completion→awaiting_settlement system confirm_completion',
    'awaiting_settlement→awaiting_settlement payer mark_payment_sent',
    'awaiting_settlement→settled system confirm_payment', 'settled→reviewed system close_reviews'],
  'B 这一笔的日志按顺序记下了每一步和身份');
select results_eq(
  $$select coalesce(from_status::text, '∅') || '→' || to_status::text || ' ' || acting_as || ' ' || coalesce(payload->>'reason', '')
    from public.deal_events where deal_id = (select id from d3) order by id$$,
  array['∅→negotiating receiver ', 'negotiating→closed system other_company_selected'],
  'C 那一笔：点感兴趣，然后因为选了别家被关闭');
select is((select payload->'client'->>'date' from public.deal_events where deal_id = 'de000000-0000-0000-0000-000000000001'
           and action = 'confirm_schedule'), '2027-01-10', '客户端附带的数据放在 payload.client 下');
select is((select payload->>'reference' from public.deal_events where deal_id = 'de000000-0000-0000-0000-000000000001'
           and action = 'mark_payment_sent'), 'MobilePay 4711', '「已付」的流水号也记进日志');

delete from auth.users where id = 'a0000000-0000-0000-0000-000000000002';
select is((select count(*) from public.deal_events where action = 'confirm_schedule' and actor_user_id is null), 1::bigint,
  'GDPR：删除做过操作的用户，日志还在，只是操作人被清空');

select throws_ok('delete from public.deal_events', 'P0001', 'deal_events_append_only', '合作日志不能删（即使是数据库管理员）');
select throws_ok($$update public.deal_events set action = 'x'$$, 'P0001', 'deal_events_append_only', '合作日志不能改');
select throws_ok('truncate public.deal_events cascade', 'P0001', 'deal_events_append_only', '合作日志不能清空');

-- ================================================================ 9. 分包：自己的协议模板；客户不接受换公司时无责取消
insert into public.quotes (deal_id, issuer_company_id, subtotal, total, status)
values ('de000000-0000-0000-0000-000000000002', 'bbbbbbbb-0000-0000-0000-000000000000', 30000, 30000, 'accepted');
select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000002', 'signed', 'aaaaaaaa-0000-0000-0000-000000000000')$$,
  'P0001', 'guard_failed: terms_agreed', '分包只有报价不够，还要签分包协议');
select pg_temp.logout();
select pg_temp.agree('de000000-0000-0000-0000-000000000002', 'subcontract_v1', 'bbbbbbbb-0000-0000-0000-000000000000',
                     'a0000000-0000-0000-0000-000000000001', 'b0000000-0000-0000-0000-000000000001');
select pg_temp.login('a0000000-0000-0000-0000-000000000004');
select is((public.transition_deal('de000000-0000-0000-0000-000000000002', 'signed', 'aaaaaaaa-0000-0000-0000-000000000000')).status,
  'signed'::public.deal_status, 'A 管理员：分包协议双方同意 → 已签约');
select pg_temp.logout();

select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000002', 'cancelled', 'bbbbbbbb-0000-0000-0000-000000000000', '{}', 'withdrawn_by_receiver')$$,
  'P0001', 'invalid_reason', '取消原因必须属于「已取消」');
select is((public.transition_deal('de000000-0000-0000-0000-000000000002', 'cancelled', 'bbbbbbbb-0000-0000-0000-000000000000', '{}',
           'customer_declined_switch')).end_reason, 'customer_declined_switch', '客户不接受换公司：B 无责取消，原因记下来');
select pg_temp.logout();

select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select lives_ok($$update public.posts set status = 'open' where id = '99999999-0000-0000-0000-000000000002'$$,
  '取消后发单方可以重新招募');
select pg_temp.logout();

select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select is((public.express_interest('99999999-0000-0000-0000-000000000002', 'bbbbbbbb-0000-0000-0000-000000000000')).status,
  'negotiating'::public.deal_status, 'B 可以重新点感兴趣，开一笔新的');
select throws_ok($$select public.transition_deal((select id from public.deals where post_id = '99999999-0000-0000-0000-000000000002'
  and status = 'negotiating'), 'closed', 'bbbbbbbb-0000-0000-0000-000000000000', '{}', 'other_company_selected')$$,
  'P0001', 'invalid_reason', '「已选定其他公司」只能由系统写');
select is((public.transition_deal((select id from public.deals where post_id = '99999999-0000-0000-0000-000000000002'
  and status = 'negotiating'), 'closed', 'bbbbbbbb-0000-0000-0000-000000000000')).end_reason, 'withdrawn_by_receiver', 'B 撤回：原因默认「接单方撤回」');
select public.transition_deal((public.express_interest('99999999-0000-0000-0000-000000000002', 'bbbbbbbb-0000-0000-0000-000000000000')).id,
                              'closed', 'bbbbbbbb-0000-0000-0000-000000000000');
select throws_ok($$select public.express_interest('99999999-0000-0000-0000-000000000002', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'too_many_attempts', '同一家对同一条帖子最多开 3 笔，不能反复点感兴趣、撤回刷屏');
select pg_temp.logout();

-- ================================================================ 10. 分包走完：发单方付款，含 moms；纠纷由平台裁定
update public.companies set moms_registered = true where id = 'cccccccc-0000-0000-0000-000000000000';
select pg_temp.login('c0000000-0000-0000-0000-000000000001');
create temp table d5 as select (public.express_interest('99999999-0000-0000-0000-000000000002', 'cccccccc-0000-0000-0000-000000000000')).id;
select pg_temp.logout();
grant select on d5 to public;
select pg_temp.agree((select id from d5), 'subcontract_v1', 'cccccccc-0000-0000-0000-000000000000',
                     'a0000000-0000-0000-0000-000000000001', 'c0000000-0000-0000-0000-000000000001');
select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select public.transition_deal((select id from d5), 'signed', 'aaaaaaaa-0000-0000-0000-000000000000');
select public.transition_deal((select id from d5), 'scheduled', 'aaaaaaaa-0000-0000-0000-000000000000');
select pg_temp.logout();
select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select is((public.transition_deal((select id from d5), 'in_progress', 'cccccccc-0000-0000-0000-000000000000')).status,
  'in_progress'::public.deal_status, 'C 开工（也可以选择走「进行中」）');
select public.submit_completion((select id from d5), 30000, 'cccccccc-0000-0000-0000-000000000000');
select pg_temp.logout();
select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select public.transition_deal((select id from d5), 'awaiting_settlement', 'aaaaaaaa-0000-0000-0000-000000000000');
select pg_temp.logout();
select results_eq($$select payer_company_id, payee_company_id, commission_amount, moms_amount from public.settlements where deal_id = (select id from d5)$$,
  $$values ('aaaaaaaa-0000-0000-0000-000000000000'::uuid, 'cccccccc-0000-0000-0000-000000000000'::uuid, 30000.00::numeric(12,2), 7500.00::numeric(12,2))$$,
  '分包结算：发单方付接单方 30 000，接单方注册了 moms，加 7 500');

-- 纠纷会让 7 天重新计时：A 点了「已付」，过了 8 天 C 才提异议；平台裁定回到待付款后，旧的「已付」作废
select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select public.mark_payment_sent((select id from d5), 'Bank 123', 'aaaaaaaa-0000-0000-0000-000000000000');
select pg_temp.logout();
update public.settlements set payer_marked_paid_at = now() - interval '8 days' where deal_id = (select id from d5);
select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select is((public.transition_deal((select id from d5), 'disputed', 'cccccccc-0000-0000-0000-000000000000')).status,
  'disputed'::public.deal_status, 'C 说没收到钱，提出纠纷');
select pg_temp.logout();
select is(private.run_due_transitions(), 0, '纠纷中不会被自动结清');
select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.transition_deal((select id from d5), 'awaiting_settlement', 'cccccccc-0000-0000-0000-000000000000')$$,
  'P0001', 'actor_not_allowed', '纠纷只能由平台裁定');
select pg_temp.logout();
select pg_temp.login('50000000-0000-0000-0000-000000000001');
select is((public.transition_deal((select id from d5), 'awaiting_settlement')).status, 'awaiting_settlement'::public.deal_status,
  '平台裁定后回到待付款');
select pg_temp.logout();
select is((select count(*) from public.settlements where deal_id = (select id from d5)), 1::bigint, '回到待付款不会重复生成结算单');
select ok((select payer_marked_paid_at is null and payment_reference is null from public.settlements where deal_id = (select id from d5)),
  '旧的「已付」作废，7 天重新计时（流水号还在合作日志里）');
select is(private.run_due_transitions(), 0, '裁定后不会马上被自动结清');
select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select ok((public.mark_payment_sent((select id from d5), 'Bank 456', 'aaaaaaaa-0000-0000-0000-000000000000')).payer_marked_paid_at is not null,
  'A 可以重新点「已付」');
select pg_temp.logout();
select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.transition_deal((select id from d5), 'settled', 'aaaaaaaa-0000-0000-0000-000000000000')$$,
  'P0001', 'actor_not_allowed', '分包里付款的发单方不能自己点「已收到」');
select pg_temp.logout();
select pg_temp.login('c0000000-0000-0000-0000-000000000001');
select is((public.transition_deal((select id from d5), 'settled', 'cccccccc-0000-0000-0000-000000000000')).status,
  'settled'::public.deal_status, '收款的 C 点「已收到」→ 已结清');
select pg_temp.logout();
select ok((select payee_confirmed_at is not null from public.settlements where deal_id = (select id from d5)), '记下收款方确认的时间');

-- ================================================================ 11. 其他保护
select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.transition_deal('de000000-0000-0000-0000-000000000002', 'closed', 'aaaaaaaa-0000-0000-0000-000000000000', '"x"')$$,
  'P0001', 'payload_invalid', '附带数据必须是对象');
select throws_ok(format($$select public.transition_deal('de000000-0000-0000-0000-000000000002', 'closed', 'aaaaaaaa-0000-0000-0000-000000000000', %L)$$,
  jsonb_build_object('note', repeat('x', 5000))), 'P0001', 'payload_invalid', '附带数据不能超过 4 KB');
select pg_temp.logout();

select throws_ok($$update public.deals set status = 'signed' where id = (select id from d3)$$,
  'P0001', 'status_change_requires_transition_deal', '即使是数据库管理员，也不能绕过状态函数改状态');
select throws_ok($$update public.deals set end_reason = 'expired' where id = 'de000000-0000-0000-0000-000000000002'$$,
  'P0001', 'status_change_requires_transition_deal', '结束原因也不能绕过状态函数改');
select throws_ok($$insert into public.deals (post_id, type, poster_company_id, receiver_company_id, status) values
  ('99999999-0000-0000-0000-000000000002', 'subcontract', 'aaaaaaaa-0000-0000-0000-000000000000', 'dddddddd-0000-0000-0000-000000000000', 'signed')$$,
  'P0001', 'deal_must_start_negotiating', '新合作必须从洽谈中开始');
select throws_ok($$insert into public.deals (post_id, type, poster_company_id, receiver_company_id) values
  ('99999999-0000-0000-0000-000000000002', 'referral', 'aaaaaaaa-0000-0000-0000-000000000000', 'dddddddd-0000-0000-0000-000000000000')$$,
  '23503', null, '合作类型必须和帖子一致');
select throws_ok($$insert into public.deals (post_id, type, poster_company_id, receiver_company_id) values
  ('99999999-0000-0000-0000-000000000002', 'subcontract', 'aaaaaaaa-0000-0000-0000-000000000000', 'aaaaaaaa-0000-0000-0000-000000000000')$$,
  '23514', null, '不能和自己合作');

-- 第一版没开的合作类型：不能点感兴趣
insert into public.posts (id, company_id, type, title, status) values
  ('99999999-0000-0000-0000-0000000000a1', 'aaaaaaaa-0000-0000-0000-000000000000', 'request', 'Behov', 'open');
select pg_temp.login('b0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.express_interest('99999999-0000-0000-0000-0000000000a1', 'bbbbbbbb-0000-0000-0000-000000000000')$$,
  'P0001', 'deal_type_not_open', 'v1 只开转单和找分包');
select pg_temp.logout();

-- 一个人同时在两家公司：不能用另一家去接自己公司的帖子
insert into public.posts (id, company_id, type, title, status) values
  ('99999999-0000-0000-0000-0000000000a2', 'aaaaaaaa-0000-0000-0000-000000000000', 'subcontract', 'Maling', 'open');
insert into public.memberships (user_id, company_id, role) values ('a0000000-0000-0000-0000-000000000001', 'cccccccc-0000-0000-0000-000000000000', 'admin');
select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select throws_ok($$select public.express_interest('99999999-0000-0000-0000-0000000000a2', 'cccccccc-0000-0000-0000-000000000000')$$,
  'P0001', 'own_post', '一个人坐两边不行');
select pg_temp.logout();
select pg_temp.login('c0000000-0000-0000-0000-000000000001');
create temp table d6 as select (public.express_interest('99999999-0000-0000-0000-0000000000a2', 'cccccccc-0000-0000-0000-000000000000')).id;
select pg_temp.logout();
grant select on d6 to public;
select throws_ok($$select pg_temp.agree((select id from d6), 'subcontract_v1', 'cccccccc-0000-0000-0000-000000000000',
                     'a0000000-0000-0000-0000-000000000001', 'c0000000-0000-0000-0000-000000000001')$$,
  'P0001', 'agreement_acceptor_not_allowed', '同时在两家公司的人，不能替发单方同意协议');
delete from public.memberships where user_id = 'a0000000-0000-0000-0000-000000000001' and company_id = 'cccccccc-0000-0000-0000-000000000000';

-- 定时任务：一笔出错不拖累其他几笔
insert into public.deals (id, post_id, type, poster_company_id, receiver_company_id)
values ('de000000-0000-0000-0000-0000000000ee', '99999999-0000-0000-0000-000000000004', 'subcontract',
        'dddddddd-0000-0000-0000-000000000000', 'bbbbbbbb-0000-0000-0000-000000000000');
select pg_temp.agree('de000000-0000-0000-0000-0000000000ee', 'subcontract_v1', 'bbbbbbbb-0000-0000-0000-000000000000',
                     'd0000000-0000-0000-0000-000000000001', 'b0000000-0000-0000-0000-000000000001');
select pg_temp.force_status('de000000-0000-0000-0000-0000000000ee', 'awaiting_completion');
select set_config('tendernord.in_transition', 'on', true);
update public.deals set completion_submitted_at = now() - interval '8 days' where id = 'de000000-0000-0000-0000-0000000000ee';
select set_config('tendernord.in_transition', 'off', true);
select lives_ok('select private.run_due_transitions()', '有一笔数据坏了（没有金额），定时任务照样跑完');
select is((select error from private.due_transition_failures where deal_id = 'de000000-0000-0000-0000-0000000000ee'),
  'settlement_amount_missing', '出错的那一笔记进失败表，运营去看');

-- ================================================================ 12. 返佣计算：和 core 的 computeCommission 用同一组数字
select results_eq($$select private.commission_amount(t::jsonb, a) from (values
    ('{"kind":"percent","value":10}', 12000::numeric), ('{"kind":"percent","value":7.5}', 12345.67),
    ('{"kind":"percent","value":5}', 10.10), ('{"kind":"percent","value":12.25}', 999999.99),
    ('{"kind":"fixed","value":1500}', 80000), ('{"kind":"percent","value":10}', 0)) v(t, a)$$,
  $$values (1200.00::numeric), (925.93), (0.51), (122500.00), (1500.00), (0.00)$$,
  '数据库算出的返佣和 packages/core 的 SHARED_CASES 一样');

select * from finish();
rollback;

-- Tendernord v0.1 · 1/6 扩展、枚举、通用函数
-- 所有对象建在 public；只给服务端用的辅助函数放在 private（不通过 API 暴露）。

create extension if not exists postgis with schema extensions;

create schema if not exists private;
revoke all on schema private from public;
grant usage on schema private to authenticated, service_role;

-- 公司成员角色：老板、管理员、调度、工人
create type public.member_role as enum ('owner', 'admin', 'dispatcher', 'worker');

-- 企业认证状态（CVR、保险）
create type public.verification_status as enum ('pending', 'verified', 'rejected');

-- 合作类型：转单、找分包、长期合作、需求、组队投标、联合采购、培训
create type public.post_type as enum
  ('referral', 'subcontract', 'long_term', 'request', 'joint_bid', 'group_purchase', 'training');

create type public.post_status as enum ('draft', 'open', 'closed');

-- 帖子状态：open 就是「招募中」。「招募中」只属于帖子，不属于合作。
-- 合作状态：8 个主状态 + 3 个出口，从「洽谈中」开始。与 packages/core 的 DEAL_STATUSES 顺序一致。
create type public.deal_status as enum (
  'negotiating', 'signed', 'scheduled', 'in_progress',
  'awaiting_completion', 'awaiting_settlement', 'settled', 'reviewed',
  'closed', 'cancelled', 'disputed'
);

create type public.quote_status as enum ('sent', 'accepted', 'rejected', 'countered', 'expired');
create type public.message_kind as enum ('text', 'image', 'file', 'location', 'card', 'system');
create type public.card_kind as enum ('quote', 'agreement', 'schedule', 'completion', 'settlement', 'review');
create type public.settlement_status as enum ('pending', 'paid', 'overdue', 'waived');
create type public.tender_source as enum ('ted', 'udbud');
create type public.tender_notice_kind as enum ('open', 'award', 'prior_information');

-- updated_at 自动更新
create function private.touch_updated_at() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();
  return new;
end $$;

-- 返佣条件的格式：{"kind":"percent","value":10,"base":"job_amount_ex_moms"}
--                或 {"kind":"fixed","value":1500,"currency":"DKK"}
-- 返佣一律按订单不含 moms 的金额算，base 只能是 job_amount_ex_moms（或不写）。付款期限在协议上，不在这里。
-- 只允许这几个键；固定额最多 1 000 000、两位小数。与 packages/core 的 validCommissionTerms 一致。
-- 注意整个表达式包在 coalesce(…, false) 里：缺键时 SQL 会算出 NULL，而 CHECK 把 NULL 当成通过。
create function private.valid_commission_terms(t jsonb) returns boolean
language sql immutable set search_path = '' as $$
  select t is null or coalesce(
    jsonb_typeof(t) = 'object'
    and t->>'kind' in ('percent', 'fixed')
    and jsonb_typeof(t->'value') = 'number'
    and (t->>'value')::numeric > 0
    and round((t->>'value')::numeric, 2) = (t->>'value')::numeric
    and case t->>'kind'
      when 'percent' then (t->>'value')::numeric <= 100
        and (t->'base' is null or t->>'base' = 'job_amount_ex_moms')
        and (select bool_and(k in ('kind', 'value', 'base')) from jsonb_object_keys(t) k)
      when 'fixed' then (t->>'value')::numeric <= 1000000
        and (t->'currency' is null or t->>'currency' = 'DKK')
        and (select bool_and(k in ('kind', 'value', 'currency')) from jsonb_object_keys(t) k)
    end,
    false)
$$;

-- 应付返佣（不含 moms）：按订单不含 moms 的金额算，四舍五入到 øre。与 core 的 computeCommission 一致。
create function private.commission_amount(t jsonb, job_amount_ex_moms numeric) returns numeric
language sql immutable set search_path = '' as $$
  select case t->>'kind'
    when 'percent' then round(job_amount_ex_moms * (t->>'value')::numeric / 100, 2)
    when 'fixed' then round((t->>'value')::numeric, 2)
  end
$$;

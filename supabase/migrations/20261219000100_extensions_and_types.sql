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

-- 合作状态：9 个主状态 + 3 个出口。与 packages/core 的 DEAL_STATUSES 顺序一致。
create type public.deal_status as enum (
  'recruiting', 'negotiating', 'signed', 'scheduled', 'in_progress',
  'awaiting_completion', 'awaiting_settlement', 'settled', 'reviewed',
  'closed', 'cancelled', 'disputed'
);

create type public.agreement_kind as enum ('commission', 'long_term');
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

-- 返佣条件的格式：{"kind":"percent","value":10,"base":"job_amount_ex_moms","due_days":14}
--                或 {"kind":"fixed","value":1500,"currency":"DKK","due_days":14}
create function private.valid_commission_terms(t jsonb) returns boolean
language sql immutable set search_path = '' as $$
  select t is null or (
    jsonb_typeof(t) = 'object'
    and t->>'kind' in ('percent', 'fixed')
    and jsonb_typeof(t->'value') = 'number'
    and (t->>'value')::numeric > 0
    and (t->>'kind' <> 'percent' or (t->>'value')::numeric <= 100)
    and (t->'due_days' is null or (jsonb_typeof(t->'due_days') = 'number' and (t->>'due_days')::int between 0 and 365))
  )
$$;

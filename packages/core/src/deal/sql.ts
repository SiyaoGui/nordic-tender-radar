import { AGREEMENT_TEMPLATES, REQUIRED_CLAUSES } from '../agreements/templates.js';
import { COMMISSION_BASE } from './commission.js';
import { COMMITTED_STATUSES, DEAL_TIMERS, END_REASONS, MAX_DEALS_PER_COMPANY_PER_POST, TERMINAL_STATUSES } from './statuses.js';
import { TRANSITIONS } from './transitions.js';

export const SQL_BEGIN = '-- BEGIN GENERATED: deal rules (pnpm gen:sql)';
export const SQL_END = '-- END GENERATED: deal rules';

const lit = (s: string) => `'${s.replace(/'/g, "''")}'`;
const arr = (xs: readonly string[]) => `array[${xs.map(lit).join(', ')}]::text[]`;
const statusList = (xs: readonly string[]) => xs.map(lit).join(', ');

/**
 * 从 core 生成数据库里的规则：状态变化表、结束原因、自动推进期限、终点状态、协议模板。
 * 迁移文件里的这一段必须和这里的输出一字不差，单元测试会检查。
 */
export function rulesSql(): string {
  const transitions = TRANSITIONS.map(
    (r) =>
      `  (${lit(r.from)}, ${lit(r.to)}, ${lit(r.action)}, ${arr(r.actors)}, ${arr(r.memberRoles)}, ${arr(r.guards)}, ${arr(r.systemGuards)})`,
  );
  const reasons = END_REASONS.map((r) => `  (${lit(r.status)}, ${lit(r.reason)}, ${arr(r.by)})`);
  const timers = Object.entries(DEAL_TIMERS).map(([name, days]) => `  (${lit(name)}, ${days})`);
  const templates = Object.values(AGREEMENT_TEMPLATES).map(
    (t) => `  (${lit(t.id)}, ${lit(t.dealType)}, ${lit(t.customerResponsible)}, ${t.requiresCommission})`,
  );
  return [
    SQL_BEGIN,
    'insert into public.deal_transitions (from_status, to_status, action, actors, member_roles, guards, system_guards) values',
    transitions.join(',\n') + ';',
    '',
    'insert into private.deal_end_reasons (status, reason, allowed_by) values',
    reasons.join(',\n') + ';',
    '',
    'insert into private.deal_timers (name, days) values',
    timers.join(',\n') + ';',
    '',
    'create function private.max_deals_per_company_per_post() returns int',
    "language sql immutable set search_path = '' as $$",
    `  select ${MAX_DEALS_PER_COMPANY_PER_POST}`,
    '$$;',
    '',
    'insert into private.agreement_templates (template, deal_type, customer_responsible, requires_commission) values',
    templates.join(',\n') + ';',
    '',
    'create function private.is_terminal_status(s public.deal_status) returns boolean',
    "language sql immutable set search_path = '' as $$",
    `  select s in (${statusList(TERMINAL_STATUSES)})`,
    '$$;',
    '',
    'create function private.is_committed_status(s public.deal_status) returns boolean',
    "language sql immutable set search_path = '' as $$",
    `  select s in (${statusList(COMMITTED_STATUSES)})`,
    '$$;',
    '',
    'create function private.required_agreement_clauses() returns text[]',
    "language sql immutable set search_path = '' as $$",
    `  select ${arr(REQUIRED_CLAUSES)}`,
    '$$;',
    '',
    'create function private.commission_base() returns text',
    "language sql immutable set search_path = '' as $$",
    `  select ${lit(COMMISSION_BASE)}::text`,
    '$$;',
    SQL_END,
  ].join('\n');
}

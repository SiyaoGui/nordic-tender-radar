import { TRANSITIONS } from './transitions.js';

export const SQL_BEGIN = '-- BEGIN GENERATED: deal_transitions (pnpm gen:sql)';
export const SQL_END = '-- END GENERATED: deal_transitions';

const lit = (s: string) => `'${s.replace(/'/g, "''")}'`;
const arr = (xs: readonly string[]) => `array[${xs.map(lit).join(', ')}]::text[]`;

/**
 * 从 TRANSITIONS 生成数据库规则表的插入语句。
 * 迁移文件里的这一段必须和这里的输出一字不差，单元测试会检查。
 */
export function transitionsSql(): string {
  const rows = TRANSITIONS.map(
    (r) =>
      `  (${lit(r.from)}, ${lit(r.to)}, ${lit(r.action)}, ${arr(r.actors)}, ${arr(r.memberRoles)}, ${arr(r.guards)})`,
  );
  return [
    SQL_BEGIN,
    'insert into public.deal_transitions (from_status, to_status, action, actors, member_roles, guards) values',
    rows.join(',\n') + ';',
    SQL_END,
  ].join('\n');
}

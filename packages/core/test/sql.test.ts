import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { SQL_BEGIN, SQL_END, TRANSITIONS, rulesSql } from '../src/index.js';

const MIGRATIONS = join(import.meta.dirname, '../../../supabase/migrations');

describe('数据库规则和 TypeScript 规则一致', () => {
  it('迁移文件里的 GENERATED 段和生成结果一字不差（不一致就运行 pnpm gen:sql）', () => {
    const files = readdirSync(MIGRATIONS).filter((f) => f.endsWith('.sql'));
    const hits = files.filter((f) => readFileSync(join(MIGRATIONS, f), 'utf8').includes(SQL_BEGIN));
    expect(hits).toHaveLength(1);
    const text = readFileSync(join(MIGRATIONS, hits[0]!), 'utf8');
    const block = text.slice(text.indexOf(SQL_BEGIN), text.indexOf(SQL_END) + SQL_END.length);
    expect(block).toBe(rulesSql());
  });
  it('每条状态规则一行', () => {
    const sql = rulesSql();
    const section = sql.slice(sql.indexOf('deal_transitions'), sql.indexOf('deal_end_reasons'));
    expect(section.split('\n').filter((l) => l.startsWith('  ('))).toHaveLength(TRANSITIONS.length);
  });
});

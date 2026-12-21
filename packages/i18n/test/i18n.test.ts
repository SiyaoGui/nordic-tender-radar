import { describe, expect, it } from 'vitest';
import { REGISTER_ERRORS } from '../../api/src/errors';
import { LOCALES, fill, localeFromHeader, messages } from '../src/index';

const flat = (o: object, prefix = ''): Array<[string, string]> =>
  Object.entries(o).flatMap(([k, v]) => (typeof v === 'string' ? [[prefix + k, v] as [string, string]] : flat(v as object, `${prefix}${k}.`)));

describe('界面文字', () => {
  it.each(LOCALES)('%s：键和丹麦语一样，没有空的，占位符一致', (locale) => {
    const base = flat(messages('da'));
    const mine = new Map(flat(messages(locale)));
    expect([...mine.keys()].sort()).toEqual(base.map(([k]) => k).sort());
    for (const [k, v] of base) {
      expect(mine.get(k)!.trim(), k).not.toBe('');
      expect(mine.get(k)!.match(/\{\w+\}/g) ?? [], k).toEqual(v.match(/\{\w+\}/g) ?? []);
    }
  });
  it('数据库的每个注册错误都有对应文字', () => {
    for (const code of REGISTER_ERRORS) expect(messages('da').errors).toHaveProperty(code);
  });
  it('按浏览器语言选', () => {
    expect(localeFromHeader('zh-CN,zh;q=0.9,en;q=0.8')).toBe('zh');
    expect(localeFromHeader('sv;q=0.5, en;q=0.9')).toBe('en');
    expect(localeFromHeader('sv')).toBe('da');
    expect(localeFromHeader(null)).toBe('da');
  });
  it('占位符', () => {
    expect(fill('til {email}.', { email: 'a@b.dk' })).toBe('til a@b.dk.');
    expect(fill('{x}', {})).toBe('{x}');
  });
});

import { describe, expect, it } from 'vitest';
import { isValidCvr, normalizeCvr } from '../src/index';

describe('CVR 号', () => {
  it('各种写法都能认', () => {
    for (const s of ['10150817', ' 10 15 08 17 ', 'DK10150817', 'dk-1015 0817', '10.15.08.17', 'CVR 10150817', 'CVR-nr. 10150817', 'cvr-nummer: DK 10150817']) expect(normalizeCvr(s)).toBe('10150817');
  });
  it('校验位', () => {
    expect(isValidCvr('10150817')).toBe(true); // Erhvervsstyrelsen
    expect(isValidCvr('10150818')).toBe(false);
    expect(isValidCvr('10510817')).toBe(false); // 两位写反
  });
  it('长度和字符', () => {
    for (const s of ['', '1015081', '101508170', '1015081a', '00000000']) expect(isValidCvr(s)).toBe(false);
  });
});

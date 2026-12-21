/** CVR 号：8 位数字，最后一位是模 11 校验。 */

const WEIGHTS = [2, 7, 6, 5, 4, 3, 2, 1];

/** 只留数字部分。认得丹麦公司常见的写法："CVR-nr. 25313763"、"DK25313763"、"25 31 37 63"。 */
export function normalizeCvr(input: string): string {
  return input.replace(/[\s.:\-]/g, '').replace(/^cvr(nummer|nr)?/i, '').replace(/^dk/i, '');
}

export function isValidCvr(cvr: string): boolean {
  if (!/^[1-9][0-9]{7}$/.test(cvr)) return false;
  return WEIGHTS.reduce((sum, w, i) => sum + w * Number(cvr[i]), 0) % 11 === 0;
}

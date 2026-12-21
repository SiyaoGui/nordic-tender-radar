/** 数据库函数抛出的错误码（raise exception 'xxx'），界面按它显示对应的文字。 */
export const REGISTER_ERRORS = [
  'invalid_cvr',
  'too_many_lookups',
  'cvr_busy',
  'cvr_not_looked_up',
  'moms_answer_required',
  'company_ended',
  'already_registered',
  'cvr_taken',
  'too_many_companies',
] as const;
export type RegisterError = (typeof REGISTER_ERRORS)[number];

export function toRegisterError(message: string | undefined): RegisterError | null {
  return REGISTER_ERRORS.find((code) => code === message) ?? null;
}

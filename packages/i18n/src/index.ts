/** 丹麦语、英语、中文。第 6 步实现。 */
export const LOCALES = ['da', 'en', 'zh'] as const;
export type Locale = (typeof LOCALES)[number];

import 'server-only';
import { isLocale, localeFromHeader, messages, type Locale } from '@tendernord/i18n';
import { cookies, headers } from 'next/headers';
import { cache } from 'react';

export const LOCALE_COOKIE = 'locale';

export const currentLocale = cache(async (): Promise<Locale> => {
  const chosen = (await cookies()).get(LOCALE_COOKIE)?.value;
  return isLocale(chosen) ? chosen : localeFromHeader((await headers()).get('accept-language'));
});

export const t = cache(async () => messages(await currentLocale()));

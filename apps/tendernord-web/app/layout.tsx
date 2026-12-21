import '@fontsource-variable/schibsted-grotesk';
import './globals.css';
import type { Metadata, Viewport } from 'next';
import Link from 'next/link';
import type { ReactNode } from 'react';
import { LOCALES } from '@tendernord/i18n';
import { logout, setLocale } from '@/lib/actions';
import { env } from '@/lib/env';
import { currentLocale, t } from '@/lib/locale';
import { currentUser } from '@/lib/supabase';

export async function generateMetadata(): Promise<Metadata> {
  const { meta } = await t();
  return {
    title: { default: meta.title, template: '%s | Tendernord' },
    description: meta.description,
    robots: env.indexable() ? undefined : { index: false, follow: false },
  };
}
export const viewport: Viewport = { themeColor: '#16337a', colorScheme: 'light' };

const LOCALE_NAMES = { da: 'Dansk', en: 'English', zh: '中文' } as const;

export default async function RootLayout({ children }: { children: ReactNode }) {
  const [locale, m, user] = await Promise.all([
    currentLocale(),
    t(),
    currentUser().catch(() => null), // Supabase 暂时不通时顶栏照样显示，由页面自己报错
  ]);
  const contact = env.contactEmail();
  return (
    <html lang={locale === 'zh' ? 'zh-Hans' : locale}>
      <body>
        <header className="bar">
          <Link className="brand" href="/" aria-label={m.nav.home}>Tendernord</Link>
          <div className="bar-end">
            <form className="locales" action={setLocale} aria-label={m.nav.language}>
              {LOCALES.map((l) => (
                <button key={l} name="locale" value={l} lang={l} aria-pressed={l === locale}>{LOCALE_NAMES[l]}</button>
              ))}
            </form>
            {user ? (
              <>
                <Link className="quiet" href="/overview">{m.nav.overview}</Link>
                <form action={logout}><button className="quiet">{m.nav.logout}</button></form>
              </>
            ) : (
              <Link className="quiet" href="/login">{m.nav.login}</Link>
            )}
          </div>
        </header>
        <p className="notice">{m.test}</p>
        <main>{children}</main>
        {contact && <footer className="foot"><p>{m.nav.contact}: <a href={`mailto:${contact}`}>{contact}</a></p></footer>}
      </body>
    </html>
  );
}

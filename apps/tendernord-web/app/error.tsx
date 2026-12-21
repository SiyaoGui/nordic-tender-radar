'use client';

import { isLocale, messages } from '@tendernord/i18n';
import { useSyncExternalStore } from 'react';

const never = () => () => {};

/** 出错页面在浏览器里渲染，语言从 <html lang> 取。 */
export default function ErrorPage({ reset }: { reset: () => void }) {
  const lang = useSyncExternalStore(never, () => document.documentElement.lang.slice(0, 2), () => 'da');
  const { crash } = messages(isLocale(lang) ? lang : 'da');
  return (
    <section className="narrow">
      <h1>{crash.title}</h1>
      <p className="lead">{crash.body}</p>
      <button className="button" onClick={reset}>{crash.retry}</button>
    </section>
  );
}

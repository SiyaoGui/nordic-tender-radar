import Link from 'next/link';
import { t } from '@/lib/locale';

export default async function NotFound() {
  const { notFound } = await t();
  return (
    <section className="narrow">
      <h1>{notFound.title}</h1>
      <p className="lead"><Link href="/">{notFound.link}</Link></p>
    </section>
  );
}

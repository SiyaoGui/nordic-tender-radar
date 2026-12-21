import { fill } from '@tendernord/i18n';
import { cookies } from 'next/headers';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import { t } from '@/lib/locale';
import { CodeForm } from './code-form';

export async function generateMetadata() {
  return { title: (await t()).login.checkTitle };
}

export default async function CheckInbox() {
  const email = (await cookies()).get('login_email')?.value;
  if (!email) redirect('/login');
  const m = await t();
  return (
    <section className="narrow">
      <h1>{m.login.checkTitle}</h1>
      <p className="lead">{fill(m.login.checkLead, { email })}</p>
      <CodeForm text={m.login} errors={m.errors} />
      <p><Link href="/login">{m.login.again}</Link></p>
    </section>
  );
}

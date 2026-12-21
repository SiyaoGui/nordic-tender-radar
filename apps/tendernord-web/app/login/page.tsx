import { cookies } from 'next/headers';
import { redirect } from 'next/navigation';
import { t } from '@/lib/locale';
import { currentUser } from '@/lib/supabase';
import { EmailForm } from './email-form';

export async function generateMetadata() {
  return { title: (await t()).login.title };
}

export default async function Login({ searchParams }: { searchParams: Promise<{ error?: string | string[] }> }) {
  if (await currentUser()) redirect('/overview');
  const m = await t();
  const failed = (await searchParams).error === 'link_failed';
  return (
    <section className="narrow">
      <h1>{m.login.title}</h1>
      <p className="lead">{m.login.lead}</p>
      <EmailForm text={m.login} errors={m.errors} initial={{ ...(failed && { error: 'link_failed' as const }), email: (await cookies()).get('login_email')?.value ?? '' }} />
    </section>
  );
}

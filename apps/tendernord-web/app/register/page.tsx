import { redirect } from 'next/navigation';
import { currentLocale, t } from '@/lib/locale';
import { currentUser } from '@/lib/supabase';
import { RegisterForm } from './register-form';

export async function generateMetadata() {
  return { title: (await t()).register.title };
}

export default async function Register() {
  if (!(await currentUser())) redirect('/login');
  const m = await t();
  return (
    <section className="narrow">
      <h1>{m.register.title}</h1>
      <p className="lead">{m.register.lead}</p>
      <RegisterForm locale={await currentLocale()} text={m.register} errors={m.errors} />
    </section>
  );
}

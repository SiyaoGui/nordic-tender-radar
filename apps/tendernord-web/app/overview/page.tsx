import { redirect } from 'next/navigation';
import { Slip } from '@/components/slip';
import { formatAddress } from '@/lib/address';
import { t } from '@/lib/locale';
import { currentUser, userClient } from '@/lib/supabase';

type Row = {
  companies: {
    id: string; cvr: string; name: string; address: string | null; postcode: string | null; city: string | null;
    moms_registered: boolean; verification_status: 'pending' | 'verified' | 'rejected';
  };
};

export async function generateMetadata() {
  return { title: (await t()).overview.title };
}

export default async function Overview() {
  const user = await currentUser();
  if (!user) redirect('/login');
  const { data, error } = await (await userClient())
    .from('memberships')
    .select('companies!inner(id, cvr, name, address, postcode, city, moms_registered, verification_status)')
    .eq('user_id', user.id)
    .order('created_at')
    .returns<Row[]>();
  if (error) throw new Error(`memberships: ${error.code} ${error.message}`);
  if (data.length === 0) redirect('/register');
  const { overview: o, register: r } = await t();
  return (
    <section className="narrow">
      <h1>{o.title}</h1>
      {data.map(({ companies: c }) => (
        <article key={c.id} className="company">
          <Slip copy="white" label={c.name} rows={[
            [r.cvr, c.cvr],
            [r.address, formatAddress(c) || '–'],
            [o.moms, c.moms_registered ? o.momsYes : o.momsNo],
          ]}>
            <p className={`stamp stamp-${c.verification_status}`}>{o[c.verification_status]}</p>
          </Slip>
          <p>{o[`${c.verification_status}Body`]}</p>
        </article>
      ))}
    </section>
  );
}

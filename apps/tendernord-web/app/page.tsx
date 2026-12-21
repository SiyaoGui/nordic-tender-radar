import Link from 'next/link';
import { Slip } from '@/components/slip';
import { t } from '@/lib/locale';
import { currentUser } from '@/lib/supabase';

export default async function Home() {
  const [{ home, slip, nav }, user] = await Promise.all([t(), currentUser()]);
  const shared = [
    [slip.job, slip.jobValue],
    [slip.place, slip.placeValue],
    [slip.commission, slip.commissionValue],
  ] as const;
  return (
    <>
      <section className="hero">
        <div>
          <h1>{home.title}</h1>
          <p className="lead">{home.lead}</p>
          <Link className="button" href={user ? '/overview' : '/login'}>{user ? nav.overview : home.cta}</Link>
          {!user && <p className="hint">{home.ctaNote}</p>}
        </div>
        <div className="pad">
          <Slip copy="white" label={slip.posterCopy} rows={[...shared, [slip.status, <strong key="s">{slip.posterStatus}</strong>]]} />
          <Slip copy="yellow" label={slip.receiverCopy}
            rows={[...shared, [slip.customer, slip.customerHidden], [slip.status, <strong key="s">{slip.receiverStatus}</strong>]]} />
        </div>
      </section>
      <section className="how">
        <h2>{home.howTitle}</h2>
        <ol>
          {[home.steps.one, home.steps.two, home.steps.three].map((s) => (
            <li key={s.title}><h3>{s.title}</h3><p>{s.body}</p></li>
          ))}
        </ol>
      </section>
    </>
  );
}

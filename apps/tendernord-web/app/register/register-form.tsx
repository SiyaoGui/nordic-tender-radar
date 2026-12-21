'use client';

import type { Locale, Messages } from '@tendernord/i18n';
import { useActionState, useEffect, useRef, useState } from 'react';
import { FieldError } from '@/components/field-error';
import { Slip } from '@/components/slip';
import { formatAddress } from '@/lib/address';
import { lookupCompany, registerCompany } from '@/lib/actions';

type Props = { locale: Locale; text: Messages['register']; errors: Messages['errors'] };

const DATE_LOCALE = { da: 'da-DK', en: 'en-GB', zh: 'zh-CN' } as const;

export function RegisterForm({ locale, text, errors }: Props) {
  const [state, lookup, pending] = useActionState(lookupCompany, {});
  const [dismissed, setDismissed] = useState<unknown>(null);
  if (state.company && dismissed !== state) {
    return <Confirm key={state.company.cvr} company={state.company} locale={locale} text={text} errors={errors} onOther={() => setDismissed(state)} />;
  }
  return (
    <form action={lookup} className="form" noValidate>
      <label htmlFor="cvr">{text.cvr}</label>
      <input id="cvr" name="cvr" className="digits" inputMode="numeric" autoComplete="off" maxLength={30} required autoFocus={!!state.company}
        defaultValue={state.company ? '' : state.cvr} aria-invalid={!!state.error} aria-describedby="cvr-hint cvr-error" />
      <p className="hint" id="cvr-hint">{text.cvrHint}</p>
      <FieldError id="cvr-error" text={state.error && errors[state.error]} />
      <button className="button" disabled={pending}>{pending ? text.lookingUp : text.lookup}</button>
    </form>
  );
}

function Confirm({ company, locale, text, errors, onOther }: Props & {
  company: NonNullable<Awaited<ReturnType<typeof lookupCompany>>['company']>;
  onOther: () => void;
}) {
  const [state, register, pending] = useActionState(registerCompany, {});
  // 提交失败时 React 会清空表单，把填过的留住
  const [name, setName] = useState('');
  const [moms, setMoms] = useState('');
  // 表单换成了确认单：把焦点移过去，读屏软件才会念出来
  const heading = useRef<HTMLHeadingElement>(null);
  useEffect(() => heading.current?.focus(), []);
  const founded = company.foundedOn
    && new Intl.DateTimeFormat(DATE_LOCALE[locale], { dateStyle: 'long', timeZone: 'UTC' }).format(new Date(company.foundedOn));
  const rows = ([
    [text.cvr, company.cvr],
    [text.address, formatAddress(company)],
    [text.form, company.companyForm],
    [text.industry, company.industryText],
    [text.founded, founded],
  ] as const).filter(([, v]) => v);
  return (
    <form action={register} className="form" noValidate>
      <h2 ref={heading} tabIndex={-1}>{text.foundTitle}</h2>
      <Slip copy="white" className="printed" label={company.name} rows={rows} />
      <button type="button" className="quiet" onClick={onOther}>{text.other}</button>
      <input type="hidden" name="cvr" value={company.cvr} />
      <label htmlFor="name">{text.yourName}</label>
      <input id="name" name="name" autoComplete="name" maxLength={120} required value={name} onChange={(e) => setName(e.target.value)}
        aria-invalid={state.error === 'name_required'} aria-describedby="register-error" />
      <fieldset aria-describedby="register-error">
        <legend>{text.moms}</legend>
        {(['yes', 'no'] as const).map((v) => (
          <label key={v} className="choice">
            <input type="radio" name="moms" value={v} defaultChecked={moms === v} onChange={() => setMoms(v)} />{text[v]}
          </label>
        ))}
      </fieldset>
      <FieldError id="register-error" text={state.error && errors[state.error]} />
      <button className="button" disabled={pending}>{pending ? text.submitting : text.submit}</button>
      <p className="hint">{text.note}</p>
    </form>
  );
}

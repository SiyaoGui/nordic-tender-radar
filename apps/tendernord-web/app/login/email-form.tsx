'use client';

import type { Messages } from '@tendernord/i18n';
import { useActionState } from 'react';
import { FieldError } from '@/components/field-error';
import { sendLoginEmail, type EmailState } from '@/lib/actions';

export function EmailForm({ text, errors, initial }: { text: Messages['login']; errors: Messages['errors']; initial: EmailState }) {
  const [state, action, pending] = useActionState(sendLoginEmail, initial);
  return (
    <form action={action} className="form" noValidate>
      <label htmlFor="email">{text.email}</label>
      <input id="email" name="email" type="email" autoComplete="email" inputMode="email" required defaultValue={state.email} key={state.email}
        aria-invalid={!!state.error} aria-describedby="email-error" />
      <FieldError id="email-error" text={state.error && errors[state.error]} />
      <button className="button" disabled={pending}>{pending ? text.sending : text.submit}</button>
    </form>
  );
}

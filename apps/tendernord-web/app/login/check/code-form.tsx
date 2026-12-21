'use client';

import type { Messages } from '@tendernord/i18n';
import { useActionState } from 'react';
import { FieldError } from '@/components/field-error';
import { verifyLoginCode } from '@/lib/actions';

export function CodeForm({ text, errors }: { text: Messages['login']; errors: Messages['errors'] }) {
  const [state, action, pending] = useActionState(verifyLoginCode, {});
  return (
    <form action={action} className="form" noValidate>
      <label htmlFor="code">{text.code}</label>
      <input id="code" name="code" className="digits" inputMode="numeric" autoComplete="one-time-code" maxLength={12} required
        aria-invalid={!!state.error} aria-describedby="code-error" />
      <FieldError id="code-error" text={state.error && errors[state.error]} />
      <button className="button" disabled={pending}>{text.codeSubmit}</button>
    </form>
  );
}

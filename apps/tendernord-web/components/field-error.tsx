export function FieldError({ id, text }: { id: string; text: string | undefined }) {
  return <p className="error" id={id} role="alert">{text}</p>;
}

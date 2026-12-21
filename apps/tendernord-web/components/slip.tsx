import type { ReactNode } from 'react';

/** 复写联单的一联。白联是发单方的，黄联是接单方的。 */
export function Slip({ copy, label, rows, children, className = '' }: {
  copy: 'white' | 'yellow';
  label?: string;
  rows: ReadonlyArray<readonly [label: string, value: ReactNode]>;
  children?: ReactNode;
  className?: string;
}) {
  return (
    <div className={`slip slip-${copy} ${className}`}>
      {label && <p className="slip-label">{label}</p>}
      <dl>
        {rows.map(([k, v]) => (
          <div key={k}><dt>{k}</dt><dd>{v}</dd></div>
        ))}
      </dl>
      {children}
    </div>
  );
}

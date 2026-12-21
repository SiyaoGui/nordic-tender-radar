/** 「Jagtvej 1, 2200 København N」。邮编和城市之间用不换行的空格，手机上不会拆开。 */
export function formatAddress(c: { address: string | null; postcode: string | null; city: string | null }): string {
  const town = [c.postcode, c.city].filter(Boolean).join(' ').replaceAll(' ', '\u00a0');
  return [c.address, town].filter(Boolean).join(', ');
}

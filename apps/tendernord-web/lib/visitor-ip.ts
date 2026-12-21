/**
 * 访客的 IP，转给 Supabase 用来限次数。只信 Cloudflare 写的 CF-Connecting-IP，访客自己伪造不了；
 * X-Forwarded-For 能伪造，不用。IPv6 只取前 64 位：一个家庭或服务器通常分到一整段，逐个换地址不能算新访客。
 */
export function visitorIpHeader(headers: Pick<Headers, 'get'>): Record<string, string> {
  const ip = headers.get('cf-connecting-ip')?.trim();
  if (!ip) return {};
  if (!ip.includes(':')) return { 'Sb-Forwarded-For': ip };
  const [head = '', tail] = ip.split('::');
  const left = head ? head.split(':') : [];
  const right = tail ? tail.split(':') : [];
  const full = tail === undefined ? left : [...left, ...Array<string>(Math.max(0, 8 - left.length - right.length)).fill('0'), ...right];
  return { 'Sb-Forwarded-For': `${full.slice(0, 4).join(':')}::` };
}

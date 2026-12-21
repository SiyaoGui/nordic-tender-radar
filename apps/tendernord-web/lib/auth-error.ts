/** 限流、断网、对方服务器出错：过一会儿就好，不代表没登录。 */
export function isTransient(error: { status?: number | undefined; name?: string }): boolean {
  if (error.name === 'AuthSessionMissingError') return false;
  return error.name === 'AuthRetryableFetchError' || error.status === 429 || (error.status ?? 0) >= 500;
}

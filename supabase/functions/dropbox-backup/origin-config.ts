export function isValidOriginConfig(appOrigin: string, originId: string): boolean {
  if (!appOrigin || !originId || !/^[a-z0-9][a-z0-9._-]{2,63}$/.test(originId)) return false;
  try {
    const parsed = new URL(appOrigin);
    return parsed.protocol === "https:" &&
      parsed.origin === appOrigin &&
      parsed.pathname === "/" &&
      !parsed.search &&
      !parsed.hash &&
      !parsed.username &&
      !parsed.password;
  } catch {
    return false;
  }
}

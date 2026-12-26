import { isValidOriginConfig } from "./origin-config.ts";

export type DropboxRuntimeConfig = {
  supabaseUrl: string;
  serviceKey: string;
  anonKey: string;
  appKey: string;
  appSecret: string;
  redirectUri: string;
  encryptionKey: string;
  appOrigin: string;
  originId: string;
};

function isCanonicalHttpsUrl(value: string, requireOriginOnly: boolean): boolean {
  if (!value) return false;
  try {
    const url = new URL(value);
    if (url.protocol !== "https:" || url.username || url.password || url.search || url.hash) return false;
    if (requireOriginOnly) return url.origin === value && url.pathname === "/";
    return url.origin + url.pathname === value && url.pathname.length > 1;
  } catch {
    return false;
  }
}

export function isValidDropboxRuntimeConfig(config: DropboxRuntimeConfig): boolean {
  if (!config || Object.values(config).some(value => typeof value !== "string" || value.trim().length === 0)) return false;
  if (!isCanonicalHttpsUrl(config.supabaseUrl, true)) return false;
  if (!isCanonicalHttpsUrl(config.appOrigin, true) || !isValidOriginConfig(config.appOrigin, config.originId)) return false;
  if (!isCanonicalHttpsUrl(config.redirectUri, false)) return false;
  if (config.serviceKey === config.anonKey || config.appKey === config.appSecret) return false;
  try {
    const decoded = atob(config.encryptionKey);
    if (decoded.length !== 32 || btoa(decoded) !== config.encryptionKey) return false;
  } catch {
    return false;
  }
  return true;
}

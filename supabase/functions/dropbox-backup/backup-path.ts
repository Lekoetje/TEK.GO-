const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

/**
 * The service-role backup worker bypasses Storage RLS. Validate the firm
 * prefix itself before it reads any object, rather than trusting metadata.
 */
export function isFirmScopedStoragePath(firmId: string, storagePath: string): boolean {
  if (!UUID.test(firmId) || typeof storagePath !== "string") return false;
  if (!storagePath.startsWith(firmId + "/")) return false;
  const segments = storagePath.split("/");
  if (segments.length < 3 || segments.some(segment =>
    segment.length === 0 || segment === "." || segment === ".." ||
    segment.includes("\\") || segment.includes("\0")
  )) return false;
  return UUID.test(segments[1]);
}

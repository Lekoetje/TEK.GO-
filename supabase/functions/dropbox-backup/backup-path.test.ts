import { isFirmScopedStoragePath } from "./backup-path.ts";

const firmA = "11111111-1111-4111-8111-111111111111";
const firmB = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const caseId = "22222222-2222-4222-8222-222222222222";

function assert(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

Deno.test("accepts a document path scoped to the requested firm and case", () => {
  assert(isFirmScopedStoragePath(firmA, `${firmA}/${caseId}/33333333-3333-4333-8333-333333333333-file.pdf`), "valid firm path rejected");
});

Deno.test("rejects another firm's object path", () => {
  assert(!isFirmScopedStoragePath(firmA, `${firmB}/${caseId}/33333333-3333-4333-8333-333333333333-file.pdf`), "cross-firm path accepted");
});

Deno.test("rejects malformed, shallow and traversal paths", () => {
  for (const path of [
    "",
    `${firmA}/file.pdf`,
    `${firmA}//file.pdf`,
    `${firmA}/${caseId}/../${firmB}/secret.pdf`,
    `${firmA}/${caseId}/folder\\secret.pdf`,
    `${firmA}/not-a-case-id/file.pdf`,
  ]) {
    assert(!isFirmScopedStoragePath(firmA, path), `unsafe path accepted: ${path}`);
  }
  assert(!isFirmScopedStoragePath("not-a-uuid", `${firmA}/${caseId}/file.pdf`), "invalid firm ID accepted");
});

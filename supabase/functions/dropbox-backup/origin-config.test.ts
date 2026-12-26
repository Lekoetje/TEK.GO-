import { isValidOriginConfig } from "./origin-config.ts";

function assert(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

Deno.test("accepts the configured canonical HTTPS origin and stable ID", () => {
  assert(isValidOriginConfig("https://tek-go.example", "tekgo-primary"), "valid canonical origin rejected");
});

Deno.test("rejects missing origin configuration", () => {
  assert(!isValidOriginConfig("", "tekgo-primary"), "missing origin accepted");
  assert(!isValidOriginConfig("https://tek-go.example", ""), "missing origin ID accepted");
});

Deno.test("rejects non-HTTPS and non-canonical origins", () => {
  for (const origin of [
    "http://tek-go.example",
    "https://tek-go.example/",
    "https://tek-go.example/path",
    "https://tek-go.example?x=1",
    "https://tek-go.example#fragment",
    "https://user:pass@tek-go.example",
    "not a URL",
  ]) {
    assert(!isValidOriginConfig(origin, "tekgo-primary"), `invalid origin accepted: ${origin}`);
  }
});

Deno.test("rejects malformed stable origin IDs", () => {
  for (const id of ["UPPERCASE", "ab", "has spaces", "-starts-with-dash", "contains/slash"]) {
    assert(!isValidOriginConfig("https://tek-go.example", id), `invalid origin ID accepted: ${id}`);
  }
});

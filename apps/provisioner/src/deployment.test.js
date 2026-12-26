import assert from "node:assert/strict";
import test from "node:test";
import { deployCalendarFunction } from "./index.js";

const projectRef = "abcdefghijklmnopqrst";
const source = "import \"jsr:@supabase/functions-js/edge-runtime.d.ts\";\nDeno.serve(() => new Response(\"ok\"));";
const helper = "export const marker = \"utf8-source\";";

function release() {
  return {
    files: {
      "functions/send-calendar-reminders/index.ts": new TextEncoder().encode(source),
      "functions/send-calendar-reminders/helper.ts": new TextEncoder().encode(helper),
      "functions/send-calendar-reminders/index.test.ts": new TextEncoder().encode("test-only"),
      "functions/dropbox-backup/index.ts": new TextEncoder().encode("wrong-function"),
    },
  };
}

test("calendar deployment decodes ZIP bytes and preserves the selected JWT mode", async () => {
  for (const verifyJwt of [true, false]) {
    let captured;
    const api = {
      async deployFunction(...args) {
        captured = args;
      },
    };

    await deployCalendarFunction({}, projectRef, release(), verifyJwt, api);

    assert.equal(captured[1], projectRef);
    assert.equal(captured[2], "send-calendar-reminders");
    assert.deepEqual(captured[3], [
      { path: "index.ts", content: source },
      { path: "helper.ts", content: helper },
    ]);
    assert.deepEqual(captured[4], {
      entrypoint_path: "index.ts",
      verify_jwt: verifyJwt,
    });
  }
});

test("calendar deployment fails closed when the entrypoint is missing", async () => {
  await assert.rejects(
    deployCalendarFunction({}, projectRef, { files: {} }, true, {
      async deployFunction() {
        throw new Error("deployment must not be called");
      },
    }),
    /CALENDAR_FUNCTION_ENTRYPOINT_MISSING/,
  );
});

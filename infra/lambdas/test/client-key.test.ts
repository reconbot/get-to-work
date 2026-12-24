import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const template = readFileSync(new URL("../../mirror/client-key.js.tftpl", import.meta.url), "utf8");
const source = template.replace("${jsonencode(client_keys)}", JSON.stringify(["old", "new"]));
const handler = new Function(`${source}; return handler;`)() as (event: unknown) => { statusCode?: number };
const event = (key?: string) => ({ request: { headers: key === undefined ? {} : { "x-client-key": { value: key } } } });

test("every current key passes, so a rotation can overlap", () => {
  for (const key of ["old", "new"]) {
    const sent = event(key);
    assert.equal(handler(sent), sent.request);
  }
});

test("a missing, empty or wrong key is refused", () => {
  for (const key of [undefined, "", "ne", "wrong"]) assert.equal(handler(event(key)).statusCode, 403);
});

import assert from "node:assert/strict";
import { createServer, type Server } from "node:http";
import type { AddressInfo } from "node:net";
import { after, before, beforeEach, test } from "node:test";
import { mirrorRealtime, mirrorStatic, REALTIME_KEY, SCHEDULE_KEY, twice } from "../src/mirror.ts";
import type { StoredFile } from "../src/store.ts";

const realtime = Buffer.from([0x0a, 0x05, 0x0a, 0x03, 0x31, 0x2e, 0x30, 0xff, 0x00]);
const zip = Buffer.from([0x50, 0x4b, 0x03, 0x04, 0x00, 0xff, 0x80]);

let server: Server;
let url: string;
let answer: { status: number; body: Buffer };
let stored: StoredFile[];
const put = async (file: StoredFile) => void stored.push(file);

before(async () => {
  server = createServer((_, response) => response.writeHead(answer.status).end(answer.body));
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  url = `http://127.0.0.1:${(server.address() as AddressInfo).port}/`;
});
after(() => void server.close());
beforeEach(() => void (stored = []));

test("realtime is stored byte for byte with a short cache life", async () => {
  answer = { status: 200, body: realtime };
  await mirrorRealtime(url, put);
  assert.equal(stored.length, 1);
  assert.equal(stored[0]?.key, REALTIME_KEY);
  assert.deepEqual(Buffer.from(stored[0]?.body ?? []), realtime);
  assert.equal(stored[0]?.cacheControl, "public, max-age=15");
});

test("the schedule is stored byte for byte", async () => {
  answer = { status: 200, body: zip };
  await mirrorStatic(url, put);
  assert.deepEqual(stored.map((file) => file.key), [SCHEDULE_KEY]);
  assert.deepEqual(Buffer.from(stored[0]?.body ?? []), zip);
});

for (const [name, bad] of Object.entries({
  "an error status": { status: 503, body: realtime },
  "an error page with a 200": { status: 200, body: Buffer.from("<html>Down for maintenance</html>") },
  "an empty body": { status: 200, body: Buffer.alloc(0) },
})) {
  test(`${name} leaves the last good copy alone`, async () => {
    answer = bad;
    await assert.rejects(mirrorRealtime(url, put));
    await assert.rejects(mirrorStatic(url, put));
    assert.deepEqual(stored, []);
  });
}

test("the second copy starts 30 s after the first started", async () => {
  let clock = 0;
  const starts: number[] = [];
  const task = async () => { starts.push(clock); clock += 4_000; };
  await twice(task, 30_000, async (ms) => { clock += ms; }, () => clock);
  assert.deepEqual(starts, [0, 30_000]);
});

test("one failed copy is tolerated, two are an error", async (t) => {
  t.mock.method(console, "warn", () => {});
  let calls = 0;
  await twice(async () => { if (calls++ === 0) throw new Error("blip"); }, 0, async () => {});
  assert.equal(calls, 2);
  await assert.rejects(twice(async () => { throw new Error("down"); }, 0, async () => {}), /Both copies failed/);
});

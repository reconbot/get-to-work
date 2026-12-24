import { download, isRealtime, isZip } from "./feed.ts";
import type { Put } from "./store.ts";

// The contract with Feeds.mirror in Packages/CommuteCore. Clients revalidate by ETag, which S3 sets.
export const REALTIME_KEY = "realtime/mnr.pb";
export const SCHEDULE_KEY = "static/gtfsmnr.zip";

export async function mirrorRealtime(url: string, put: Put): Promise<void> {
  const body = await download(url, isRealtime);
  await put({
    key: REALTIME_KEY,
    body,
    contentType: "application/x-protobuf",
    cacheControl: "public, max-age=15",
  });
}

export async function mirrorStatic(url: string, put: Put): Promise<void> {
  const body = await download(url, isZip);
  await put({
    key: SCHEDULE_KEY,
    body,
    contentType: "application/zip",
    cacheControl: "public, max-age=300",
  });
}

/** Runs `task` at 0 s and again `gapMs` after the first start, as schedules fire at most once a minute. */
export async function twice(
  task: () => Promise<void>,
  gapMs: number,
  sleep: (ms: number) => Promise<unknown>,
  now: () => number = Date.now,
): Promise<void> {
  const started = now();
  const first = await Promise.allSettled([task()]);
  await sleep(Math.max(0, gapMs - (now() - started)));
  const results = [...first, ...(await Promise.allSettled([task()]))];
  // One failure costs 30 s of freshness; only a minute with no copy at all is an error.
  for (const result of results) if (result.status === "rejected") console.warn(result.reason);
  if (results.every((result) => result.status === "rejected")) throw new Error("Both copies failed");
}

import { setTimeout as sleep } from "node:timers/promises";
import { mirrorRealtime, twice } from "./mirror.ts";
import { requireEnv, s3Put } from "./store.ts";

const url = requireEnv("FEED_URL");
const put = s3Put(requireEnv("BUCKET"));

export const handler = (): Promise<void> => twice(() => mirrorRealtime(url, put), 30_000, sleep);

import { mirrorStatic } from "./mirror.ts";
import { requireEnv, s3Put } from "./store.ts";

const url = requireEnv("FEED_URL");
const put = s3Put(requireEnv("BUCKET"));

export const handler = (): Promise<void> => mirrorStatic(url, put);

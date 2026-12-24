// One self-contained index.mjs per Lambda in dist/<name>/, which infra/mirror zips.
import { rm } from "node:fs/promises";
import { build } from "esbuild";

await rm("dist", { recursive: true, force: true });
await Promise.all(
  ["realtime", "static"].map((name) =>
    build({
      entryPoints: [`src/${name}.ts`],
      outfile: `dist/${name}/index.mjs`,
      bundle: true,
      minify: true,
      platform: "node",
      target: "node24",
      format: "esm",
      // The AWS SDK has CommonJS dependencies that call require().
      banner: { js: 'import { createRequire } from "node:module"; const require = createRequire(import.meta.url);' },
    }),
  ),
);

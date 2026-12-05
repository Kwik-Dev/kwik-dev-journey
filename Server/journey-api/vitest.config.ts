import { defineWorkersConfig } from "@cloudflare/vitest-pool-workers/config";

// The Worker is tested against a real Miniflare R2 binding, not a mock: `env.BUCKET.put` in a test
// is the same object store `wrangler dev --local` uses, so a passing suite means the routes work.
export default defineWorkersConfig({
  test: {
    poolOptions: {
      workers: {
        wrangler: { configPath: "./wrangler.toml" },
        // the pool's R2 isolated-storage stack pops a stale .sqlite-shm on teardown and fails the
        // run (known issue with this pool/wrangler pair). Every test seeds what it needs in
        // beforeAll, so sharing one storage stack is honest here.
        isolatedStorage: false,
        miniflare: {
          // a throwaway key: the point is that a forged or missing token is refused
          bindings: { SIGNING_SECRET: "test-only-secret-not-a-real-key" },
        },
      },
    },
  },
});

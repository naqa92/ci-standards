import { defineConfig } from "cf/config";

export default defineConfig({
  worker: {
    name: "worker-fixture",
    compatibilityDate: "2026-08-01",
    entrypoint: "worker.js",
  },
});

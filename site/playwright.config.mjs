import { defineConfig, devices } from "@playwright/test";

const port = Number(process.env.PORT ?? 7560);
const browsers = { chromium: "Desktop Chrome", firefox: "Desktop Firefox", webkit: "Desktop Safari" };
const sizes = { desktop: { width: 1440, height: 900 }, phone: { width: 375, height: 812 } };

export default defineConfig({
  testDir: "test",
  testMatch: "*.spec.mjs",
  outputDir: "node_modules/.cache/test-results",
  timeout: 240_000,
  expect: { timeout: 60_000 },
  workers: 2,
  forbidOnly: true,
  reporter: [["list"]],
  use: { baseURL: `http://127.0.0.1:${port}`, trace: "retain-on-failure" },
  projects: Object.entries(browsers).flatMap(([name, device]) =>
    Object.entries(sizes).map(([size, viewport]) => ({ name: `${name}-${size}`, use: { ...devices[device], viewport, hasTouch: size === "phone" } })),
  ),
  webServer: { command: `node test/serve.mjs ${port}`, url: `http://127.0.0.1:${port}/`, reuseExistingServer: false },
});

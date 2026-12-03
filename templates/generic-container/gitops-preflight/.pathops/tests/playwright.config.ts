// Playwright configuration of this environment's acceptance tests (PathOps
// Decision 0072). Bounded timeouts and no retries: a failed assertion fails
// the Validation; a retry would hide it.
import { defineConfig, devices } from '@playwright/test';

export default defineConfig({
  testDir: '.',
  timeout: 30_000,
  expect: { timeout: 10_000 },
  retries: 0,
  workers: 1,
  reporter: [['list']],
  use: { navigationTimeout: 20_000 },
  projects: [{ name: 'chromium', use: { ...devices['Desktop Chrome'] } }],
});

# .pathops/tests

The Preflight acceptance tests of this Application (PathOps Decision 0072):
its functional contract, run against the deployed environment through its
public HTTPS address after every Preflight reconciliation. Source unit tests
live in the source repository; these test what users see.

```text
acceptance.spec.ts     the tests (Playwright, headless Chromium)
playwright.config.ts   bounded timeouts, no retries
package.json           @playwright/test, the exact version of the image the Task uses
package-lock.json      the exact dependency tree (npm ci)
```

How they run: `.pathops/tekton/pipelines/validate-preflight.yaml` (Task
`.pathops/tekton/tasks/acceptance-tests.yaml`) checks out this repository at
the commit Flux reconciled and runs `npm ci --ignore-scripts` and
`npx playwright test` in the official Playwright image. The Validation is the
PipelineRun's result: it passes when every Task succeeds. PathOps does not
read or count test results; a test that fails, a dependency that cannot be
installed or a Task that cannot be resolved all fail it.

Locally (Node and the browsers installed):

```sh
cd .pathops/tests && npm ci && npx playwright test
```

Changing the contract is a commit: edit the tests, add files, add Tasks to
the Pipeline (a curl check, an API test suite) or replace Playwright with
anything else. Keep `package.json`'s `@playwright/test` version equal to the
Task's image version (`mcr.microsoft.com/playwright:v<version>-noble`).

Limitations, for now: dependencies are downloaded on every Validation (no
cache); Chromium runs without its own sandbox (the Pod, restricted and
non-root, is the isolation); the Pod's outbound network is not restricted.

Goal

- Remove Replit-specific integrations and make the repo portable.
- Convert the repo to an npm workspace (client + server) so front-end and back-end deps don't block each other.

Summary of changes performed so far

- Removed Replit Vite plugins and the dev-banner script in `client/index.html`.
- Replaced Replit CI deploy step in `.github/workflows/deploy.yml` with a generic placeholder and renamed the workflow.
- Replaced Replit-specific UI text and endpoints (signin) with a generic SSO flow.
- Created `server/package.json`, installed server-local dependencies, and added a minimal `server/replitAuth.ts` shim (development placeholder).
- Updated Storybook docs and shared schema comments to remove Replit references.

Why convert to workspaces?

- Right now the root `package.json` mixes client and server dependencies. Installing at root attempts to satisfy all peer dependencies together, which produced an ERESOLVE conflict (React 19 vs libraries that expect React ≤18).
- Workspaces allow each package (client, server) to declare its own deps. This allows the server to install server-only tools (tsx, express, drizzle) without client peer dependency conflicts.

Plan to convert to npm workspaces (high level)

1. Add `workspaces` to root `package.json` and mark it `private: true`.
2. Create `client/package.json` with client-specific dependencies and scripts (dev/build/test). Convert `react` and `react-dom` to a version compatible with client libraries.
3. Keep `server/package.json` as-is (we created it) with server runtime deps (express, drizzle, tsx, etc.).
4. Run `npm install` at the repo root to install both workspaces.
5. Start the server via `npm --workspace=server run dev` or `npm run server:dev` from root.

Key decision: React version vs react-day-picker

- Your repo currently uses `react@19.1.0` and `react-day-picker@8.10.1`. `react-day-picker@8` has a peer dependency range `^16.8.0 || ^17.0.0 || ^18.0.0`, so it refuses to install against React 19. Options:
  - Downgrade React to `^18.2.0` in the client workspace (fastest; most compatible with existing packages).
  - Upgrade or replace `react-day-picker` with a date-picker that supports React 19 (requires investigation and code changes in components that use it).
  - Use package overrides/resolutions (not preferred — hides compatibility issues).

Recommended path (safe, low-change):

- Downgrade client `react` + `react-dom` to `^18.2.0` in the client workspace and run a workspace install. This should resolve the `ERESOLVE` issue without using `--legacy-peer-deps`.

Checklist before I run workspace conversion

- [ ] Confirm that downgrading React in `client` to `^18.2.0` is acceptable (or say you prefer to replace `react-day-picker` instead).
- [ ] Confirm I should proceed to create `client/package.json`, update root `package.json` for workspaces, run `npm install` at root, and start the server.

What I'll do when you confirm

- Create `client/package.json` (move client deps/devDeps), update root `package.json` to be a workspace root and add workspace scripts (server:dev, client:dev).
- Run `npm install` at the repo root (no npm flags).
- Start the server (`npm run server:dev`) and report success or any remaining missing packages.

Notes and safety

- I won't use `--legacy-peer-deps` or force installs.
- If React downgrade causes code issues, I'll stop and report where to update code (small component fixes are possible). We'll test the client build and run storybook/test as appropriate.

Next step requested

Please confirm one of these options:

A) Downgrade client React to `^18.2.0` and proceed with workspaces conversion.
B) Keep React 19; instead I should replace `react-day-picker` with a React-19-compatible datepicker (I will research candidate versions/libs and update code accordingly).

Reply with `A` or `B` (or ask a variation) and I will proceed.

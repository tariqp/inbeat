# Contributing

`apps/server` and `apps/site` are one [Nx](https://nx.dev) workspace. You need Node 24.

```bash
npm install
npm run dev     # server on http://localhost:3000, website on http://localhost:3001
npm run check   # types, tests and build of both; unchanged parts come from the cache
```

For one project or task, name it: `npx nx dev inbeat-server`.

## Server

`npx nx test:load inbeat-server` measures speed with 10,000 users, in about half a minute.

All SQL is in `apps/server/src/store.ts` and `apps/server/src/schema.ts`, and has to work on both SQLite and Postgres. The tests use SQLite; run them on Postgres too when you touch either file:

```bash
docker run -d --rm --name inbeat-pg -e POSTGRES_PASSWORD=test -p 127.0.0.1:55432:5432 postgres:17-alpine
TEST_DATABASE_URL=postgres://postgres:test@127.0.0.1:55432/postgres npx nx test inbeat-server
docker stop inbeat-pg
```

## iPhone app

Needs Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The project file is generated, so do not commit it.

```bash
cd apps/ios
xcodegen generate
open Inbeat.xcodeproj
```

To skip signing in while developing, run `npx nx dev:token inbeat-server`, and set `INBEAT_SERVER=http://localhost:3000` and `INBEAT_TOKEN=<the token>` as environment variables in the Xcode scheme. This only works in debug builds.

With a free Apple account, `apps/ios/phone.sh <team ID> <bundle ID>` puts the app on your iPhone, signed in to the server on your Mac. It leaves out Sign in with Apple, which free accounts lack, and has to be repeated every 7 days.

With a paid account, set your team and your own bundle ID in Xcode, and give the server the same one as `APPLE_APP_ID`.

## Website

A Next.js page in `apps/site/app`. `npx nx build inbeat-site` writes plain files to `apps/site/out`, for any static host.

## Commits and releases

Commits, or the title of a squashed pull request, follow [Conventional Commits](https://www.conventionalcommits.org): `feat(ios): …`, `fix(server): …`, `docs: …`, `ci: …`.

They decide the version. On `main`, a pipeline keeps a release pull request open with the next version and its changelog. Merging it creates the tag and the GitHub release, and publishes the server image to `ghcr.io/tariqp/inbeat`. There is one version for the whole repository.

## Rules

- Keep it light: ask before adding a dependency.
- Every control and every value on screen gets a test id: `data-testid` on the web, `accessibilityIdentifier` in the app.
- A change to the workout format touches both `apps/server/src/plan.ts` and `apps/ios/Inbeat/Watch.swift`.

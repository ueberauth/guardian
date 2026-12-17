# Contributing to Guardian

## Pull Requests Welcome

1. fork guardian
2. create a topic branch
3. make logically-grouped commits with clear commit messages
4. push commits to your fork
5. open a pull request against `ueberauth/guardian` `main`
6. title the pull request using [Conventional Commits](https://www.conventionalcommits.org/)
   (for example `fix: reject expired refresh tokens` or `feat(plug): add a cookie option`).
   Pull requests are squash merged, so the title becomes the commit message on `main`.

   When a change only touches one extension, scope it to that package, e.g. `fix(guardian_db): ...`.

Do not bump the version in `mix.exs` or edit `CHANGELOG.md`. [Release Please](https://github.com/googleapis/release-please)
opens a release pull request per package that updates both from the commit history, and merging it publishes that
release to Hex.

## Repository Layout

This repository holds `guardian` itself (at the root) and the extensions maintained by the Ueberauth team
(under `extensions/`). Each extension is its own Mix project and Hex package, versioned and released independently.

Extensions depend on `guardian` from this checkout (`path: "../.."`), so their tests always run against the core
library on `main`. To work on an extension:

```sh
cd extensions/guardian_db
mix deps.get
mix test
```

`guardian_db`'s tests need PostgreSQL on `localhost` with the `postgres`/`postgres` user.

Release Please assigns a commit to a package by the files it changes, so keep changes to core and to an extension in
separate pull requests where you can.

## Security Issues

Please report security issues privately through
[GitHub security advisories](https://github.com/ueberauth/guardian/security/advisories/new), not in public issues.

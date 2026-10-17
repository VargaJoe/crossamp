# CrossAmp Netlify setup and manual build

Existing project: [crossamp](https://app.netlify.com/projects/crossamp), site ID
`1bc14414-c7ab-4c80-8cbb-32d66f677151`, team `vargajoe`. Use this project;
do not create another one. The intended Git repository is `VargaJoe/crossamp`,
branch `develop`. The repository remains private.

## Repository configuration

The root [netlify.toml](../netlify.toml) defines:

| Setting | Value |
|---|---|
| Base directory | Repository root |
| Build command | `node website/build.mjs --site-only` |
| Publish directory | `website/dist-netlify` |
| Node.js | `22` |
| Custom ignore command | `exit 0` |
| Initial response policy | `noindex, nofollow` and the local preview's security headers |

The site-only build copies only the existing HTML/CSS/JS and approved brand/media
allowlists. It never reads `website/public/release-manifest.json` or downloads,
even if local staging exists. It creates a separate ignored `dist-netlify/`
directory with no manifest or downloadable app/source/notice files; download
controls stay disabled. It preserves `website/dist/`, public staging, frozen
native packages and the archived website ZIP. The ordinary local release build
keeps its existing checksum and source rules. `.netlify/` is ignored as well.

The Node script needs no dependency installation, functions, database, billing
upgrade or native Flutter/Rust build. The site preview is not an app release;
the [source/legal/device publication gates](../docs/release-readiness.md) remain.

## Prevent automatic work before linking

Set **Project configuration → Developer settings → Continuous deployment →
Build settings → Build status: Stopped builds**, and read it back. Configure
Deploy Previews off and branch deploys off. Do not add build hooks. Stopping
auto publishing alone still allows builds and does not satisfy this requirement.

**Repository linking/relinking can activate builds.** Do not complete a linking
wizard that promises an initial deploy. Use a supported, authenticated flow that
can keep builds stopped through the link operation; otherwise leave linking
pending. Read back the repository, branch, build settings and Stopped status,
and check that no queued/running/published deploy was introduced.

The committed `ignore = "exit 0"` is an additional Git-build guard. It is not
the site-level stop switch: the ignore command is evaluated after the build
system starts processing a change, and build hooks bypass it.

## Controlled manual trial

From the canonical repository root:

```powershell
node website/build.mjs --site-only
node website/verify.mjs --site-only
node website/preview.mjs 4174 --site-only
```

Open `http://127.0.0.1:4174/`, select HU/EN, inspect home/legal/privacy/concepts
and confirm all downloads remain disabled. `/release-manifest.json` and
`/downloads/` must return 404. Stop the preview with Ctrl+C.

This is a **local Node build and preview**, not a Netlify cloud build. With site
builds stopped, Netlify rejects cloud/UI/build-hook triggers. A later manual
CLI/API upload of this reviewed output can produce a separate draft deploy
while builds stay stopped; that requires authenticated deploy access and its
own recorded URL/file checks. A Git-backed cloud build needs controlled temporary
activation and must return to Stopped afterwards. Do not silently enable builds,
create hooks or publish production to obtain a trial.

## Current verified scope

- The existing empty project and the merged GitHub PR13/develop base were read
  back before preparation. No published deploy ID was returned.
- Local site-only build and regression checks are recorded with the PR handoff.
- The Netlify connector currently exposes project inspection and limited updates,
  but no repository/build-settings mutation or build-trigger operation. The web
  dashboard required its own login. Remote Git linking, Stopped status and a
  Netlify cloud trial remain **unverified/pending** until that access is available.
- Neither repository visibility nor DNS/custom domains is part of this setup.

Official behavior checked on 2026-10-17:
[stop/activate builds](https://docs.netlify.com/build/configure-builds/stop-or-activate-builds/),
[ignore builds](https://docs.netlify.com/build/configure-builds/ignore-builds/),
[Node build dependencies](https://docs.netlify.com/build/configure-builds/manage-dependencies/).

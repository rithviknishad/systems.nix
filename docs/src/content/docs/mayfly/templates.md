---
title: "Templates and profiles"
description: "Fixture logins: admin / admin, and care-doctor, care-nurse, care-staff, care-admin, care-fac-admin, care-volunteer with Ohcn@123. They're public test credentials for synthetic data."
sidebar:
  order: 2
---

| Template | Profile | What you get |
|---|---|---|
| `care` | `playwright` (default) | SPA + API on one origin, fixtures, care_fe's Playwright CI settings (DEBUG on, no login rate limit, 60-min access tokens), CORS open to localhost |
| `care` | `playwright-backend` | API only, same settings; for a care_fe checkout's own Playwright suite (`REACT_CARE_API_URL=<instance>`) |
| `care` | `demo` | SPA + API + fixtures, production-like settings |
| `care` | `empty` | SPA + API on a migrated database, no fixtures, no users |
| `care` | `passkeys` | SPA + API + fixtures with passkey (WebAuthn) sign-in: the `passkeys` [image variant](#image-variants-care-with-plugs), production-like settings |
| `hello` | `default` | one whoami container; the smoke test |

Fixture logins: `admin` / `admin`, and `care-doctor`, `care-nurse`,
`care-staff`, `care-admin`, `care-fac-admin`, `care-volunteer` with
`Ohcn@123`. They're public test credentials for synthetic data.

Images: the backend is `ghcr.io/ohcnetwork/care:latest`, pinned to a digest
at create. The SPA is `ghcr.io/rithviknishad/mayfly-care-fe:<ref>`, built by
the mayfly repo's `care-fe image` workflow (daily for `develop`, on demand for
any ref). care_fe reads its API URL at container start, so one image serves
every instance. Both packages are public, so the cluster pulls them without
a secret.

## Image variants: CARE with plugs

care installs plugs only at build time, and care_fe registers overridable
components (the ones a plug's MFE can replace) at build time too. So a
profile that needs a plug names an **image variant** instead of the stock
images. The mayfly repo's `images/variants.yaml` lists them, and its
`image variants` workflow builds each one daily and whenever that file
changes:

| Image | What's in it |
|---|---|
| `ghcr.io/rithviknishad/mayfly-care:variant-<name>` | care at a ref, with the variant's backend plugs pip-installed through `ADDITIONAL_PLUGS`, which is also set in the runtime image (upstream sets it only in the builder stage, so the plugs would be installed but not enabled) |
| `ghcr.io/rithviknishad/mayfly-care-fe:variant-<name>` | care_fe at a ref, built with the variant's `REACT_MFE_REGISTERED_COMPONENTS`, plus each MFE plug built for `/plugs/<name>/` and served by the SPA's own nginx |

Every ref is resolved to a commit SHA and stamped on the image (label
`dev.rithviknishad.mayfly.sources`). When nothing moved, the build is
skipped: a rebuilt image has a new digest, and a new backend digest means a
new golden database, so the next instance would migrate and seed from
scratch for nothing.

The profile sets `images:` (used when the caller names no image for that
slot) and, for MFEs, `MAYFLY_PLUG_CONFIGS` in its backend env: a JSON list of
`plug_config` rows that the `migrate` step writes, so they're part of the
golden and survive `reset`. Their URLs are relative
(`/plugs/<name>/assets/remoteEntry.js`), because a golden serves instances on
other hosts. Serving the MFE from the instance's origin means no extra pod
and no cross-origin loading, and keeps both halves of a plug built from the
same day's heads.

### passkeys

| | |
|---|---|
| Backend | care `develop` + [care_passkeys](https://github.com/jesbinjoseph/care_passkeys) `main` |
| Frontend | care_fe `develop` built with `Login` registered + [care_passkeys_fe](https://github.com/jesbinjoseph/care_passkeys_fe) `main` at `/plugs/care_passkeys_fe` |
| Env | `PASSKEY_RP_ID={{host}}`, `PASSKEY_ALLOWED_ORIGINS={{origin}}`: care_passkeys' system checks fail `migrate` without them |

WebAuthn binds every passkey to the instance's hostname, so passkeys
registered on one instance don't work on another and go when it expires.
Before Mayfly this ran as a hand-built namespace, `k8s/care-passkey`
(Dec 2026).

To add a variant: add it to `images/variants.yaml`, add a profile that
names its images (and `MAYFLY_PLUG_CONFIGS` for MFEs), and push. The
variant workflow publishes the images. A new `mayfly-care` package on ghcr
starts private, so make it public once, or the cluster can't pull it.

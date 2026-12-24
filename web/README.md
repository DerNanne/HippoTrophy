# HippoTrophy Web

The big-screen companion of [HippoTrophy](../README.md),
self-hosted: one container that keeps the iPhone app's backups over WebDAV
and shows them in the browser. Nothing goes anywhere but your own server.

It shows what the iPhone app uploads: the workouts with every set, the
activity of every year, each exercise's progress — with the catalog's
pictograms and the photos of the user's own, narrowed as in the app by
search, category, muscle and own —, and under Statistics the muscles
trained on a heat map, each muscle group with its sets week by week and
the workouts that trained it. Templates are kept here too — added, changed,
deleted, restored and put in order, or planned for a day —, workouts logged afterwards, corrected or
deleted, the user's own exercises made, changed, deleted or merged into
another — what was logged with one moves over, field by field —, and gyms
and machines kept in order. The web app never writes the backup itself; each save is a
small file in `HippoTrophy/inbox/`, and the iPhone app takes it the next time
it opens. A change the iPhone cannot apply, because the same thing was changed
there meanwhile, comes back to the web app to be applied anyway or dropped.

Export makes a backup file the way the app's Backup → Export does — the
parts you pick, with photos as a ZIP, without them as JSON — from the backup
the iPhone uploaded last. The app's daily copies on the server are there to
download too.

Import takes a backup file (formats 26 to 31) and compares it with what the iPhone
will have: what is new — workouts, templates, own exercises, gyms and
machines — goes to the inbox as one change, which the iPhone applies whole,
with Undo. What is there already stays as it is there; photos and what was measured stay out.

## Run it

In this folder:

```
cp .env.example .env      # set a user and a password
docker compose up -d --build
```

The image is built from the root of the repository, because the web app
takes the body outlines, the test data and the pictograms from the iPhone
app beside it; `compose.yaml` says so, and by hand it is
`docker build -f web/Dockerfile .` from the root.

That serves plain HTTP on `127.0.0.1:8080`, for a reverse proxy of your own
in front. Without one, the `caddy` profile adds HTTPS:

```
docker compose --profile caddy up -d --build
```

With `HIPPOTROPHY_TLS=internal`, Caddy signs the certificate with its own
certificate authority. For the iPhone to trust it, copy the root certificate
out and install it there as a profile (then turn it on under Settings →
General → About → Certificate Trust Settings):

```
docker compose cp caddy:/data/caddy/pki/authorities/local/root.crt .
```

With an email address in `HIPPOTROPHY_TLS` and a public name in
`HIPPOTROPHY_DOMAIN`, the certificate comes from Let's Encrypt instead.

## Connect the iPhone app

Settings → Sync, address `https://<your host>/dav/<user>/`, with the user
and password from `.env`. The app keeps its backup in
`/dav/<user>/HippoTrophy/`.

## What is where

- `server/httpd.conf` — Apache: the web app under `/`, WebDAV under
  `/dav/`, one login for both. Each user only reaches `/dav/<user>/`.
- `server/entrypoint.sh` — writes the login from `.env` at every start.
- `server/src` — the server the apps will sync with, in the making: sign-in,
  and each account's document, photos and daily copies under `/api`. The image
  above does not run it yet; see `server/README.md`. Served by it, the web app
  asks for the sign-in on the page, shows what the devices share, and changes
  that directly instead of through the inbox (`client/src/lib/writing.ts`).
  An import adds to the document at once, photos included
  (`client/src/lib/bringing.ts`); an export is made from what the page shows,
  or from one of the days the server keeps a copy of. It finds out by
  itself which of the two servers it is on (`client/src/lib/page.svelte.ts`).
- `caddy/Caddyfile` — the optional HTTPS in front.
- `client/` — the web app: Svelte 5, Vite and TypeScript, built into the image.
  `client/src/lib` reads the backup and counts like the app does, and foresees
  what the app makes of the inbox (`inbox.ts`, the app's `InboxPlanner`);
  `client/test` checks that against the app's own numbers for the same backup.
- The data lives in the volume `hippotrophy-web_data`; backing it up is yours
  to do.

## Work on the web app

With the container running (`docker compose up -d`), `npm run dev` in
`client/` serves the page from Vite and passes `/dav` and `/whoami` on to the
container, signed in with the login from `.env`. For the sync server instead,
run it (`server/README.md`) and say where it is:
`WEB_DEV_TARGET=http://127.0.0.1:8080 npm run dev`. `npm test` runs the tests,
`npm run check` the type check. Some tests start the sync server from its
sources, on a port of its own; they need nothing installed there.

The iPhone app writes `export/` at the root of the repository — its body
outlines, a backup, and what it counts from that backup. The web app reads
those files where they are, and the pictograms from the app's asset catalog:
there is no copy here, and a change of the app's that the web app does not
follow fails `npm test` in the same branch. One file goes the other way:
`web-edited-document.json` is what the web app makes of a document, for the
app's tests to read; `export/README.md` says how to write it anew.

## License

AGPL-3.0-only, like the app. See `LICENSE` at the root of the repository.

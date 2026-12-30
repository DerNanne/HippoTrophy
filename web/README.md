# HippoTrophy Web

The big-screen companion of [HippoTrophy](../README.md), self-hosted: one
container that keeps the same data on all your devices and shows it in the
browser. Nothing goes anywhere but your own server.

It shows the workouts with every set, the activity of every year, each
exercise's progress — with the catalog's pictograms and the photos of the
user's own, narrowed as in the app by search, category, muscle and own —, and
under Statistics the muscles trained on a heat map, each muscle group with its
sets week by week and the workouts that trained it.

What you can change on the iPhone you can change here: templates are added,
changed, deleted, restored and put in order, or planned for a day; workouts
logged afterwards, corrected or deleted; the user's own exercises made,
changed, deleted or merged into another — what was logged with one moves over,
field by field —, and gyms and machines kept in order. A save is on the server
at once, and an iPhone has it the next time it syncs. If a device changed the
same thing meanwhile, the page asks which of the two stands. How an exercise
logs its sets changes on the iPhone once something is logged with it, and so
do the photos.

Export makes a backup file the way the app's Backup → Export does — the parts
you pick, with photos as a ZIP, without them as JSON — from how everything is
now, or how it was on one of the last 14 days with changes.

Import takes a backup file (formats 26 to 31) and adds what is not there yet:
workouts, templates, own exercises, gyms and machines, photos and
measurements. What is there already stays as it is, but for an exercise of
your own that gains the fields it lacks. A workout goes under a catalog
exercise only where every value has a field there; where that is not certain,
the page asks first.

Both are behind the gear at the top right, with the weight unit, Sign Out,
whether templates and workouts show the exercises' pictures, and whether a
workout has its exercises side by side.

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

Settings → Server, address `https://<your host>`, with the user and password
from `.env`. The first iPhone brings its data along; one that connects later
asks which of the two stands if both have some. It has to be HTTPS, with a
certificate the iPhone trusts.

The user in `.env` is the first one, made when the server starts and there is
none. More of them, each with data of their own, and new passwords:

```
docker compose exec web hippotrophy user add sam
docker compose exec web hippotrophy user password alex
```

The container before this one kept the iPhone's backups over WebDAV and left
changes in an inbox. This one does not read its volume and does not start on
it: give it a new one, and connect the iPhone. Backups over WebDAV still go to
any WebDAV server, under Settings → WebDAV Backup.

## What is where

- `server/` — the server: sign-in, and each account's document, photos and
  daily copies under `/api`; see `server/README.md`.
- `caddy/Caddyfile` — the optional HTTPS in front.
- `client/` — the web app: Svelte 5, Vite and TypeScript, built into the image.
  `client/src/lib` reads the document and counts like the app does
  (`backupView.ts`, `stats.ts`), brings a change into it (`applying.ts`), an
  import (`bringing.ts`) and what other devices wrote meanwhile (`merge.ts`);
  `client/test` checks that against the app's own numbers for the same data.
- The data lives in the volume `hippotrophy-web_data`; backing it up is yours
  to do.

## Work on the web app

With the container running (`docker compose up -d`) or the server run from its
sources (`server/README.md`), `npm run dev` in `client/` serves the page from
Vite and passes `/api` on to `http://127.0.0.1:8080`, or to where
`WEB_DEV_TARGET` says. Over plain HTTP the sign-in is only kept with
`HIPPOTROPHY_INSECURE_COOKIE=1` set for the server. `npm test` runs the tests,
`npm run check` the type check. Some tests start the server from its sources,
on a port of its own; they need nothing installed there.

The iPhone app writes `export/` at the root of the repository — its body
outlines, a backup, and what it counts from that backup. The web app reads
those files where they are, and the pictograms from the app's asset catalog:
there is no copy here, and a change of the app's that the web app does not
follow fails `npm test` in the same branch. One file goes the other way:
`web-edited-document.json` is what the web app makes of a document, for the
app's tests to read; `export/README.md` says how to write it anew.

## License

AGPL-3.0-only, like the app. See `LICENSE` at the root of the repository.

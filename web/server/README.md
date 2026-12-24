# The sync server

The server the apps will sync with: one Node process that serves the web app
and keeps, under `/api`, what an account's devices share — its document, its
photos and a copy for each of the last 14 days with changes.

**Nothing released talks to it yet.** The iPhone app uploads its backup over
WebDAV and the web app reads that backup; Apache serves both
(`httpd.conf`, `entrypoint.sh`, the last stage of `../Dockerfile`). This
server takes Apache's place once the apps sync with it. Served by it, the web
app already does all it does through the inbox today: it signs in here, reads
the document and writes it, imports and exports backups, and shows the days
kept here.

It keeps the document without reading it. It knows accounts and sessions,
which dataset a write is for, which revision it builds on, that its format is
not older than the one kept, how large it may be and whether its photos are
here. What the document says is the apps' to read, so a server that is behind
an app update goes on serving the phones.

## Run it

Node 24 or later, no dependencies but the tools to check and test it.

```
npm install
npm test
npm run check
```

`npm test` starts the server on a free port, with a data folder in the
temporary directory for each test. No container is involved.

```
HIPPOTROPHY_USER=alex HIPPOTROPHY_PASSWORD=change-me HIPPOTROPHY_INSECURE_COOKIE=1 npm run dev
```

serves `http://127.0.0.1:8080` from the sources and keeps its data in
`data/` here. As the image it will be, from the root of the repository:

```
docker build -f web/Dockerfile --target sync -t hippotrophy-sync .
docker run --rm -p 127.0.0.1:8081:8080 -v hippotrophy-sync-data:/data \
  -e HIPPOTROPHY_USER=alex -e HIPPOTROPHY_PASSWORD=change-me hippotrophy-sync
```

## Users

There is no signing up. With no user yet and `HIPPOTROPHY_USER` and
`HIPPOTROPHY_PASSWORD` set, the server makes that one at its first start —
and leaves it alone ever after: a password changed in `.env` changes nothing.
Everything else is the `hippotrophy` command inside the container, beside the
running server:

```
hippotrophy user add <name>        asks for the password
hippotrophy user password <name>   a new password; signs out the user's devices and browsers
hippotrophy user list
```

A name holds letters, digits, dot, dash and underscore and is the same name
however its capitals are typed. Passwords are kept as scrypt hashes, each with
its own salt.

## What it answers

`GET /api/version` and `POST /api/session` need no session; everything else
under `/api` does, and whose data it is comes from the session alone. Every
answer under `/api` says `Cache-Control: no-store`; a refusal is JSON with a
word for the reason, `{"error":"format_too_old", …}`.

| Request | What for | Answers |
|---|---|---|
| `GET /api/version` | What runs here: version, commit, the sync formats the built web app reads, the limits, the time | `200` |
| `POST /api/session` | Signs in with `{"user","password"}` as JSON. A browser gets a cookie; with `"bearer":true` the answer holds a token instead, to send as `Authorization: Bearer …` | `200`, `401 wrong_login`, `429 too_many_attempts` with `Retry-After`, `415` for anything but JSON, `503 busy` with `Retry-After` |
| `GET /api/session` | Who is signed in | `200`, `401` |
| `DELETE /api/session` | Signs this session out | `204` |
| `HEAD`, `GET /api/data` | The document, as the gzipped bytes it was written as. With `If-None-Match`, whether there is anything new | `200` with `ETag`, `X-Dataset-Id`, `X-Sync-Format`; `304`; `204` with `X-Dataset-Id` while there is no document |
| `PUT /api/data` | Writes the document. The body is one line of JSON, `{"photos":["<sha256>",…]}`, a line break, then the gzipped document. With `If-Match: "<tag>"` — the first time `If-None-Match: *` —, `X-Dataset-Id` and `X-Sync-Format` | `200`, the first time `201`, with the new `ETag`. `409 dataset_changed`, `409 format_too_old`, `412 precondition_failed` with the current `ETag`, `422 photos_missing` with the hashes, `413`, `428` without a condition, `503 busy` with `Retry-After` |
| `GET /api/photos` | The hashes of the photos here | `200` |
| `HEAD`, `GET`, `PUT /api/photos/<sha256>` | One photo, named by the SHA-256 of its bytes in 64 small hex digits | `200`; `201` taken, `204` was here already; `404`; `422 hash_mismatch`; `413`; `503 busy` with `Retry-After`. Nothing is written over, and there is no `DELETE` |
| `GET /api/history` | The days kept, newest first | `200` |
| `HEAD`, `GET /api/history/<YYYY-MM-DD>` | The document as it last stood on that UTC day | `200`, `404` |

A tag is `<revision>-<first 8 hex digits of the bytes' SHA-256>`. A write is
looked at in this order: the dataset, the format, the revision, the photos.
So a client on another dataset learns that first, and one whose format is too
old is not sent to fetch and merge what it cannot read. A tag that a proxy on
the way has marked as weak (`W/"…"`) names the same revision, and the dataset
id counts in capitals too.

An upload is held in memory until it is on the disk. More than 96 MiB of them
on their way at once, all users together, and the next one is answered
`503 busy`: it comes back after the seconds in `Retry-After`. One upload
alone always has room.

A write from a browser has to say where its page is from (`Origin`), and that
has to be this server; a cookie without it writes nothing. With the cookie
being `SameSite=Strict` and the login taking JSON only, that stands in for a
CSRF token. An app sends no `Origin`. A reverse proxy in front therefore has
to pass on the name the browser asked for: in the `Host` header, as Caddy
does, or in `X-Forwarded-Host` with `HIPPOTROPHY_TRUST_PROXY=1`.

Ten wrong logins in fifteen minutes, from one address or for one name, hold
back the next ones until the oldest is fifteen minutes ago. That is counted in
memory; behind a reverse proxy, set `HIPPOTROPHY_TRUST_PROXY=1` for the
address to be the client's and not the proxy's. So a stranger who knows a
name can keep its owner from signing in anew for as long as they keep
guessing; whoever is signed in stays so. Passwords are checked one at a time:
with sixteen logins waiting for that, the next is answered `503 busy`.

A session in use is extended: a browser's lasts 30 days from when it was last
used, an app's token a year. A new password ends all of a user's sessions.

Stopped with SIGTERM, as `docker stop` does, the server takes its mark with
it and the next start is immediate. Killed, it leaves the mark, and the next
start watches it for thirty seconds first.

A connection on which nothing moves for two minutes is closed, and a request
has ten minutes to arrive whole.

Nothing bounds how many photos a user keeps here, and nothing clears away
those no document names any more. A volume that is full takes no more writes;
what is kept can still be read.

## What is on the volume

```
/data/
  .lock                            the mark of the running server
  accounts.json                    names, scrypt hashes, the id of each account
  accounts/<account id>/
    sessions.json                  SHA-256 of each session's key, and when it ends
    meta.json                      dataset id, revision, tag, format, the current file, the photos named
    revisions/8-d40e81b0.json.gz   the document; never changed once written
    photos/<sha256>                never changed, never deleted by a client
    history/2026-12-13.json.gz     the last state of a day, with 2026-12-13.meta.json beside it
```

A write puts the new bytes down, synced, and then moves `meta.json` over to
them. Whoever reads — or starts after a crash — finds `meta.json` naming one
whole file. Before the first write of a later UTC day takes its place, the
state of the day before goes to `history/`.

One server runs on a data folder. It writes its mark to `.lock` and again
every ten seconds; one that starts and finds a mark watches it for up to
thirty seconds and stops if it changes. A mark left by a crash is taken over
after those thirty seconds; a server stopped in good order takes its mark
with it. A server that finds its mark written over by another stops.

## Settings

| Variable | What it sets | Without it |
|---|---|---|
| `HIPPOTROPHY_DATA` | The data folder | `./data`; `/data` in the image |
| `HIPPOTROPHY_PUBLIC` | The built web app to serve | none: `/api` only. `/app/public` in the image |
| `HIPPOTROPHY_LISTEN_HOST`, `HIPPOTROPHY_LISTEN_PORT` | Where it listens | `127.0.0.1` (`0.0.0.0` in the image), `8080` |
| `HIPPOTROPHY_USER`, `HIPPOTROPHY_PASSWORD` | The first user, if there is none | no user is made |
| `HIPPOTROPHY_TRUST_PROXY` | `1`, behind a reverse proxy: the address of a login is the last one in `X-Forwarded-For`, and the server's own name the one in `X-Forwarded-Host` if there is one | the address of the connection, the name in `Host` |
| `HIPPOTROPHY_MAX_DATA_BYTES`, `…_ENVELOPE_BYTES`, `…_PHOTO_BYTES` | The largest document (gzipped), first line and photo | 16 MiB, 1 MiB, 10 MiB |
| `HIPPOTROPHY_MAX_HELD_BYTES` | How many bytes of uploads are in memory at once before the next is told to come back | 96 MiB |
| `HIPPOTROPHY_INSECURE_COOKIE` | `1`: a cookie a browser also takes over plain HTTP. For development only | the cookie is `Secure` |
| `HIPPOTROPHY_COMMIT` | The commit `/api/version` names | set by the image's `SOURCE_COMMIT` build argument |

`HIPPOTROPHY_PORT` and `HIPPOTROPHY_BIND` in `.env` are the port and address
on the host (`../compose.yaml`), not these.

# Run your own inbeat server

inbeat has no hosted service: the app always talks to a server you choose. Your Health data goes from your phone to that machine, and to the agents you approve. It takes one container and one domain.

## What you need

- A machine that is always on, with [Docker](https://docs.docker.com/engine/install/). The image runs on Intel/AMD and ARM, so a small VPS or a Raspberry Pi with a 64-bit system will do.
- A domain or subdomain, such as `health.example.com`. Agents such as Claude and ChatGPT connect from their own servers, so the address must be reachable from the internet over https.
- The iPhone app. It is not in the App Store yet, so for now you [build it yourself](#3-put-the-app-on-your-iphone) on a Mac.

## 1. Start the server

Make a folder on the server with these two files.

`.env`:

```bash
DOMAIN=health.example.com
MAX_USERS=1
```

`compose.yml`:

```yaml
name: inbeat
services:
  server:
    image: ghcr.io/tariqp/inbeat:latest
    environment:
      PUBLIC_URL: https://${DOMAIN}
      MAX_USERS: ${MAX_USERS}
      # The bundle ID of the app you build in step 3
      APPLE_APP_ID: ${APPLE_APP_ID:-com.tarikpelko.inbeat}
    volumes: [data:/data]
    restart: unless-stopped
  https:
    image: caddy:2-alpine
    command: caddy reverse-proxy --from ${DOMAIN} --to server:3000
    ports: ["80:80", "443:443"]
    volumes: [caddy:/data]
    restart: unless-stopped
volumes:
  data:
  caddy:
```

Point the domain's DNS record at the machine, open ports 80 and 443, and start it:

```bash
docker compose up -d
curl https://health.example.com/health    # {"ok":true,"version":"…"}
```

Caddy gets the https certificate by itself, which can take a minute the first time.

`MAX_USERS=1` allows one account, and the first person to sign in gets it. Sign in soon after starting. Use a higher number for your family; `0` means no limit.

### At home, without open ports

A [Cloudflare Tunnel](https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/) brings the traffic to your machine without opening anything on your router. The domain has to be on Cloudflare. There is a free plan, though Cloudflare may ask for a payment method.

1. In the Cloudflare dashboard create a tunnel, and copy its token into `.env` as `TUNNEL_TOKEN=…`.
2. Give the tunnel a public hostname, `health.example.com`, with the service `http://server:3000`.
3. In `compose.yml` replace the `https` service with this one:

```yaml
  tunnel:
    image: cloudflare/cloudflared:latest
    command: tunnel --no-autoupdate run
    environment:
      TUNNEL_TOKEN: ${TUNNEL_TOKEN}
    restart: unless-stopped
```

Cloudflare can technically see the traffic on its way through.

### With your own proxy

Leave out the `https` service, add `ports: ["127.0.0.1:3000:3000"]` to `server`, and send the domain to `http://127.0.0.1:3000`.

For a tunnel or proxy of any kind:

- Pass on the whole domain, not only `/mcp`: signing in uses other paths.
- Use exactly one proxy that sets `X-Forwarded-For`. The server uses it to limit sign-in attempts per address.
- Do not put a login page (such as Cloudflare Access) in front. The app and your agents cannot get past it.

## 2. Settings

Set these under `environment`, then run `docker compose up -d` again.

| Setting | |
| --- | --- |
| `PUBLIC_URL` | The address of the server, https, without a path. If you change it, connect the app and your agents again. |
| `MAX_USERS` | How many accounts may be created. `0` = no limit |
| `APPLE_APP_ID` | The bundle ID of the app that may sign in with Apple |
| `HEART_RATE_DAYS` | Days of detailed heart rate to keep, 90 by default. `0` = everything |
| `DATABASE_URL` | Postgres instead of the SQLite file, see [below](#postgres) |
| `APPLE_SERVICE_ID` | Optional: adds "Continue with Apple" to the page where you approve an agent. The code from the app works without it. |

## 3. Put the app on your iPhone

You need a Mac with Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and a copy of this repository.

### With a paid Apple Developer account

1. Run `xcodegen generate` in `apps/ios` and open `Inbeat.xcodeproj`.
2. Under **Signing & Capabilities** choose your team and your own bundle ID, such as `com.example.inbeat`.
3. Put the same ID in `.env` on the server as `APPLE_APP_ID=com.example.inbeat`, and run `docker compose up -d`.
4. Run the app on your phone.

### With a free Apple account

With the phone connected to the Mac:

```bash
INBEAT_SERVER=https://health.example.com apps/ios/phone.sh <team ID> com.example.inbeat
```

Apple lets such an app run for 7 days. After that, run `phone.sh` again.

### Sign in

In the app tap **Enter your server** and type its address. Then there are two ways:

- **With a code,** which needs no Apple sign-in and no email. Make one on the server, and enter it in the app:

  ```bash
  docker compose exec server node src/invite.ts ana
  ```

  It works once, for 10 minutes. The name is only for you: the same name opens the same account again, for example on a new phone. Add `--days 30` for a code that works any number of times until then.
- **With Apple,** if you built the app with a paid account. Leave the code empty.

The two make separate accounts, so stay with one.

To look around first without your own data, run `docker compose exec server node src/demo.ts`. It fills an account called `demo` with 60 days of made-up data; sign in to it with a code for `demo`.

## 4. Connect an agent

In the app open **Connect an agent**. Add the address shown there, `https://health.example.com/mcp`, as a custom connector in your agent, and enter the code from the app on the page that opens.

## Back up

Everything is in one SQLite file. This copies it safely while the server runs:

```bash
docker compose exec server rm -f /data/backup.db
docker compose exec server node -e "new (require('node:sqlite').DatabaseSync)('/data/inbeat.db').exec(\"VACUUM INTO '/data/backup.db'\")"
docker compose cp server:/data/backup.db ./inbeat-backup.db
docker compose exec server rm /data/backup.db
```

The copy holds your Health data unencrypted. Keep it on another machine, and encrypt it there.

To restore, which replaces what is on the server:

```bash
docker compose stop server
docker compose run --rm --no-deps -v "$PWD/inbeat-backup.db:/backup.db:ro" server \
  sh -c 'test -f /backup.db && rm -f /data/inbeat.db* && cp /backup.db /data/inbeat.db'
docker compose up -d
```

## Update

Back up first, then:

```bash
docker compose pull
docker compose up -d
```

What changed is in the [changelog](../CHANGELOG.md). Only the latest release gets security fixes. To decide yourself when to move, replace `latest` with a version, such as `0.2.0`.

## Postgres

SQLite is enough for one server. For several instances, set `DATABASE_URL=postgres://user:password@host:5432/inbeat`. Nothing else changes, but data is not moved from one to the other. Backups are then up to you, for example with `pg_dump`.

## Security

- Data is not encrypted inside the database. Whoever can log in to the machine can read it, so keep it updated and use disk encryption if you can.
- What an agent reads goes to the company behind that agent, also with your own server.
- Found a problem? See [SECURITY.md](../SECURITY.md).

## If something does not work

| What you see | What to check |
| --- | --- |
| No answer at `/health` | `docker compose logs`. Does the domain point at this machine, and are ports 80 and 443 open? |
| "Apple sign-in could not be verified" | `APPLE_APP_ID` must be the app's bundle ID, and `PUBLIC_URL` the exact address entered in the app |
| "That code is wrong or has expired" | Codes work once, for 10 minutes, unless made with `--days`. Make a new one. |
| "This server does not accept new accounts" | `MAX_USERS` is reached |
| The agent cannot connect | The address must end in `/mcp` and be reachable from the internet, without a login page in front |

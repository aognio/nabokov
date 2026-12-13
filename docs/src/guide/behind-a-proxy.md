# Running Nabokov behind a reverse proxy

This guide puts the web pages on the internet in remote mode, behind Caddy,
which ends TLS with certificates from Certbot. It is a guide only: setting up
a server is a separate task. Every name below is an example; the owner's
planned host is `nabokov.webdemos.online`. The layout follows the owner's
conventions: sites under `/var/vhosts/$fqdn/{htdocs,conf,logs}`.

How remote mode works, and why, is in
[Remote access and sign-in](../design/remote-access.md).

## What runs where

```text
browser --https--> Caddy (:443, TLS) --http--> nabokov serve (127.0.0.1:8080)
```

- Nabokov listens on 127.0.0.1 only and never on a public address.
- Caddy ends TLS, adds `X-Forwarded-For` and passes the `Host` header on.
- Nabokov answers only requests that name the public host, and counts the
  sign-in asks of each address that Caddy reports.

## 1. Nabokov as a service

Build the program (see [Install and build](install.md)), make a user for it
and put the database in that user's home. A systemd unit, as an example:

```ini
# /etc/systemd/system/nabokov.service
[Unit]
Description=Nabokov web pages (remote mode)
After=network.target

[Service]
User=nabokov
WorkingDirectory=/home/nabokov
ExecStart=/usr/local/bin/nabokov serve --db /home/nabokov/novel.db --port 8080 \
  --public-url https://nabokov.example.org \
  --sign-in-to author@example.org --sender outbox
Restart=on-failure

[Install]
WantedBy=multi-user.target
```

With `--sender outbox`, links are written to `/home/nabokov/novel.db.outbox.txt`
and sent to no one, so only someone who can read that file on the server can
sign in. That is useful for trying the setup; a sender that mails the link
waits on the owner's choice (backlog N13.4). Add `--read-only` to keep the
novel unchanged from the web; signing in still works.

## 2. A certificate with Certbot

Caddy keeps port 80 for the HTTP challenge and serves the challenge files
from the site's `htdocs`, so Certbot's `webroot` mode needs no downtime:

```sh
mkdir -p /var/vhosts/nabokov.example.org/{htdocs,conf,logs}
certbot certonly --webroot -w /var/vhosts/nabokov.example.org/htdocs \
  -d nabokov.example.org \
  --deploy-hook /var/vhosts/nabokov.example.org/conf/deploy-hook.sh
```

The private key under `/etc/letsencrypt` is readable by root only, and Caddy
runs as its own user. The deploy hook copies the files where Caddy can read
them and reloads it; Certbot runs it after every renewal:

```sh
#!/bin/sh
# /var/vhosts/nabokov.example.org/conf/deploy-hook.sh
set -e
d=/var/vhosts/nabokov.example.org/conf
install -m 0644 "$RENEWED_LINEAGE/fullchain.pem" "$d/fullchain.pem"
install -m 0600 -o caddy -g caddy "$RENEWED_LINEAGE/privkey.pem" "$d/privkey.pem"
systemctl reload caddy
```

## 3. The Caddy site

```text
# /var/vhosts/nabokov.example.org/conf/Caddyfile, imported by the main Caddyfile
http://nabokov.example.org {
  handle /.well-known/acme-challenge/* {
    root * /var/vhosts/nabokov.example.org/htdocs
    file_server
  }
  handle {
    redir https://{host}{uri} permanent
  }
}

https://nabokov.example.org {
  tls /var/vhosts/nabokov.example.org/conf/fullchain.pem /var/vhosts/nabokov.example.org/conf/privkey.pem
  log {
    output file /var/vhosts/nabokov.example.org/logs/access.log
  }
  reverse_proxy 127.0.0.1:8080
}
```

Giving `tls` its files turns off Caddy's own certificates for this site, so
Certbot stays the one that renews them. Nabokov sends
`Strict-Transport-Security` itself. For the first certificate, start with only
the `http://` block, run Certbot, then add the `https://` block.

## 4. Check it

```sh
curl -sI https://nabokov.example.org/            # 303 to /sign-in
curl -s  https://nabokov.example.org/sign-in      # the sign-in page
```

Ask for a link on the sign-in page, read it from the outbox file on the
server, open it and press "Sign in on this device". Then, on the server:

```sh
nabokov web sessions --db /home/nabokov/novel.db         # the new session
nabokov web sessions --log --db /home/nabokov/novel.db   # asks and sign-ins
nabokov web sign-out --all --db /home/nabokov/novel.db   # end them all
```

## Things to keep

- Back up the database as usual (`nabokov backup`); sign-ins are not part of
  exports and need no backup of their own.
- A sender's key, once there is one, goes in the environment or a file
  outside the database, never in it (FR-WEB-008).
- Keep port 8080 closed to the outside; only Caddy talks to Nabokov.

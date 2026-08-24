# proton-bridge-image

A container image for [Proton Mail Bridge](https://proton.me/mail/bridge),
built from Proton's own signed package.

Proton ships no official container. The community images that exist are built
by third parties, perform no signature verification, and drift out of date —
at the time of writing the most popular one was pinned to Bridge 3.19.0 from
April 2025, while 3.25.0 was current and flagged by Proton as containing
significant security improvements. Bridge holds a full mail session and
terminates TLS for your clients, so that gap matters.

This image removes the third party from the trust chain.

## What is verified

The build fails, rather than warns, if either check fails:

1. **Checksum** — the downloaded `.deb` must match the pinned `BRIDGE_SHA256`.
2. **Signature** — `debsig-verify` must confirm the package is signed by
   Proton's Bridge key, `D51E 64D3 E63E DC3E EF78 64CE E2C7 5D68 E623 4B07`,
   whose public half is committed at `keys/bridge_pubkey.gpg`.

The base image is pinned by digest, so a rebuild cannot silently pick up a
different Debian. Released images are signed with cosign in keyless mode and
carry build provenance and an SBOM.

## Usage

One-time login (interactive, needs your password and 2FA):

```bash
docker run --rm -it -v bridge-state:/home/bridge \
  ghcr.io/nyactl/proton-bridge-image:latest init
# >>> login
# >>> info     # note the generated username and password
# >>> exit
```

Then run it:

```bash
docker run -d --name proton-bridge \
  -v bridge-state:/home/bridge \
  --restart unless-stopped \
  ghcr.io/nyactl/proton-bridge-image:latest
```

IMAP is on 143 and SMTP on 25. Publish them on loopback only
(`-p 127.0.0.1:1143:143`) or leave them unpublished and reach the container
over a private network — Bridge is an unauthenticated-to-the-network service
guarded only by its generated password, so it does not belong on a LAN
interface.

## Bumping the Bridge version

```bash
V=3.25.0
curl -fsSLO "https://proton.me/download/bridge/protonmail-bridge_${V}-1_amd64.deb"
sha256sum "protonmail-bridge_${V}-1_amd64.deb"
```

Put the version and checksum into the `BRIDGE_VERSION` and `BRIDGE_SHA256`
build arguments in the `Dockerfile`, and tag a release. Do not take the
checksum from anywhere but a download you performed yourself.

## Notes and limits

- **amd64 only.** Proton publishes the `.deb` for amd64, and the signature
  chain is the point of this image. An arm64 image would mean compiling from
  source, which is a different and weaker verification story.
- **The keychain is unlocked.** Bridge needs `pass`, which needs a GPG key;
  the entrypoint generates one without a passphrase on first run, because an
  unattended container has nowhere to prompt. Protect the volume accordingly —
  it holds the Proton session.
- **Listeners are republished with socat.** Bridge binds loopback and offers
  no setting to change it, so the entrypoint forwards to the container's
  interface. The TLS session is still Bridge's own, end to end.
- **The certificate is issued for `127.0.0.1`.** A client connecting by
  container or host name may fail hostname verification. Connect by an address
  the certificate covers, or pin the certificate and disable hostname checking
  in that client specifically.

## License

MIT, see `LICENSE`. The image it builds contains Proton Mail Bridge, which is
GPL-3.0-only and whose source Proton publishes at
<https://github.com/ProtonMail/proton-bridge>.

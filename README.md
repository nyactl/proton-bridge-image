# proton-bridge-image

A container image for [Proton Mail Bridge](https://proton.me/mail/bridge),
built from the package Proton signs and publishes.

Bridge is the piece of software that holds a full Proton session, decrypts your
mail, and serves it over IMAP to whatever clients you point at it. That makes
it worth being careful about where the binary came from. Proton distributes a
signed `.deb` but no container image, so this repository builds one and makes
the provenance checkable rather than assumed.

## How the binary is trusted

The build performs three checks, in order, and stops at the first failure.
None of them produce a warning that a rushed rebuild could scroll past.

**The trust anchor is verified before it is used.** Proton's public key is
committed at `keys/bridge_pubkey.gpg`, and the build compares its fingerprint
against `D51E 64D3 E63E DC3E EF78 64CE E2C7 5D68 E623 4B07`. Replacing that
file with another valid key does not redirect the trust anchor; it fails the
build.

**The download must be the exact artifact that was pinned.** `BRIDGE_SHA256`
is checked against the `.deb` fetched from `proton.me`. The download URL is
fixed in the Dockerfile, so a build argument cannot point it elsewhere.

**The package must carry Proton's signature.** `debsig-verify` checks the
`.deb` against the verified key using the policy in `debsig/`. A build only
succeeds after printing:

```
debsig: Verified package from 'Proton Technologies AG (Proton Mail Bridge developers)'
```

The base image is pinned by digest, so a rebuild months later resolves to the
same Debian rather than whatever `bookworm-slim` points at that day. Dependabot
opens a pull request when a new digest is published, so a base update goes
through the same verified build as any other change.

## The image itself

Bridge runs as an unprivileged user with no way to become another one. The
`.deb` is packaged for desktops, so the image is trimmed to what a headless
service actually needs:

- runs as uid 1000; nothing outside its home directory is writable, which is
  also where Bridge keeps the updates it installs (see below)
- every setuid and setgid bit is stripped, so a compromised process has no
  local escalation path through `su`, `mount` or friends
- the GUI binary, which cannot run in a container and is never invoked, is
  removed
- a healthcheck reports unhealthy if the IMAP listener stops answering

It runs correctly under a hardened runtime, which is worth applying:

```yaml
read_only: true
tmpfs: [/tmp]
cap_drop: [ALL]
security_opt: [no-new-privileges]
```

Bridge needs a keychain even when headless. On Linux it uses `pass`, which
needs a GPG key, so the entrypoint creates both on first run and keeps them in
the mounted home. The key has no passphrase, because an unattended container
has nowhere to prompt for one. The volume therefore holds material equivalent
to your Proton session, and deserves the same care as the mail it unlocks.

## Published images

Releases are built by GitHub Actions and pushed to
`ghcr.io/nyactl/proton-bridge-image`. Each carries build provenance and an
SBOM, and is signed with cosign in keyless mode, so the signing identity is the
workflow itself and there is no private key anywhere to leak:

```bash
cosign verify ghcr.io/nyactl/proton-bridge-image:3.27.2 \
  --certificate-identity-regexp 'https://github.com/nyactl/proton-bridge-image/.*' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

Pull requests build and verify without publishing, so a change to the pinned
checksum or the committed key is caught before anything ships. A monthly
rebuild refreshes the packages installed on top of the base even when Bridge
has not moved; the base itself only moves with its pinned digest.

## Running it

Log in once. This is interactive and needs your password and second factor:

```bash
docker run --rm -it -v bridge-state:/home/bridge \
  ghcr.io/nyactl/proton-bridge-image:3.27.2 init
# >>> login
# >>> info     # note the generated username and password
# >>> exit
```

Then run it as a service:

```bash
docker run -d --name proton-bridge \
  -v bridge-state:/home/bridge \
  --restart unless-stopped \
  ghcr.io/nyactl/proton-bridge-image:3.27.2
```

IMAP is on 143 and SMTP on 25. Bridge protects them with the password it
generated for you and nothing else, so keep them on a private container network
or bound to loopback. They do not belong on a LAN interface.

If the home directory is a bind mount, it must be owned by uid 1000. GPG
refuses to use a keyring directory whose permissions it cannot set, and the
entrypoint says so plainly rather than restarting forever.

Bridge issues its certificate for `127.0.0.1`. A client that reaches it under a
different name may reject that certificate, depending on whether the client
checks hostnames. Connect on an address the certificate covers, or pin the
certificate in that client.

## Updates after the first start

The pinned version is where a volume starts, not where it stays. Bridge checks
for updates while it runs, downloads them into its home directory and switches
to them, just as the desktop app does. Proton signs those updates too, and
Bridge verifies the signature before installing one, so the trust anchor is
still Proton's key. What changes is who performs the check: the build verifies
the pinned package, and Bridge verifies everything after it.

That is a deliberate trade. A security fix arrives the day Proton publishes it,
not whenever this image is next rebuilt. The cost is that the image tag no
longer tells you what is running, and a release that changes behaviour lands
whenever Proton ships it rather than when you choose to deploy. The greeting
Bridge sends to every IMAP connection names the running version.

Updates live in the mounted home, so they survive restarts and a recreated
container. A new volume starts again from the pinned version.

## Bumping the pinned version

Auto-update does not make this pointless: a fresh volume starts from the pin,
so it should not lag months behind. Take the checksum from a download you
performed yourself:

```bash
V=3.27.2
curl -fsSLO "https://proton.me/download/bridge/protonmail-bridge_${V}-1_amd64.deb"
sha256sum "protonmail-bridge_${V}-1_amd64.deb"
```

Update `BRIDGE_VERSION` and `BRIDGE_SHA256` in the Dockerfile together, then
tag a release.

## amd64 only

Proton publishes the signed `.deb` for amd64. There is no arm64 or armhf
package, so an arm64 image would have to be compiled from source, and the
signature check that this repository exists to perform would have nothing to
check. That trade is not worth making quietly, so the image is amd64 only and
says so.

## License

MIT, see `LICENSE`. The image contains Proton Mail Bridge, which is
GPL-3.0-only; Proton publishes its source at
<https://github.com/ProtonMail/proton-bridge>.

#!/bin/bash
# Proton Mail Bridge entrypoint.
#
#   run    (default) start Bridge headless and republish its listeners
#   init              interactive CLI, for the one-time login
#   cli               interactive CLI against an already-configured Bridge
#
# Bridge needs a keychain even headless. On Linux it uses `pass`, which needs a
# GPG key; both are created here on first run and live in the mounted home, so
# this happens once per volume rather than once per container.

set -euo pipefail

BRIDGE_BIN=/usr/lib/protonmail/bridge/proton-bridge
GPG_NAME="Proton Mail Bridge"
GPG_EMAIL="bridge@localhost"

# Bridge binds these to loopback inside the container; socat republishes them.
IMAP_INTERNAL=1143
SMTP_INTERNAL=1025
IMAP_EXTERNAL=143
SMTP_EXTERNAL=25

log() { printf '%s entrypoint: %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$*"; }

ensure_keychain() {
  export GNUPGHOME="${GNUPGHOME:-$HOME/.gnupg}"

  # A bind-mounted home owned by another user is the common deployment
  # mistake. gpg needs to own its directory and set it to 700, so say what is
  # wrong once rather than looping on a chmod that can never succeed.
  if ! mkdir -p "$GNUPGHOME" 2>/dev/null || ! chmod 700 "$GNUPGHOME" 2>/dev/null; then
    log "ERROR: cannot prepare ${GNUPGHOME}"
    log "ERROR: $HOME must be writable by uid $(id -u); if it is a bind mount,"
    log "ERROR: run: chown -R $(id -u):$(id -g) <host path>"
    exit 1
  fi

  if ! gpg --list-secret-keys --with-colons 2>/dev/null | grep -q '^sec'; then
    log 'no GPG key yet, generating one for the password store'
    # No passphrase: an unattended container has nowhere to prompt, and the
    # key only protects the local store, which is already inside the volume
    # you are protecting by other means.
    gpg --batch --passphrase '' --quick-generate-key \
      "${GPG_NAME} <${GPG_EMAIL}>" default default never
  fi

  if [[ ! -f "$HOME/.password-store/.gpg-id" ]]; then
    local keyid
    keyid="$(gpg --list-secret-keys --with-colons | awk -F: '/^fpr/ {print $10; exit}')"
    log "initialising password store for ${keyid}"
    pass init "$keyid"
  fi
}

republish() {
  # Bridge listens on loopback only and offers no setting to change that, so
  # forward from the container's external interface. Traffic stays inside the
  # container network; the TLS session is still Bridge's own.
  log "republishing 127.0.0.1:${IMAP_INTERNAL} as 0.0.0.0:${IMAP_EXTERNAL}"
  socat "TCP-LISTEN:${IMAP_EXTERNAL},fork,reuseaddr" \
        "TCP:127.0.0.1:${IMAP_INTERNAL}" &
  log "republishing 127.0.0.1:${SMTP_INTERNAL} as 0.0.0.0:${SMTP_EXTERNAL}"
  socat "TCP-LISTEN:${SMTP_EXTERNAL},fork,reuseaddr" \
        "TCP:127.0.0.1:${SMTP_INTERNAL}" &
}

ensure_keychain

case "${1:-run}" in
  init|cli)
    log 'starting interactive CLI'
    exec "$BRIDGE_BIN" --cli
    ;;
  run)
    republish
    log 'starting Bridge (non-interactive)'
    exec "$BRIDGE_BIN" --noninteractive
    ;;
  *)
    exec "$@"
    ;;
esac

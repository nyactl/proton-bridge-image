# Proton Mail Bridge, headless, built from Proton's own signed package.
#
# Proton publishes no container image. Rather than trust a third party's, this
# fetches the official .deb and refuses to build unless it is both the exact
# artifact we pinned and signed by Proton:
#
#   1. SHA-256 of the download must equal BRIDGE_SHA256
#   2. debsig-verify must confirm Proton's signature on the package
#
# Either check failing fails the build. Bump BRIDGE_VERSION and BRIDGE_SHA256
# together; see README for how to obtain the checksum.

# Pinned by digest so the base cannot change under a rebuild.
FROM debian:bookworm-slim@sha256:362e64223cc0da95422b3b13c045186fc0a81250e765d31c025fbddf257f6143 AS verify

ARG BRIDGE_VERSION=3.25.0
ARG BRIDGE_SHA256=6b0318f4f425ef1a19b63e2bd589bc1036d95f073cb9ac26b42c0fc63a8bc275
# Long key id of Proton's Bridge signing key. The keyring and policy
# directories are named after it, which is how debsig-verify finds them.
ARG BRIDGE_KEY_ID=E2C75D68E6234B07
# Full fingerprint of that key. Checked against the committed key file before
# it is trusted, so replacing keys/bridge_pubkey.gpg cannot quietly redirect
# the trust anchor — the build fails instead.
ARG BRIDGE_KEY_FPR=D51E64D3E63EDC3EEF7864CEE2C75D68E6234B07

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl gnupg debsig-verify debian-keyring \
 && rm -rf /var/lib/apt/lists/*

COPY keys/bridge_pubkey.gpg /tmp/bridge_pubkey.gpg
COPY debsig/policy.xml /tmp/policy.xml

WORKDIR /pkg

RUN set -eux; \
    curl -fsSL -o bridge.deb \
      "https://proton.me/download/bridge/protonmail-bridge_${BRIDGE_VERSION}-1_amd64.deb"; \
    echo "${BRIDGE_SHA256}  bridge.deb" | sha256sum -c -; \
    \
    # The shipped key must be Proton's, not merely a well-formed key.
    actual_fpr="$(gpg --show-keys --with-colons /tmp/bridge_pubkey.gpg \
                  | awk -F: '/^fpr/ {print $10; exit}')"; \
    test "${actual_fpr}" = "${BRIDGE_KEY_FPR}" \
      || { echo "key fingerprint mismatch: ${actual_fpr}" >&2; exit 1; }; \
    \
    gpg --dearmor --output "/tmp/debsig.gpg" /tmp/bridge_pubkey.gpg; \
    mkdir -p "/usr/share/debsig/keyrings/${BRIDGE_KEY_ID}" \
             "/etc/debsig/policies/${BRIDGE_KEY_ID}"; \
    cp /tmp/debsig.gpg "/usr/share/debsig/keyrings/${BRIDGE_KEY_ID}/debsig.gpg"; \
    sed "s/@KEY_ID@/${BRIDGE_KEY_ID}/g" /tmp/policy.xml \
      > "/etc/debsig/policies/${BRIDGE_KEY_ID}/proton.pol"; \
    \
    debsig-verify bridge.deb; \
    echo "verified: protonmail-bridge ${BRIDGE_VERSION}"


FROM debian:bookworm-slim@sha256:362e64223cc0da95422b3b13c045186fc0a81250e765d31c025fbddf257f6143

LABEL org.opencontainers.image.title="Proton Mail Bridge" \
      org.opencontainers.image.description="Headless Proton Mail Bridge from Proton's signed package" \
      org.opencontainers.image.source="https://github.com/ProtonMail/proton-bridge" \
      org.opencontainers.image.licenses="GPL-3.0-only"

COPY --from=verify /pkg/bridge.deb /tmp/bridge.deb

# pass + gnupg are Bridge's keychain on headless Linux; socat republishes the
# loopback-bound listeners so other containers can reach them.
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
      /tmp/bridge.deb \
      ca-certificates gnupg pass socat tzdata; \
    rm -rf /var/lib/apt/lists/* /tmp/bridge.deb; \
    useradd --create-home --home-dir /home/bridge --shell /bin/bash bridge; \
    \
    # The GUI binary cannot run here and is never invoked; removing it drops
    # the largest unused executable in the image.
    rm -f /usr/lib/protonmail/bridge/bridge-gui; \
    \
    # Nothing in this image needs to change uid, so strip every setuid and
    # setgid bit rather than leave an escalation path for a compromised
    # process running as the unprivileged user.
    find / -xdev -perm /6000 -type f -exec chmod -s {} + 2>/dev/null || true

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

USER bridge
WORKDIR /home/bridge
ENV HOME=/home/bridge

# IMAP and SMTP, republished from Bridge's loopback listeners by the entrypoint.
EXPOSE 143 25

HEALTHCHECK --interval=1m --timeout=10s --start-period=2m --retries=3 \
  CMD socat -u OPEN:/dev/null TCP:127.0.0.1:143 || exit 1

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["run"]

#!/bin/bash
###############################################################################
# install-node-extra-ca-certs.sh
#
# JAMF-deployable script that:
#   1. Installs a helper script that exports the full certificate chain from
#      the macOS System keychain + SystemRootCertificates keychain into a
#      combined PEM bundle.
#   2. Sets these env vars globally for ALL users:
#        NODE_EXTRA_CA_CERTS  — Node.js (extra CAs on top of built-in roots)
#        REQUESTS_CA_BUNDLE   — Python requests library
#        SSL_CERT_FILE        — Python ssl module, httpx, OpenSSL-based tools
#      via:
#        - LaunchDaemon  (GUI apps / launchd-spawned processes)
#        - /etc/zshenv   (zsh shell sessions — default macOS shell)
#        - /etc/bashrc   (bash shell sessions)
#
# The CA cert is already pushed to the System keychain by JAMF. This script
# extracts the full chain so Node.js and Python trust it automatically.
#
# Run as root (JAMF scripts always run as root).
###############################################################################
set -euo pipefail

BUNDLE_DIR="/Library/Security/Certificates"
BUNDLE_PATH="${BUNDLE_DIR}/brivmrc-ca-bundle.pem"
HELPER_PATH="/Library/Scripts/brivmrc-build-ca-bundle.sh"
PLIST_LABEL="org.brivmrc.ca-bundle"
PLIST_INSTALL_PATH="/Library/LaunchDaemons/${PLIST_LABEL}.plist"
MARKER="# BRI CA bundle — managed by JAMF, do not edit"

# ── Logging helper ──────────────────────────────────────────────────────────
log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"; }

# ── 1. Install the helper script that builds the PEM bundle ─────────────────
log "Installing helper script at ${HELPER_PATH} …"
mkdir -p "$(dirname "${HELPER_PATH}")"
mkdir -p "${BUNDLE_DIR}"

cat > "${HELPER_PATH}" << 'HELPER_EOF'
#!/bin/bash
###############################################################################
# brivmrc-build-ca-bundle.sh
#
# Builds a combined PEM bundle from the macOS keychains and sets env vars.
# Called by the LaunchDaemon at every boot.
###############################################################################
set -euo pipefail

BUNDLE_DIR="/Library/Security/Certificates"
BUNDLE_PATH="${BUNDLE_DIR}/brivmrc-ca-bundle.pem"
TMP_BUNDLE="${BUNDLE_PATH}.tmp"

mkdir -p "${BUNDLE_DIR}"

# Export Apple's built-in trusted root CAs
/usr/bin/security find-certificate -a -p \
    /System/Library/Keychains/SystemRootCertificates.keychain \
    > "${TMP_BUNDLE}" 2>/dev/null

# Append any certs from the System keychain (includes org-pushed CAs)
/usr/bin/security find-certificate -a -p \
    /Library/Keychains/System.keychain \
    >> "${TMP_BUNDLE}" 2>/dev/null || true

# Atomic move into place
mv -f "${TMP_BUNDLE}" "${BUNDLE_PATH}"
chmod 644 "${BUNDLE_PATH}"
chown root:wheel "${BUNDLE_PATH}"

# Set env vars for the current boot (GUI apps / launchd-spawned processes)
/bin/launchctl setenv NODE_EXTRA_CA_CERTS "${BUNDLE_PATH}"
/bin/launchctl setenv REQUESTS_CA_BUNDLE  "${BUNDLE_PATH}"
/bin/launchctl setenv SSL_CERT_FILE       "${BUNDLE_PATH}"
HELPER_EOF

chmod 755 "${HELPER_PATH}"
chown root:wheel "${HELPER_PATH}"
log "Helper script installed."

# ── 2. Run the helper now to generate the initial bundle ────────────────────
log "Building initial CA bundle …"
"${HELPER_PATH}"
CERT_COUNT=$(grep -c 'BEGIN CERTIFICATE' "${BUNDLE_PATH}" || true)
log "CA bundle created at ${BUNDLE_PATH} (${CERT_COUNT} certificates)."

# ── 3. Install LaunchDaemon (rebuilds bundle + sets env vars at each boot) ──
log "Installing LaunchDaemon at ${PLIST_INSTALL_PATH} …"
cat > "${PLIST_INSTALL_PATH}" << PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>${PLIST_LABEL}</string>
	<key>ProgramArguments</key>
	<array>
		<string>${HELPER_PATH}</string>
	</array>
	<key>RunAtLoad</key>
	<true/>
</dict>
</plist>
PLIST_EOF

chmod 644 "${PLIST_INSTALL_PATH}"
chown root:wheel "${PLIST_INSTALL_PATH}"

# Load daemon immediately (not strictly needed since we already ran the helper,
# but ensures it's registered for next boot)
launchctl bootout system "${PLIST_INSTALL_PATH}" 2>/dev/null || true
launchctl bootstrap system "${PLIST_INSTALL_PATH}"
log "LaunchDaemon installed and loaded."

# ── 4. Set env vars in /etc/zshenv (all zsh sessions, all users) ────────────
add_to_shell_profile() {
    local file="$1"
    if ! grep -qF "${MARKER}" "${file}" 2>/dev/null; then
        log "Adding CA env vars to ${file} …"
        cat >> "${file}" << SHELL_EOF

${MARKER}
export NODE_EXTRA_CA_CERTS="${BUNDLE_PATH}"
export REQUESTS_CA_BUNDLE="${BUNDLE_PATH}"
export SSL_CERT_FILE="${BUNDLE_PATH}"
SHELL_EOF
        log "Added to ${file}."
    else
        log "${file} already contains CA env vars — skipping."
    fi
}

add_to_shell_profile /etc/zshenv

# ── 5. Set env vars in /etc/bashrc (all bash sessions, all users) ───────────
add_to_shell_profile /etc/bashrc

# ── Done ────────────────────────────────────────────────────────────────────
log "CA bundle deployment complete."
log "  Bundle:         ${BUNDLE_PATH} (${CERT_COUNT} certs)"
log "  Helper:         ${HELPER_PATH}"
log "  LaunchDaemon:   ${PLIST_INSTALL_PATH}"
log "  Shell profiles: /etc/zshenv, /etc/bashrc"
log "  Env vars set:   NODE_EXTRA_CA_CERTS, REQUESTS_CA_BUNDLE, SSL_CERT_FILE"
exit 0

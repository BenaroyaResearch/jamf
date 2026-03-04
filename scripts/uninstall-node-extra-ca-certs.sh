#!/bin/bash
###############################################################################
# uninstall-node-extra-ca-certs.sh
#
# Reverses everything done by install-node-extra-ca-certs.sh.
# Run as root.
###############################################################################
set -euo pipefail

BUNDLE_PATH="/Library/Security/Certificates/brivmrc-ca-bundle.pem"
HELPER_PATH="/Library/Scripts/brivmrc-build-ca-bundle.sh"
PLIST_LABEL="org.brivmrc.ca-bundle"
PLIST_INSTALL_PATH="/Library/LaunchDaemons/${PLIST_LABEL}.plist"
MARKER="BRI CA bundle — managed by JAMF"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"; }

# Unload and remove LaunchDaemon
if [[ -f "${PLIST_INSTALL_PATH}" ]]; then
    launchctl bootout system "${PLIST_INSTALL_PATH}" 2>/dev/null || true
    rm -f "${PLIST_INSTALL_PATH}"
    log "Removed LaunchDaemon."
fi

# Unset env vars from current boot
launchctl unsetenv NODE_EXTRA_CA_CERTS 2>/dev/null || true
launchctl unsetenv REQUESTS_CA_BUNDLE  2>/dev/null || true
launchctl unsetenv SSL_CERT_FILE       2>/dev/null || true

# Clean shell profiles
clean_shell_profile() {
    local file="$1"
    if [[ -f "${file}" ]]; then
        sed -i '' "/${MARKER}/d" "${file}"
        sed -i '' '/NODE_EXTRA_CA_CERTS.*brivmrc-ca-bundle/d' "${file}"
        sed -i '' '/REQUESTS_CA_BUNDLE.*brivmrc-ca-bundle/d'  "${file}"
        sed -i '' '/SSL_CERT_FILE.*brivmrc-ca-bundle/d'       "${file}"
        log "Cleaned ${file}."
    fi
}

clean_shell_profile /etc/zshenv
clean_shell_profile /etc/bashrc

# Also clean up old single-cert entries if present from a previous version
for file in /etc/zshenv /etc/bashrc; do
    if [[ -f "${file}" ]]; then
        sed -i '' '/# NODE_EXTRA_CA_CERTS — managed by JAMF/d' "${file}"
        sed -i '' '/NODE_EXTRA_CA_CERTS.*BRIVMRC-SRVDC02-CA/d' "${file}"
    fi
done

# Remove old single-cert LaunchDaemon if present
OLD_PLIST="/Library/LaunchDaemons/org.brivmrc.node-extra-ca-certs.plist"
if [[ -f "${OLD_PLIST}" ]]; then
    launchctl bootout system "${OLD_PLIST}" 2>/dev/null || true
    rm -f "${OLD_PLIST}"
    log "Removed old LaunchDaemon."
fi

# Remove helper script
rm -f "${HELPER_PATH}"
log "Removed helper script."

# Remove CA bundle
rm -f "${BUNDLE_PATH}"
log "Removed CA bundle."

# Remove old single-cert file if present
rm -f "/Library/Security/Certificates/BRIVMRC-SRVDC02-CA.pem"

log "Uninstall complete."
exit 0

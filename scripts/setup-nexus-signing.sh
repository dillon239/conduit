#!/usr/bin/env bash
# Run on a trusted machine, not a public CI runner. Never print the key/password.
set -euo pipefail
umask 077
repo=dillon239/conduit
dir="${NEXUS_SIGNING_DIR:-$HOME/.config/doodle-nexus/signing}"
for cmd in gh keytool openssl base64 tr; do command -v "$cmd" >/dev/null || { echo "Missing $cmd"; exit 1; }; done
gh auth status >/dev/null 2>&1 || { echo 'Authenticate with gh auth login first.'; exit 1; }
existing="$(gh variable list --repo "$repo" --json name,value --jq '.[] | select(.name=="NEXUS_ALPHA_CERT_SHA256") | .value')"
mkdir -p "$dir"
chmod 700 "$dir"
key="$dir/nexus-alpha.jks"
password="$dir/nexus-alpha.password"
if [[ ! -e "$key" && ! -e "$password" ]]; then
  # Refuse accidental rotation if repository already has a signing identity.
  if [[ -n "$existing" ]]; then
    echo 'Repository already has a fingerprint. Restore the original signing backup instead.'; exit 1
  fi
  secret_names="$(gh secret list --repo "$repo" --json name --jq '.[].name')"
  if grep -Eq '^NEXUS_ALPHA_KEYSTORE_(B64|PASSWORD)$' <<< "$secret_names"; then
    echo 'Signing secrets already exist. Restore the original signing backup instead.'; exit 1
  fi
  openssl rand -hex 32 > "$password"
  export NEXUS_KEY_PASSWORD="$(cat "$password")"
  keytool -genkeypair -keystore "$key" -storetype PKCS12 -alias doodle-nexus \
    -keyalg RSA -keysize 3072 -validity 12000 -dname 'CN=Doodle Nexus Alpha' \
    -storepass:env NEXUS_KEY_PASSWORD -keypass:env NEXUS_KEY_PASSWORD
elif [[ ! -f "$key" || ! -f "$password" ]]; then
  echo 'Incomplete signing backup; restore both files, do not generate a replacement.'; exit 1
fi
chmod 600 "$key" "$password"
export NEXUS_KEY_PASSWORD="$(cat "$password")"
fingerprint="$(keytool -exportcert -keystore "$key" -alias doodle-nexus -storepass:env NEXUS_KEY_PASSWORD | openssl dgst -sha256 -r | awk '{print $1}')"
[[ "$fingerprint" =~ ^[0-9a-f]{64}$ ]]
# Fail closed if we cannot read repository variables or an existing identity differs.
existing="$(gh variable list --repo "$repo" --json name,value --jq '.[] | select(.name=="NEXUS_ALPHA_CERT_SHA256") | .value')"
if [[ -n "$existing" && "$existing" != "$fingerprint" ]]; then
  echo 'Existing repository fingerprint differs. Refusing to overwrite signing identity.'; exit 1
fi
gh secret set NEXUS_ALPHA_KEYSTORE_B64 --repo "$repo" < <(base64 < "$key" | tr -d '\n')
printf '%s' "$NEXUS_KEY_PASSWORD" | gh secret set NEXUS_ALPHA_KEYSTORE_PASSWORD --repo "$repo"
gh variable set NEXUS_ALPHA_CERT_SHA256 --repo "$repo" --body "$fingerprint"
unset NEXUS_KEY_PASSWORD
printf 'Signing configured. Certificate SHA256: %s\nBack up both private files in %s securely.\n' "$fingerprint" "$dir"

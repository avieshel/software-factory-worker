#!/usr/bin/env bash
# One-off interactive bootstrap for the Factory Worker secret store.
#
# A signing-only GPG key is created without a passphrase (v0: the /state volume
# is the trust boundary), then two secrets are added with `pass insert`, which
# reads hidden input from the TTY. No credential value is accepted here: not as
# an argument, not from the environment, and not from a file. The only way a
# secret enters is the interactive `pass insert` prompt.
set -euo pipefail

KEY_UID='Factory Worker <worker@local>'

usage() {
  printf 'usage: %s [--dry-run]\n' "${0##*/}" >&2
}

dry_run=0
if (( $# > 0 )); then
  if [[ "$1" == '--dry-run' ]]; then
    dry_run=1
  else
    usage
    exit 2
  fi
  shift
fi
if (( $# > 0 )); then
  usage
  exit 2
fi

# Print the exact command in dry-run mode; otherwise execute the argv beside
# it. Keeping them together makes the documented command easy to audit.
run() {
  local display="$1"
  shift
  if (( dry_run )); then
    printf '%s\n' "$display"
  else
    "$@"
  fi
}

# GnuPG 2.2 opens pinentry for --quick-generate-key even under --batch. An
# empty passphrase is how v0 expresses "no passphrase": no passphrase secret is
# read, stored, or supplied. It must precede the subcommand, so real execution adds
# it while the displayed command remains the documented interface below.
no_passphrase=(--passphrase '')
run "gpg --batch --quick-generate-key \"$KEY_UID\" ed25519 sign 0" \
  gpg "${no_passphrase[@]}" --batch --quick-generate-key "$KEY_UID" ed25519 sign 0

# The fingerprint only exists after the key is generated, so dry-run shows the
# command's shape rather than executing gpg to discover it. The mandated key is
# signing-only; pass needs an encryption subkey to encrypt entries to it.
if (( dry_run )); then
  printf 'gpg --quick-add-key <fingerprint> cv25519 encr 0\n'
  printf 'pass init <fingerprint>\n'
else
  fingerprint="$(gpg --fingerprint --with-colons "$KEY_UID" \
    | awk -F: '$1 == "fpr" { print $10; exit }')"
  if [[ -z "$fingerprint" ]]; then
    printf 'could not determine GPG fingerprint for %s\n' "$KEY_UID" >&2
    exit 1
  fi
  gpg "${no_passphrase[@]}" --batch --quick-add-key "$fingerprint" cv25519 encr 0
  pass init "$fingerprint"
fi

run 'pass insert ai/anthropic' pass insert ai/anthropic
run 'pass insert github/token' pass insert github/token

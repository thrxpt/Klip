#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<USAGE
Usage: $0 [--name <CN>] [--days <n>] [--output <path.p12>] [--password <pw>] [--force]

Generate a self-signed macOS code signing certificate and export it as a .p12 file
for persistent TCC/Accessibility identity across Klip updates.

Options:
  --name <CN>        Certificate Common Name (default: "Klip Release Signer")
  --days <n>         Validity period in days (default: 7300)
  --output <path>    Output .p12 file path (default: ./klip-release-signer.p12)
  --password <pw>    PKCS#12 export password (or set CERT_PASSWORD env var; prompts if omitted)
  --force            Overwrite an existing output file
  -h, --help         Show this help message
USAGE
}

CN="Klip Release Signer"
DAYS=7300
OUTPUT="./klip-release-signer.p12"
PASSWORD="${CERT_PASSWORD:-}"
FORCE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --name)
      [[ $# -ge 2 && -n "$2" ]] || { echo "Error: --name requires a non-empty value" >&2; exit 1; }
      CN="$2"
      shift 2
      ;;
    --days)
      [[ $# -ge 2 && -n "$2" ]] || { echo "Error: --days requires a value" >&2; exit 1; }
      DAYS="$2"
      shift 2
      ;;
    --output)
      [[ $# -ge 2 && -n "$2" ]] || { echo "Error: --output requires a value" >&2; exit 1; }
      OUTPUT="$2"
      shift 2
      ;;
    --password)
      [[ $# -ge 2 ]] || { echo "Error: --password requires a value" >&2; exit 1; }
      PASSWORD="$2"
      shift 2
      ;;
    --force)
      FORCE=1
      shift
      ;;
    *)
      echo "Error: unknown argument '$1'" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ ! "$DAYS" =~ ^[0-9]+$ ]] || [[ "$DAYS" -le 0 ]]; then
  echo "Error: --days must be a positive integer (got '$DAYS')" >&2
  exit 1
fi

if [[ -e "$OUTPUT" && "$FORCE" -ne 1 ]]; then
  echo "Error: '$OUTPUT' already exists. Pass --force to overwrite (overwriting changes the certificate fingerprint and breaks existing TCC grants)." >&2
  exit 1
fi

if [[ -z "$PASSWORD" ]]; then
  if [[ ! -t 0 ]]; then
    echo "Error: no password provided. Pass --password, set CERT_PASSWORD, or run interactively." >&2
    exit 1
  fi
  read -r -s -p "Enter password for .p12 export: " PASSWORD
  echo ""
  if [[ -z "$PASSWORD" ]]; then
    echo "Error: password cannot be empty" >&2
    exit 1
  fi
  read -r -s -p "Confirm password: " PASSWORD_CONFIRM
  echo ""
  if [[ "$PASSWORD" != "$PASSWORD_CONFIRM" ]]; then
    echo "Error: passwords do not match" >&2
    exit 1
  fi
fi

if [[ -x /usr/bin/openssl ]]; then
  OPENSSL_BIN="/usr/bin/openssl"
elif command -v openssl >/dev/null 2>&1; then
  OPENSSL_BIN="$(command -v openssl)"
else
  echo "Error: openssl not found" >&2
  exit 1
fi

OUTPUT_DIR="$(dirname "$OUTPUT")"
mkdir -p "$OUTPUT_DIR"
OUTPUT_ABS="$(cd "$OUTPUT_DIR" && pwd)/$(basename "$OUTPUT")"

WORK_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

OPENSSL_CNF="$WORK_DIR/openssl.cnf"
KEY_PEM="$WORK_DIR/key.pem"
CERT_PEM="$WORK_DIR/cert.pem"
PASS_FILE="$WORK_DIR/pass.txt"
TMP_P12="$WORK_DIR/out.p12"
TMP_KC="$WORK_DIR/verify.keychain-db"

cat > "$OPENSSL_CNF" <<EOF
[req]
distinguished_name = dn
prompt = no
x509_extensions = v3_codesign

[dn]
CN = $CN

[v3_codesign]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = codeSigning
EOF

printf '%s' "$PASSWORD" > "$PASS_FILE"
chmod 600 "$PASS_FILE"

echo "==> Generating self-signed code signing certificate (CN=${CN}, days=${DAYS})..."
if ! REQ_OUTPUT="$("$OPENSSL_BIN" req -x509 -newkey rsa:2048 -days "$DAYS" -nodes \
  -config "$OPENSSL_CNF" \
  -keyout "$KEY_PEM" -out "$CERT_PEM" 2>&1)"; then
  echo "$REQ_OUTPUT" >&2
  exit 1
fi

LEGACY_ARGS=()
if ("$OPENSSL_BIN" pkcs12 -help 2>&1 || true) | grep -q -- '-legacy'; then
  LEGACY_ARGS+=(-legacy)
fi

"$OPENSSL_BIN" pkcs12 -export ${LEGACY_ARGS[@]+"${LEGACY_ARGS[@]}"} \
  -in "$CERT_PEM" -inkey "$KEY_PEM" \
  -name "$CN" \
  -out "$TMP_P12" \
  -passout "file:$PASS_FILE"

mv "$TMP_P12" "$OUTPUT_ABS"
chmod 600 "$OUTPUT_ABS"

echo "==> Verifying .p12 in an isolated temporary keychain..."
TMP_KC_PASS="$(uuidgen)"
security create-keychain -p "$TMP_KC_PASS" "$TMP_KC"
security unlock-keychain -p "$TMP_KC_PASS" "$TMP_KC"
security import "$OUTPUT_ABS" -k "$TMP_KC" -P "$PASSWORD" -A >/dev/null

IDENTITY_OUTPUT="$(security find-identity -p codesigning "$TMP_KC")"
if ! grep -Fq "\"$CN\"" <<< "$IDENTITY_OUTPUT"; then
  echo "Error: imported .p12 did not produce code signing identity '$CN':" >&2
  echo "$IDENTITY_OUTPUT" >&2
  exit 1
fi

FINGERPRINT="$("$OPENSSL_BIN" x509 -in "$CERT_PEM" -noout -fingerprint -sha1)"

echo "==> Created and verified self-signed .p12 certificate:"
echo "    File:        $OUTPUT_ABS"
echo "    Identity:    $CN"
echo "    $FINGERPRINT"
echo ""
echo "Next steps:"
echo "1. Back up $OUTPUT_ABS and its password in a password manager or offline vault."
echo "   Never commit .p12 files to git, and keep this same certificate for future releases"
echo "   so macOS TCC preserves Accessibility permissions across updates."
echo "2. Add these repository secrets in GitHub (Settings -> Secrets and variables -> Actions):"
echo "   - MACOS_SIGNING_CERT_P12_BASE64 : output of 'base64 -i \"$OUTPUT_ABS\" | tr -d \"\\n\"'"
echo "   - MACOS_SIGNING_CERT_PASSWORD   : the .p12 export password you entered"
echo "   - MACOS_SIGNING_IDENTITY        : $CN"

#!/bin/bash
# Gofile downloader for macOS: aria2 + range/auth preflight.
# Token is entered interactively and held only in a private temporary config.

set -u
umask 077

VERSION="1.0.0"

cleanup() {
  if [ -n "\${TMP_DIR:-}" ] && [ -d "$TMP_DIR" ]; then
    rm -rf "$TMP_DIR"
  fi
  unset TOKEN URL
}

on_interrupt() {
  printf '\nPrzerwano. aria2 powinno zachować dane do wznowienia.\n' >&2
  exit 130
}

trap cleanup EXIT
trap on_interrupt INT TERM HUP

say() { printf '%s\n' "$*"; }
fail() { printf 'BŁĄD: %s\n' "$*" >&2; exit 1; }

say "Gofile Downloader v$VERSION"
say "Pobieranie przez aria2; test Range i autoryzacji przed zapisem."
say ""

command -v aria2c >/dev/null 2>&1 || fail "Nie znaleziono aria2c. Zainstaluj: brew install aria2"
command -v curl >/dev/null 2>&1 || fail "Nie znaleziono curl."

# URL is supplied by the user from Firefox Network -> Copy URL.
printf 'Wklej bezpośredni adres pobierania Gofile: '
IFS= read -r URL
[ -n "$URL" ] || fail "Nie podano adresu URL."

# Accept Gofile storage hosts only; do not allow arbitrary URLs with an account token.
case "$URL" in
  https://*) ;;
  *) fail "Adres musi zaczynać się od https://." ;;
esac
URL_HOST=\${URL#https://}
URL_HOST=\${URL_HOST%%/*}
case "$URL_HOST" in
  gofile.io|*.gofile.io) ;;
  *) fail "Adres musi prowadzić do domeny gofile.io." ;;
esac
case "$URL" in
  https://*/download/*) ;;
  *) fail "Użyj bezpośredniego adresu /download/ z Network, nie strony /d/." ;;
esac

printf 'Wklej accountToken (wpis będzie ukryty): '
IFS= read -r -s TOKEN
printf '\n'
[ -n "$TOKEN" ] || fail "Nie podano accountToken."
if [[ ! "$TOKEN" =~ ^[A-Za-z0-9._~+/=-]+$ ]]; then
  fail "Token zawiera niedozwolone znaki. Wklej samą wartość accountToken."
fi

# Derive a suggested filename from the URL path (strip any query string).
URL_WITHOUT_QUERY=\${URL%%\?*}
DEFAULT_NAME=\${URL_WITHOUT_QUERY##*/}
[ -n "$DEFAULT_NAME" ] || DEFAULT_NAME="gofile-download.bin"

printf 'Nazwa pliku [%s]: ' "$DEFAULT_NAME"
IFS= read -r OUTPUT_NAME
OUTPUT_NAME=\${OUTPUT_NAME:-$DEFAULT_NAME}
case "$OUTPUT_NAME" in
  ""|"."|".."|*'/'*|*$'\n'*|*$'\r'*) fail "Podaj samą nazwę pliku, bez ukośników." ;;
esac

printf 'Folder docelowy [%s]: ' "$HOME/Downloads"
IFS= read -r TARGET_DIR
TARGET_DIR=\${TARGET_DIR:-$HOME/Downloads}
case "$TARGET_DIR" in
  "~") TARGET_DIR=$HOME ;;
  "~/"*) TARGET_DIR="$HOME/\${TARGET_DIR#\~/}" ;;
esac

mkdir -p "$TARGET_DIR" || fail "Nie można utworzyć folderu: $TARGET_DIR"
TARGET_DIR=$(cd "$TARGET_DIR" 2>/dev/null && pwd -P) || fail "Nie można otworzyć folderu docelowego."
TARGET_PATH="$TARGET_DIR/$OUTPUT_NAME"

if [ -e "$TARGET_PATH" ]; then
  say "Istnieje już plik o tej nazwie:"
  say "  $TARGET_PATH"
  if [ -e "$TARGET_PATH.aria2" ]; then
    say "Obok pliku znajduje się też plik kontrolny aria2."
  else
    say "Nie ma pliku kontrolnego .aria2; może to być częściowy plik z przeglądarki."
  fi
  printf 'Aby świadomie wznowić TEN plik, wpisz RESUME: '
  IFS= read -r CONFIRM_RESUME
  [ "$CONFIRM_RESUME" = "RESUME" ] || fail "Przerwano bez zmian w pliku."
fi

TMP_DIR=$(mktemp -d "\${TMPDIR:-/tmp}/gofile-download.XXXXXX") || fail "Nie można utworzyć katalogu tymczasowego."
chmod 700 "$TMP_DIR" || fail "Nie można zabezpieczyć katalogu tymczasowego."
CURL_CONFIG="$TMP_DIR/curl.conf"
ARIA2_CONFIG="$TMP_DIR/aria2.conf"
HEADERS_FILE="$TMP_DIR/headers.txt"

# curl config keeps the account token out of the visible process arguments.
{
  printf 'header = "Cookie: accountToken=%s"\n' "$TOKEN"
  printf 'header = "Referer: https://gofile.io/"\n'
  printf 'header = "Accept-Encoding: identity"\n'
} > "$CURL_CONFIG"
chmod 600 "$CURL_CONFIG"

say ""
say "Sprawdzam autoryzację oraz obsługę HTTP Range (pobierany jest tylko 1 bajt)..."
HTTP_STATUS=$(curl --config "$CURL_CONFIG" \
  --silent --show-error \
  --connect-timeout 20 --max-time 60 \
  --range 0-0 \
  --dump-header "$HEADERS_FILE" \
  --output /dev/null \
  --write-out '%{http_code}' \
  "$URL")
CURL_STATUS=$?

if [ "$CURL_STATUS" -ne 0 ]; then
  fail "Test curl nie powiódł się (kod curl: $CURL_STATUS). Plik docelowy nie został zmieniony."
fi

CONTENT_RANGE=$(grep -i '^content-range:' "$HEADERS_FILE" | tail -n 1 | tr -d '\r' | sed -E 's/^[^:]*:[[:space:]]*//')
CONTENT_TYPE=$(grep -i '^content-type:' "$HEADERS_FILE" | tail -n 1 | tr -d '\r' | sed -E 's/^[^:]*:[[:space:]]*//')
ACCEPT_RANGES=$(grep -i '^accept-ranges:' "$HEADERS_FILE" | tail -n 1 | tr -d '\r' | sed -E 's/^[^:]*:[[:space:]]*//')

if [ "$HTTP_STATUS" != "206" ]; then
  say "Serwer odpowiedział HTTP $HTTP_STATUS zamiast 206 Partial Content."
  [ -n "$CONTENT_TYPE" ] && say "Content-Type: $CONTENT_TYPE"
  [ -n "$CONTENT_RANGE" ] && say "Content-Range: $CONTENT_RANGE"
  fail "Nie uruchamiam aria2. Sprawdź świeżość URL, token i żądanie z Firefoksa."
fi

case "$CONTENT_RANGE" in
  "bytes 0-0/"[0-9]*) TOTAL_SIZE=\${CONTENT_RANGE##*/} ;;
  *) fail "Serwer zwrócił 206, ale nagłówek Content-Range jest nieoczekiwany: $CONTENT_RANGE" ;;
esac

case "$CONTENT_TYPE" in
  text/html*|application/xhtml+xml*) fail "Serwer zwrócił HTML zamiast pliku. Nie uruchamiam pobierania." ;;
esac

say "Test zakończony powodzeniem: HTTP 206 Partial Content."
[ -n "$ACCEPT_RANGES" ] && say "Accept-Ranges: $ACCEPT_RANGES"
say "Content-Range: $CONTENT_RANGE"
[ -n "$CONTENT_TYPE" ] && say "Content-Type: $CONTENT_TYPE"
say "Rozmiar serwera: $TOTAL_SIZE bajtów"
say ""

# Ask for explicit confirmation before starting a potentially very large transfer.
printf 'Rozpocząć/wznowić pobieranie do:\n  %s\nWpisz START, aby kontynuować: ' "$TARGET_PATH"
IFS= read -r START_CONFIRM
[ "$START_CONFIRM" = "START" ] || fail "Przerwano na żądanie użytkownika."

# Write private aria2 config; the token is not passed as a command-line argument.
{
  printf 'header=Cookie: accountToken=%s\n' "$TOKEN"
  printf 'header=Referer: https://gofile.io/\n'
  printf 'header=Accept-Encoding: identity\n'
} > "$ARIA2_CONFIG"
chmod 600 "$ARIA2_CONFIG"
unset TOKEN

say ""
say "Uruchamiam aria2. Przerwane zadanie można wznowić, uruchamiając skrypt ponownie i podając tę samą nazwę/folder."
say "Aby przerwać bez kasowania danych, użyj Ctrl+C."
say ""

if command -v caffeinate >/dev/null 2>&1; then
  caffeinate -dimsu aria2c \
    --conf-path="$ARIA2_CONFIG" \
    --continue=true \
    --always-resume=true \
    --max-tries=0 \
    --retry-wait=10 \
    --connect-timeout=20 \
    --timeout=60 \
    --file-allocation=none \
    --split=1 \
    --max-connection-per-server=1 \
    --auto-file-renaming=false \
    --allow-overwrite=false \
    --content-disposition=false \
    --summary-interval=30 \
    --console-log-level=notice \
    --dir="$TARGET_DIR" \
    --out="$OUTPUT_NAME" \
    "$URL"
  ARIA2_STATUS=$?
else
  aria2c \
    --conf-path="$ARIA2_CONFIG" \
    --continue=true \
    --always-resume=true \
    --max-tries=0 \
    --retry-wait=10 \
    --connect-timeout=20 \
    --timeout=60 \
    --file-allocation=none \
    --split=1 \
    --max-connection-per-server=1 \
    --auto-file-renaming=false \
    --allow-overwrite=false \
    --content-disposition=false \
    --summary-interval=30 \
    --console-log-level=notice \
    --dir="$TARGET_DIR" \
    --out="$OUTPUT_NAME" \
    "$URL"
  ARIA2_STATUS=$?
fi

if [ "$ARIA2_STATUS" -ne 0 ]; then
  say ""
  say "aria2 zakończyło pracę z kodem $ARIA2_STATUS. Zachowaj plik oraz ewentualny plik .aria2."
  say "Uruchom skrypt ponownie z tym samym URL-em, tokenem, folderem i nazwą, aby wznowić."
  exit "$ARIA2_STATUS"
fi

if [ ! -f "$TARGET_PATH" ]; then
  fail "aria2 zgłosiło zakończenie, ale nie znaleziono pliku: $TARGET_PATH"
fi

FINAL_SIZE=$(wc -c < "$TARGET_PATH" | tr -d '[:space:]')
if [ "$FINAL_SIZE" != "$TOTAL_SIZE" ]; then
  say "aria2 zakończyło zadanie, ale rozmiar lokalny różni się od rozmiaru serwera."
  say "Lokalnie: $FINAL_SIZE bajtów; serwer: $TOTAL_SIZE bajtów."
  say "Zachowuję plik bez zmiany nazwy. Sprawdź go przed użyciem."
  exit 2
fi

say ""
say "Pobieranie zakończone. Rozmiar zgadza się z serwerem: $FINAL_SIZE bajtów."

# If a browser .part file was used as the output name, remove only the .part suffix after success.
if [[ "$OUTPUT_NAME" == *.part ]]; then
  FINAL_NAME=\${OUTPUT_NAME%.part}
  FINAL_PATH="$TARGET_DIR/$FINAL_NAME"
  if [ ! -e "$FINAL_PATH" ]; then
    mv "$TARGET_PATH" "$FINAL_PATH" || fail "Pobranie jest kompletne, ale nie udało się zmienić nazwy pliku."
    say "Zmieniono nazwę pliku na: $FINAL_PATH"
  else
    say "Nie zmieniono końcówki .part, bo plik docelowy już istnieje: $FINAL_PATH"
  fi
fi

say "Uwaga: zgodność rozmiaru nie zastępuje testu sumy kontrolnej ani testu archiwum."
say "Gotowe."

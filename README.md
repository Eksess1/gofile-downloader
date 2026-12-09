# Gofile Downloader

A small interactive macOS shell script that downloads files from [Gofile](https://gofile.io/) with [aria2](https://aria2.github.io/).

It is designed for large downloads where a browser download can be fragile. Before starting a transfer, the script checks the supplied direct download URL and guest/account token with a one-byte HTTP Range request. It starts `aria2` only when the server responds with `206 Partial Content` and a valid `Content-Range` header.

> **Unofficial community utility.** This project is not affiliated with, endorsed by, or supported by Gofile. Use it only for files you are authorized to download, and follow Gofile's terms and applicable law.

## Features

- Interactive prompts for the direct Gofile download URL, `accountToken`, output filename, and destination directory.
- Hidden token input (the token is not echoed in the terminal).
- A preflight request for byte range `0-0`; only one byte is requested during this check.
- Refuses to start if the response is not `206 Partial Content`, if the `Content-Range` header is unexpected, or if the response is HTML.
- Uses `aria2` with one connection per server, automatic retries, and resume support.
- Uses a private temporary directory and restrictive permissions for temporary authentication configuration.
- Uses macOS `caffeinate` while the transfer is running, when available, to prevent system sleep from interrupting the transfer.
- Checks the final downloaded byte count against the total reported by the server.
- Can resume an existing partial file when the same URL, filename, and destination are supplied again.

## Requirements

- macOS
- [Homebrew](https://brew.sh/)
- `aria2`
- `curl` (included with macOS)

Install `aria2` with Homebrew:

```bash
brew install aria2
```

## Installation

1. Download `gofile-download.sh` from this repository and save it in `~/Downloads`.
2. Open Terminal and run:

```bash
mkdir -p "$HOME/bin"
cp "$HOME/Downloads/gofile-download.sh" "$HOME/bin/gofile-download"
chmod 700 "$HOME/bin/gofile-download"
touch "$HOME/.zprofile"
grep -Fqx 'export PATH="$HOME/bin:$PATH"' "$HOME/.zprofile" \
  || printf '\nexport PATH="$HOME/bin:$PATH"\n' >> "$HOME/.zprofile"
source "$HOME/.zprofile"
```

3. Verify that the command is available:

```bash
gofile-download
```

The script checks for `aria2c` and `curl` at startup. No Python, Node.js, or additional runtime is required.

## Usage

Run:

```bash
gofile-download
```

The script asks for the following values:

1. **Direct download URL** — copy the URL of the actual `/download/` request from the browser's Network panel. Do not use the Gofile sharing page URL (for example, `/d/...`).
2. **`accountToken`** — enter the cookie value only, without the `accountToken=` prefix. Input is hidden.
3. **Output filename** — the URL's final path component is suggested by default. You can enter a different filename.
4. **Destination directory** — defaults to `~/Downloads`.
5. **Start confirmation** — type `START` to begin.

The URL must use HTTPS and a `gofile.io` subdomain. The script does not automatically extract a direct URL or cookie from the browser.

### Getting the direct URL and token

In Firefox:

1. Open the Gofile page for the file.
2. Open Developer Tools → **Network**.
3. Start or trigger the download request if needed.
4. Find the `GET` request whose URL points to the file on a Gofile storage host and contains `/download/`.
5. Copy that request's URL.
6. In the request's Cookies or Headers panel, locate the `accountToken` cookie and copy its value.

Browser UI labels may differ slightly by version. Treat the URL as potentially temporary and the token as a secret.

## Resuming a download

If a transfer is interrupted:

1. Run `gofile-download` again.
2. Supply the same direct URL, token, destination directory, and exact output filename.
3. When the script detects the existing file, type `RESUME` to confirm that this is the partial file you intend to continue.
4. Complete the HTTP Range preflight and type `START`.

Do not delete the partial file or its adjacent `.aria2` control file. `aria2` uses the control file for its own resumable tasks.

A direct URL or token may expire. If the preflight fails because the link is stale or authorization is rejected, obtain a fresh direct URL and current token from the same Gofile session, then retry with the same destination filename. The script stops before starting `aria2` when the preflight does not pass.

### Continuing a partial download created by Firefox

This can work when the browser's `.part` file is a sequential partial copy of the same remote file and the server supports byte ranges. To attempt recovery:

1. Keep the Firefox `.part` file unchanged.
2. Run the script and enter the exact existing filename (including `.part`) and its containing directory.
3. Confirm the existing file by typing `RESUME`.
4. Review the preflight result and start only if it identifies the expected file and total size.

After a successful transfer, the script removes the `.part` suffix only if the corresponding final filename does not already exist. **This recovery path is not guaranteed**: the remote object must be identical, the byte offset must match, and Gofile must accept range requests for the current URL/session. Keep a backup of valuable partial data until the completed file has been independently checked.

## Configuration and behavior

The script intentionally favors conservative transfer settings:

- `--split=1` and `--max-connection-per-server=1`: one connection per server.
- `--max-tries=0`: retry indefinitely until manually interrupted or the server rejects the request persistently.
- `--retry-wait=10`: wait ten seconds between retries.
- `--continue=true` and `--always-resume=true`: resume existing partial data, and do not silently restart from byte zero when resuming is unavailable.
- `--file-allocation=none`: avoid preallocating the entire output size.

These settings improve restart behavior but cannot guarantee a faster download. Throughput and availability still depend on Gofile's storage host, network conditions, and any server-side limits.

## Security and privacy

- Treat `accountToken` as a password. Anyone who obtains it may be able to access the associated Gofile session.
- Never paste tokens into issues, pull requests, screenshots, public logs, or chat messages.
- The script prompts for the token without echoing it and writes it briefly to a private temporary configuration file (mode `600`, inside a private temporary directory).
- The temporary directory is removed when the script exits normally or receives a handled interrupt/termination signal. A force-kill or system crash can prevent cleanup; if that happens, inspect and remove only the script's own `gofile-download.*` temporary directory under `$TMPDIR` after confirming no download process is using it.
- The token is passed to the HTTP client through a configuration file rather than a command-line argument. The direct URL may still appear in the `aria2` process arguments and terminal history is avoided because the script reads it interactively.
- Do not use this script on a shared or untrusted Mac account.

## Limitations

- Gofile's endpoints, cookie requirements, and download behavior can change. A successful one-byte preflight does not guarantee that the URL will remain valid for the entire transfer.
- The script requires a `206 Partial Content` response with a parseable `Content-Range`. It intentionally refuses to proceed when the server returns a redirect, HTML page, `200 OK`, or an authorization error.
- The final size comparison detects truncation or a simple length mismatch; it does **not** prove content integrity. If Gofile provides a trusted checksum, verify it. For archives, run an archive integrity test before relying on the extracted files.
- `aria2` retrying indefinitely can continue producing errors if a URL/token expires or the server permanently refuses the request. Stop with `Ctrl+C`, obtain a fresh URL/token, and retry.
- The script is for a single file per invocation. It does not recursively download folders or bypass Gofile access controls, quotas, or limits.

## Troubleshooting

| Symptom | Likely explanation | What to do |
|---|---|---|
| `command not found: aria2c` | aria2 is not installed or is not on `PATH` | Run `brew install aria2`, then open a new Terminal window. |
| HTTP `200` instead of `206` | The request was not treated as a range request, or the endpoint changed | Re-copy the actual `/download/` request and confirm the cookie. Do not force a resume. |
| HTTP `302` or HTML response | The URL points to a sharing page or the request was redirected | Copy the storage-host download URL from the Network panel. |
| HTTP `403` | Token or link may be invalid/expired, or access is restricted | Obtain a current URL and token from the same authorized session. |
| Existing file prompt | A file already exists at the target path | Type `RESUME` only when it is the intended partial file; otherwise choose another filename or directory. |
| Resume is rejected | Server no longer supports/respects the required range, or the remote object changed | Stop; preserve the partial file and `.aria2` file. Do not delete or overwrite them. |
| Download finishes but size differs | Transfer may be incomplete or the server reported a changed size | Keep the file, do not rename/use it yet, and investigate the server response. |

## License

This project is distributed under the MIT License. See [LICENSE](LICENSE).

## Disclaimer

This is an independent utility supplied as-is, without warranty. Gofile is a third-party service; its availability, terms, API, and authentication mechanisms are outside this project's control.

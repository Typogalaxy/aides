# macOS packaging

Run `scripts/macos/package.sh` from a macOS checkout to build an ad-hoc-signed
development disk image in `dist/`. Pull request builds upload the same kind of disk image
as a GitHub Actions artifact. Drag Aides into Applications and open it. Aides
opens the workspace, starts the bundled App Server, and pairs this Mac
automatically.

Build on Apple silicon with Swift 6.2 or later and the Xcode Metal Toolchain.
The DMG ships the MLX runtime, Metal library, and tokenizer resources for the
App Server. From the repository root, verify the built package with:

```sh
bash scripts/macos/verify-mlx-dmg.sh dist/Aides-0.1.0-arm64-development.dmg
```

This copies the signed app into a temporary directory, verifies its signature
and bundled MLX resources, and runs a model-free Metal check. GitHub Actions
runs these checks without downloading model weights. On a GitHub-hosted runner
without a Metal device, the package signature and MLX resources are still verified.

For a local offline acceptance run, point `AIDES_VERIFY_MODEL_CACHE` at an
existing App Server cache containing the verified `qwen2.5-0.5b-instruct-4bit`
and `qwen2.5-vl-3b-instruct-4bit` snapshots. The script copies those snapshots
into its own workspace and tests text, vision, streaming, cancellation, and
workspace upgrade with external networking denied.

Aides builds without a Sparkle feed check the latest stable GitHub Release in
`Typogalaxy/aides` at startup and every six hours. Publish a higher three-part
version tag and attach a matching `Aides-<version>-<architecture>.dmg` or
`Aides-<version>-<architecture>-development.dmg`. When Aides detects an update,
its sidebar button opens the Release page for downloading and installing the
DMG. **Settings → Application** also offers a manual check. This works with
ad-hoc-signed DMGs and requires no appcast or Developer ID.

The app includes `AidesServer` and a per-user launch agent helper. A local
server keeps running after the desktop window closes. After updating the host
Mac, restart the background service once active work reaches a safe stopping
point so it loads the new executable. Use **Settings → Server & Devices** to
view the active server and switch this Mac to client mode. A Mac in client mode
keeps its local App Server disabled across restarts.

## Cloud Models preview

Run `scripts/macos/preview.sh` from a macOS checkout to build and open the
`Aides Preview` window at Settings → Models → Cloud Providers. Once built,
reopen it with `open "/private/tmp/aides-cloud-preview/Aides Preview.app"`.
The temporary bundle has a different application ID and includes no server
binary or launcher. Its sample connections and models are in memory. Any
non-secret text of at least four characters serves as a preview key.

In the production app, add or replace a connection in Cloud Providers, then
enable the desired billing method for each provider. Aides keeps existing
model selections so a route change can prompt for a new selection. Qwen Token
Plan uses the documented Singapore endpoint and is restricted to direct,
interactive conversations. The ordinary Qwen API key uses the international
Model Studio endpoint. The current MiniMax integration uses the international
API and the official M Plan text model catalogue.

## App icon

The editable artwork is `Resources/AppIcon.svg` and the multi-size macOS
asset is `Resources/AppIcon.icns`. Packaging copies the ICNS into
`Aides.app/Contents/Resources`. macOS locates it through the
`CFBundleIconFile` key in the app bundle's `Info.plist`.

Existing Codex CLI and Claude Code model records are retained for historical
work. Connect OpenAI or Anthropic directly in Cloud Providers for new work.

## Connect another Mac privately

Aides listens on `127.0.0.1:8317` by default. On the server Mac itself, connect
using `http://127.0.0.1:8317`. For a second Mac, keep that listener on loopback
and put an HTTPS reverse proxy on a private network. Both Macs must be on that
network, and the second Mac needs its own Aides pairing code.

If you already use Tailscale, enable its HTTPS certificates and use
[Tailscale Serve](https://tailscale.com/docs/reference/tailscale-cli/serve) on
the server Mac:

```sh
tailscale serve --bg 8317
tailscale serve status
```

On the client Mac, go to **Settings → Server & Devices**, enter the printed
`https://…ts.net` address, and pair with a fresh code from the server. Moving
from an existing workspace on that Mac to the remote server requires confirming
permanent deletion of that Mac's workspace. Aides deletes local workspace data only
after the remote server is verified and retains the files in linked external
folders. Limit access with your tailnet
rules. Keep Aides private with Serve and use `tailscale serve --https=443 off`
to turn off this HTTPS proxy when done. A reverse proxy you already manage
also works if it exposes trusted HTTPS only on your private network and
forwards requests to the same loopback listener.

## Signed releases

Configure a protected GitHub Actions environment named `macos-release`. It
should allow only trusted release tags. Give the environment these secrets:

| Secret | Contents |
| --- | --- |
| `AIDES_DEVELOPER_ID_P12` | Base64-encoded Developer ID Application certificate and private key exported as a password-protected PKCS#12 file |
| `AIDES_DEVELOPER_ID_PASSWORD` | Password for that PKCS#12 export |
| `AIDES_NOTARY_P8` | Base64-encoded App Store Connect team API key file used by the Apple notary service |
| `AIDES_SPARKLE_PRIVATE_KEY` | Sparkle EdDSA private key exported using Sparkle's `generate_keys` tool |

Set these environment variables under GitHub's Variables tab:

| Variable | Contents |
| --- | --- |
| `AIDES_CODESIGN_IDENTITY` | Developer ID Application certificate name |
| `AIDES_NOTARY_KEY_ID` | App Store Connect team API key ID |
| `AIDES_NOTARY_ISSUER` | App Store Connect issuer ID |
| `AIDES_UPDATE_PUBLIC_KEY` | Public EdDSA key from the same Sparkle key pair |

Use a stable tag such as `v0.1.0` on a commit already merged into the default
branch. The workflow builds both products, bundles Sparkle, signs the
disk image, notarizes and staples it, then publishes the disk image,
`appcast.xml`, and `SHA256SUMS.txt` together. The public appcast links to the
exact versioned DMG. Keep the Sparkle signing key stable across releases so
installed apps can verify future updates. The workflow assigns the stable
update feed to the latest public GitHub Release. Publish stable tags in version
order.

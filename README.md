# ToT

Automated Android `arm64-v8a` builder for **ToT** (`io.github.gittuyn.tot`), built directly from clean upstream [FlClash](https://github.com/chen08209/FlClash) release tags with independent branding and signing.

## How it works

- **No long-lived fork merges**: Every build checks out the exact upstream `chen08209/FlClash` stable release tag, reads pinned toolchain versions (`Flutter`, `Go`, `NDK`, `CA_BUNDLE`) dynamically from upstream's `.github/workflows/build.yaml`, and applies the ToT overlay (`overlay/`) and branding patch (`scripts/apply-tot-branding.py`).
- **Automated cloud builds**: `.github/workflows/tot-android.yml` checks daily via `schedule` (and supports manual `workflow_dispatch` with optional `upstream_tag` / `force_rebuild`). Because this is a public repository, standard GitHub-hosted Linux runners do not consume private-repo Actions minutes.
- **Clean upstream source mirror**: [gittuyn/FlClash](https://github.com/gittuyn/FlClash) is kept as a clean sync of upstream `chen08209/FlClash`.

## Required GitHub Actions Secrets

Configure the following secrets in this repository:

- `KEYSTORE`: Base64-encoded PKCS12/JKS keystore (`tot-release.jks`)
- `KEY_ALIAS`: Key alias inside the keystore
- `STORE_PASSWORD`: Keystore password
- `KEY_PASSWORD`: Key password

Optional repository variable:

- `SIGNING_CERT_SHA256`: Expected V2 signer certificate SHA-256 hex digest (defaults to the current ToT release certificate).

## Local build fallback

If GitHub Actions is ever unavailable or quota-limited, build locally using the clean FlClash checkout and your local signing backup:

### Prerequisites

- `git`, `python3`, `java` (JDK 17)
- `flutter` / `dart`, `go`, `rustup` / `cargo`
- Android SDK (`ANDROID_HOME`) + NDK (`ANDROID_NDK_HOME`)

### Windows (PowerShell)

```powershell
.\scripts\build-local.ps1 -FlClashDir "D:\BaiduSyncdisk\DSH\TOT\FlClash" -SigningDir "D:\BaiduSyncdisk\DSH\ToT-signing"
# Or pin a specific upstream tag:
.\scripts\build-local.ps1 -Tag v0.9.7
```

### Linux / macOS / WSL

```bash
FLCLASH_DIR=../FlClash SIGNING_DIR=/path/to/ToT-signing ./scripts/build-local.sh
# Or pin a specific upstream tag:
FLCLASH_DIR=../FlClash SIGNING_DIR=/path/to/ToT-signing ./scripts/build-local.sh v0.9.7
```

The signed APK and `SHA256SUMS.txt` are written to `dist/`.

## License

This repository follows the upstream [FlClash](https://github.com/chen08209/FlClash) license: **GNU General Public License v3.0** (`LICENSE`).

# Security and privacy

Send sensitive reports privately to the maintainer, TechJuicelab. Include
the version or commit and steps to reproduce. Keep credentials, audio
samples and personal device details out of public issues.

## Permissions and data

- HomeSounds Sync requests macOS System Audio Recording permission for a
  Core Audio process tap targeting Apple Music. The app handles samples in
  memory and sends them to local outputs and, when enabled, an OwnTone FIFO.
  The project does not save audio recordings.
- Auto tune requests microphone access only when you start a measurement.
  Test tones and Music run up to four bounded rounds, about 9 or 15 seconds
  each. Capture buffers are capped at 10 or 16 seconds per round. Quick runs
  one tone sequence. Music mode separates the output paths in the app without
  changing volume preferences, and compares a mono reference with the mic.
  Microphone samples are processed in memory, never played, written to disk
  or transmitted. The verified delay is stored in local preferences.
- The optional Music output check requests Automation consent. It reads the
  current AirPlay selection and matches device types by address in memory. It does not change Music's output devices.
- Preferences are stored locally. Treat device names and diagnostics as
  private when sharing bug reports.

## Local services

- OwnTone is a separate, per-user login service. The installer prepares a
  dedicated configuration from the pinned upstream template, aborts on
  unexpected settings and restricts the web API to 127.0.0.1 on port 3689.
  It pins the WebSocket listener to lo0 on port 3688, disables cross-origin
  API access and MPD, and checks the service's listening addresses and
  API response after registration. The installer stops the service if
  those checks fail. The API trusts localhost, so other processes on this
  Mac may be able to control it.
- AirPlay discovery and speaker traffic require LAN connectivity. OwnTone
  29.4 shares a bind setting across management and speaker services.
  `tools/prepare_owntone.py` restores the upstream network default for
  AirPlay and RAOP UDP timing/control sockets and the PTP clock service.
  This allows speaker timing packets on network interfaces. Use a trusted
  network. HomeSounds Sync leaves upstream pairing and PIN checks intact.
- The installer validates SHA-256 hashes of OwnTone and libinotify-kqueue.
  It stores configuration backups in `~/owntone_data/backup.*`. These
  backups may contain sensitive custom settings. Keep them private.
- Sparkle-enabled builds check the repository's appcast and fetch update
  assets from GitHub. The embedded public key verifies update signatures.
  Only supply a separately verified framework via `SPARKLE_DIR`.
  See [release instructions](RELEASE.md) for signing and notarization.

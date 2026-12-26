# Contributing

Reports of working device combinations, reproducible issues and patches
are welcome. Please mention macOS, speaker model, firmware, audio route and
HomeSounds Sync version. Omit private device names and network addresses.

## Local development

Use macOS 15 or later and Swift 6 with the Xcode Command Line Tools.

```bash
swift build -c release
bash Tests/run.sh
HSS_OFFLINE=1 CODESIGN_IDENTITY=- ./build.sh
```

The last command creates a local app bundle. It does not install the app
or start a service. See [release instructions](RELEASE.md) for packaging,
installation, optional Sparkle and the separate OwnTone backend.

The offline tests use synthetic audio and fixtures. They do not establish
hardware compatibility. Call out separately any actual listening, pairing,
speaker reconnection, recording permissions and OS versions tested.
For installer changes also check `bash Tests/packaging.sh` and run ShellCheck.

## Code conventions

- Follow nearby Swift naming and formatting.
- Keep render and capture callbacks free of allocations, locks and file I/O.
- Provide English and Korean user-facing text and accessible labels.
- Include a regression test when fixing playback or routing behavior.
- Check `git diff --check` before submitting.

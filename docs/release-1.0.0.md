# braw-pack 1.0.0

braw-pack 1.0.0 is the first stable release. The archive format, the command line and
the app are unchanged from 0.5.0 apart from the points below.

## Signed and notarized Mac downloads

The macOS downloads (Apple Silicon and Intel) are now signed with a Developer ID
certificate and notarized by Apple. They open without the "Apple could not verify"
warning, and the `xattr` step from earlier releases is no longer needed.

- The app carries a stapled notarization ticket. The separate `braw-pack` and
  `ffmpeg` for terminal use are notarized in the same submission; Gatekeeper
  checks them online.
- Every executable uses the hardened runtime. The signed ffmpeg still applies the
  macOS allocator setting that keeps its memory low: a 12K clip packed on an Apple
  Silicon Mac stayed under 8 GB.
- macOS downloads are no longer labelled beta. The Mac instructions are now
  [docs/macos.md](macos.md).

Windows and Linux downloads are not code-signed; Windows SmartScreen may still ask
for confirmation the first time the app is started.

## Progress bar during the full analysis

When the first look at a clip shows it needs colour scaling, as 12K clips do,
packing analyses every frame before compressing. The app's progress bar used to
keep "Analysing" at 3–4% of the job and then speed up once compressing began. It
now gives that pass its share of the rest of the bar, so progress is steady.
Clips that need no colour scaling show the same bar as before.

## Compatibility

Archives made by every earlier release are read as before; the archive format is
unchanged. The command line's commands, options, exit codes and the
`.braw.mkv` name are unchanged. Keep original footage until rebuilt output has
been checked.

## Known limitations

- A full-length 17K archive has been made and verified on an 8 GB NVIDIA card,
  but one earlier attempt failed its check while other work shared the GPU and
  memory. A full-length 17K rebuild and the app with 17K footage have not been
  tried. See [docs/braw-v5-17k.md](braw-v5-17k.md).
- macOS 12 Monterey, the oldest supported version, has not been tried on a real
  Mac.

## Publication

Merge the release changes into main before tagging v1.0.0. Take the macOS
downloads from the "macOS beta" Actions run of that merged main commit (not from
the release pull request's run) and check that both jobs report `Accepted` and
`source=Notarized Developer ID`. Build the Windows and Linux packages locally from
the same commit. Publish matching Windows, Linux and macOS downloads with
checksums and the corresponding FFmpeg/x265 sources, as a normal release (not a
prerelease), with exactly the file names the README's download table links to
(`braw-pack-1.0.0-<os>-<arch>`); later releases update that table's version.
Afterwards refresh `dist/stage` with `bash build/package.sh windows`
(without `STAGE`) so local tools use 1.0.0.

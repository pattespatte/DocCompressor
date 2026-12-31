# DocCompressor

Native macOS app for compressing Microsoft Office documents — **DOCX**, **PPTX** and **XLSX**. Drop a file, get a smaller one that looks exactly the same.

## Screenshot

![DocCompressor window with a document compressed](assets/example-view.webp)

## What it does

Office files are ZIP archives, and most of their bulk is usually embedded photos. DocCompressor extracts the archive, resizes and re-compresses the images, removes media that is no longer referenced (plus embedded fonts and OLE objects you ask it to strip), and repacks the file with maximum ZIP compression — so the document opens in Word, PowerPoint and Excel exactly as before, only smaller. The original file's modification date is preserved.

Nothing is written until you confirm: the app shows a preview with estimated savings per file, and each row has its own Apply and Discard buttons. In the GUI the source file is only replaced (or an `--optimized` copy written, your choice in Settings) after you press Apply.

## Install with Homebrew

```
brew tap pattespatte/tap
brew install --cask doccompressor
xattr -cr /Applications/DocCompressor.app
```

The last line is a required one-time Gatekeeper fix: the app is ad-hoc signed and not notarised (notarisation requires an Apple Developer Program membership), so macOS attaches its quarantine flag to the app — on recent macOS versions even when installed through Homebrew. Launching with the flag set gets blocked by Gatekeeper, and the newest macOS versions can delete the app outright, so run the `xattr` line right after installing, before the first launch.

The cask automatically installs the small [`pngquant`](https://pngquant.org) formula, which the app uses for much smaller PNGs (see [Optional tools](#optional-tools)).

## Install without Homebrew

Download the latest `DocCompressor-<version>-macos.zip` from [GitHub Releases](https://github.com/pattespatte/DocCompressor/releases), unzip it, and drag `DocCompressor.app` into `/Applications`. On first launch macOS blocks the app once: right-click DocCompressor.app, choose **Open**, then click Open in the dialog. On macOS Sequoia and Tahoe the right-click → **Open** route may not get past the warning on the first try; in that case open **System Settings → Privacy & Security**, scroll down to the message about DocCompressor being blocked, and click **Open Anyway**, or run `xattr -cr /Applications/DocCompressor.app` in Terminal. After that it launches normally like any other app.

Requires macOS 13 (Ventura) or later. The released binary is universal (Apple Silicon and Intel).

## Use

- **"Open With" from Finder** — right-click any `.docx`, `.pptx` or `.xlsx` file → Open With → DocCompressor. The app registers as an Alternate handler, so the original app stays the default.
- **Drag & drop** — launch the app and drop files (or folders, scanned recursively) onto the window.
- **Command line** — the same binary is a CLI:

```
DocCompressor <file> [options]

Options:
  --replace          Replace original file (default: create *--optimized copy)
  --max-width N      Max image width (default: 1920)
  --max-height N     Max image height (default: 1920)
  --quality N        JPEG quality 1-100 (default: 85)
  --no-png-convert   Keep PNG as PNG
  --keep-unused      Keep unused media
  --keep-fonts       Keep embedded fonts
  --keep-ole         Keep OLE objects
  --no-strip-meta    Keep image metadata
  --keep-thumbnail   Keep thumbnail uncompressed
  --verbose          Print detailed progress
  --check-deps       Check external tools and exit
  --help             Show help
```

`--replace` is the only mode that overwrites the source file in place — without it the CLI writes a `*--optimized` copy. `--check-deps` prints the status of every external tool with install instructions for the missing ones (exit code 1 if a required tool is missing). When installed via the cask, `doccompressor` on your `PATH` points at the app's binary.

## Optional tools

The app works without any external tools — it always falls back to the built-in CoreImage/ImageIO encoders. Two small Homebrew formulas make it noticeably better:

| Tool | What it improves | Install |
|------|------------------|---------|
| `pngquant` | Much smaller PNGs (256-colour quantisation with a quality floor) | `brew install pngquant` |
| ImageMagick (`magick`) | Smaller JPEGs (libjpeg chroma subsampling and optimised Huffman tables) | `brew install imagemagick` |

`pngquant` ships with the Homebrew cask automatically. If something is missing, the app shows a banner with a Copy button for the install command, the Settings window has a Dependencies tab with the same status, and `DocCompressor --check-deps` reports it in the terminal.

## Settings

The Settings window (⌘,) has a General tab for max image dimensions, JPEG quality, the optimisation toggles and the output mode (replace source vs. write an `--optimized` copy), and a Dependencies tab showing every external tool with its resolved path or install command.

## Build from source

Requires Xcode Command Line Tools (`xcode-select --install`). From the repository root:

```
swift test             # run the unit tests
./scripts/build.sh     # tests, universal release build, app bundle at dist/DocCompressor.app
                       # (generates the app icon from Resources/AppIcon.svg if missing)
make app               # same as scripts/build.sh
make install           # build and copy to /Applications
```

`scripts/build.sh --single-arch` builds for the host architecture only (faster, fine for local testing). `scripts/make-demo-doc.sh` generates `samples/demo.docx`, a synthetic document with three large photos to try the app on.

## How it works

1. **Extracts** the Office archive with the system `unzip`
2. **Processes images** in the media folder — resize (CoreImage Lanczos), re-compress, and optionally convert opaque PNGs to JPEG (transparency and UI assets like icons/logos are kept as PNG)
3. **Removes** unused media, embedded fonts and OLE objects
4. **Updates** the XML references for converted images
5. **Repacks** with the system `zip` at maximum compression (`-9 -D -X`)
6. **Restores** the original modification date

A hard size guard never lets an image be replaced with a larger version of itself, so a document can never come out bigger than it went in.

Format-specific paths:

| Format | Media | Fonts | Embeddings |
|--------|-------|-------|------------|
| DOCX   | `word/media/` | `word/fonts/` | `word/embeddings/` |
| PPTX   | `ppt/media/` | `ppt/fonts/` | `ppt/embeddings/` |
| XLSX   | `xl/media/` | — | — |

## Limitations

- The app rewrites documents; always keep your originals (Time Machine or git) — especially when using `--replace`. The GUI preview makes this safe by default, but it is still a rewriter, not a viewer.
- Only `.docx`, `.pptx` and `.xlsx` (Open XML) are supported — not the old `.doc`/`.ppt`/`.xls` binary formats.
- Resizing large images changes their pixel dimensions. Visual content is preserved, but if you need pixel-exact originals, turn the dimension limits up or off in Settings.
- Not notarised and not App-Store distributed; see the install notes above.

## Releasing

Releases are built by [.github/workflows/release.yml](.github/workflows/release.yml): pushing a `v*` tag runs the tests, builds the universal app on a GitHub runner, and publishes the zip as a GitHub Release. After a release, `scripts/update-tap.sh <version>` bumps the [`pattespatte/tap`](https://github.com/pattespatte/homebrew-tap) Homebrew cask.

## License

[MIT](LICENSE)

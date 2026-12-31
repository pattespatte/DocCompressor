# DocCompressor

- macOS app compressing DOCX/PPTX/XLSX without changing anything visually
- Run from the repository root:

```bash
make app | make install | make test   # build .app (ad-hoc signed), install, test
swift test                             # Swift Testing (@Suite/@Test)
./scripts/build.sh --release --no-open | --single-arch | --help
```

## Conventions

- Swift 5.9, no SPM deps — Foundation, CoreImage, ImageIO, UniformTypeIdentifiers only
- All defaults in `CompressionSettings.default`; CLI + Settings UI override same instance
- CLI: `enum CLI` w/ `static func run() -> Never` in `App.swift`
- ZIP: system `zip`/`unzip` via `Process`, flags `-9 -D -X`
- Images: CoreImage Lanczos + ImageIO JPEG; `magick` (ImageMagick) and `pngquant` optional with CoreImage fallback
- External tools: resolve via `ToolLocator`/`ExternalTool` (Core/ExternalTool.swift) — never hardcode binary lookups elsewhere; ImageMagick's binary is `magick`, its formula is `imagemagick`
- Detection: `FormatDetector.detect(filePath:)` → `DocumentFormat?`
- `{Docx,Pptx,Xlsx}Processor` conform to `CompressionPipeline`; shared: `ZipHelper`, `ImageProcessor`, `XmlHandler` — no duplication
- `XmlHandler.removeFontReferences(in:prefix:)` is format-prefix-aware
- Smart PNG: keep PNG if filename has icon/logo/button/transparent/diagram/screenshot/chart
- Hard invariant: a re-encoded image ≥ its original is always discarded — a document must never come out larger than it went in

## Platform

- macOS 13+, SwiftUI; bundle ID `net.wastlund.DocCompressor`
- Dual-mode: GUI as `.app`, CLI with file args (`CLI.isCLILaunch` skips Apple launch arguments)
- Pipeline: extract → process images → remove unused → update XML → repack

## CLI

```bash
DocCompressor <file> [--replace --quality N --max-width N --max-height N
  --no-png-convert --keep-unused --keep-fonts --keep-ole
  --no-strip-meta --keep-thumbnail --verbose --check-deps]
```

## Structure

- `Sources/DocCompressor/`: `App.swift` (@main + CLI), `AppDelegate.swift`, `Core/`, `Models/`, `Views/`
- Tests: `Tests/DocCompressorTests/`
- App icon: edit `Resources/AppIcon.svg` (Illustrator), regenerate with `scripts/make-icon-from-svg.sh` (`*.icns` is gitignored)

## Releasing

1. Bump `CFBundleShortVersionString` in `Resources/Info.plist`
2. Commit, tag `vX.Y.Z`, push the tag — CI builds and publishes the release
3. Run `scripts/update-tap.sh <version>` to bump the `pattespatte/tap` Homebrew cask (prints a diff; never commits)

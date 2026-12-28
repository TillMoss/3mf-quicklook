# 3MF Quick Look

Previews for `.3mf` files in the macOS Finder: real thumbnails instead of the generic icon, and an interactive 3D preview when you press the space bar. Free and open source.

## Features

- **Thumbnails** in Finder windows. If the file already contains a picture (Bambu Studio, OrcaSlicer, MakerWorld), that picture is used; otherwise the model is rendered from its geometry.
- **3D preview** with the space bar: rotate and zoom the model with the mouse or trackpad. Dimensions and triangle count are shown at the bottom.
- **Colors**: filaments assigned per object or per part in Bambu Studio / OrcaSlicer projects, plus standard 3MF colors (`basematerials`, `colorgroup`). Per-triangle multicolor painting is approximated.
- No external dependencies: Swift, SceneKit and a built-in ZIP/XML reader.

## Install

1. Download `3MF-Quick-Look.dmg` from the [Releases](../../releases/latest) page and double-click it.
2. Drag **3MF Quick Look** onto the **Applications** folder in the window that opens.
3. Open the app once from the Applications folder: this registers the extensions. You can then close it.
4. If previews do not appear, enable the two extensions in *System Settings → General → Login Items & Extensions → Quick Look*.

The app is signed but not notarized by Apple, so macOS may block it the first time. If that happens, go to *System Settings → Privacy & Security* and choose *Open Anyway*.

Requires macOS 13 or later.

## Known limits

- The extensions are bound to the `com.bambulab.3mf` type, which macOS assigns to `.3mf` files when Bambu Studio is installed (the app also declares it on its own if Bambu Studio is missing). If another program registers a different type for `.3mf`, add it to `QLSupportedContentTypes` in `project.yml`.
- Very large models are not rendered: more than 400 MB of model XML or 6 million triangles for thumbnails, 1.5 GB or 30 million triangles for the preview.
- The app's own window and labels are in Italian.

## Build from source

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
xcodegen generate
xcodebuild -project ThreeMFQuickLook.xcodeproj -scheme ThreeMFQuickLook -configuration Release build
```

In `project.yml`, replace `DEVELOPMENT_TEAM` and `CODE_SIGN_IDENTITY` with your own (or use `CODE_SIGN_IDENTITY: "-"` for local ad-hoc signing).

## License

MIT — see [LICENSE](LICENSE).

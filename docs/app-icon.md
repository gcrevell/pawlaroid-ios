# App icon

A purple paw print in the center frame of a vertical film strip, with an upload arrow cut into its pad. The paw is tilted 12° counterclockwise and the arrow stays upright.

- Purple: `#AE50FE`, `accent.primary` in the theme.
- Background: a vertical gradient from `#232325` to `#08080A`, the near-black gray iOS uses for dark-mode icons.

[`app-icon.svg`](app-icon.svg) is the source. Render it at 1024 × 1024 to get `Pawlaroid/Assets.xcassets/AppIcon.appiconset/AppIcon.png`, a full-bleed square with no rounded corners and no alpha:

```sh
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless \
  --hide-scrollbars --window-size=1024,1024 \
  --screenshot="$PWD/Pawlaroid/Assets.xcassets/AppIcon.appiconset/AppIcon.png" \
  "file://$PWD/docs/app-icon.svg"
```

## Dev icon

`scripts/run-on-phone` builds with `AppIconDev`, the same icon in orange: `#FF580C`, `accent.secondary` in the theme, which it uses for debug states. Render it from the same source:

```sh
mkdir -p build
sed 's/#AE50FE/#FF580C/g' docs/app-icon.svg > build/app-icon-dev.svg
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless \
  --hide-scrollbars --window-size=1024,1024 \
  --screenshot="$PWD/Pawlaroid/Assets.xcassets/AppIconDev.appiconset/AppIconDev.png" \
  "file://$PWD/build/app-icon-dev.svg"
```

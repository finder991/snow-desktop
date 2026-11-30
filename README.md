# snow-desktop

Snow for the macOS desktop. It falls behind your windows, piles up on top of them and along the bottom of the screen, and you can brush it away with the cursor.

## What it does

- Snow falls over the wallpaper and behind app windows.
- It settles on the top edge of windows, including windows maximized up to the menu bar.
- A drift slowly builds up along the bottom of the screen.
- Move the cursor through a drift to sweep it away.
- Drag a window quickly and the snow falls off it.
- Weather changes on its own over about 20 minutes, from light snow to a blizzard with blowing snow. You can also pick it by hand.
- Rendering is done with SpriteKit on the GPU. No Dock icon.

## Install

Tested on macOS 27. You need the Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/finder991/snow-desktop.git
cd snow-desktop
./install.sh
```

The script builds the app into `~/Library/Application Support/Snow` and adds a LaunchAgent so it starts at login.

## Usage

Click the ❄ icon in the menu bar:

- **Weather**: Auto, Light snow, Snowfall, Blizzard
- **Shake off snow**: clears the snow from all windows
- **Quit**: stops until the next login

## Uninstall

```bash
./uninstall.sh
```

## Notes

- Window positions come from `CGWindowListCopyWindowInfo`, so no Screen Recording permission is needed.
- CPU use on a MacBook Air is around 25% in normal snow and up to about 50% during a blizzard.

## License

MIT, see [LICENSE](LICENSE).

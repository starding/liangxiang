# Liangxiang 亮相

English · [中文](README.zh-CN.md)

Bring your macOS Dock icons to life. They stir in place when you pause on them. Stay for a second, and they jump out as thin sheets of glass and put on a full show.

*Liangxiang* (亮相) is the moment in Chinese opera when a performer strikes a pose for the audience.

[![Demo](media/demo.en.webp)](media/demo.en.mp4)

[Full video](media/demo.en.mp4). It was recorded with the app's own animation code in a mock Dock, using sample status data.

## Stay longer, see more

| Pointer | Icon |
|---|---|
| Passes over | Stays still |
| Pauses | The glyph moves inside its icon, with no card |
| Rests for 1 second | It crouches, jumps out, performs and introduces itself, at most once every 10 minutes per app |
| Press ⌥ | The full show, any time |
| Clicks or leaves | It dives back into its icon |

The everyday move comes from the icon's shape, with nothing to configure per app: paired dots blink, two-tone seams flap like wings, bars on a shared baseline grow, symmetric shapes turn, and lopsided ones wag their tails.

The pointer drives it. The picture leans the way you came in, moves more the faster you go, and rests when you rest. Slide across an icon to flick a wheel, raise the bars under the pointer, or make a pair of eyes follow you.

These small moves also show how the app is doing. One that is not running moves at half speed, one with high CPU use cannot hold still, and one with more items waiting than last time hops.

Both times are adjustable, in seconds:

```bash
defaults write local.liangxiang dwell -float 1.5
defaults write local.liangxiang rest -float 1800
```

Apps with their own Dock tile plug-in can swap their icon. Liangxiang looks up the current one in the app's own settings, and performs only on ⌥ if it cannot tell. Stacks, Calendar and Clock also perform only on ⌥, because the Dock draws the files, the date or the time inside them.

If Reduce Motion is on in System Settings, the icons stay still, and the full show simply fades in and out.

On macOS 26 and later, the glyph, its card and its props are Liquid Glass, so their colors shift a little with whatever is behind them. On macOS 14 and 15, or with Reduce Transparency on, the card is solid and the glyph is opaque.

## What the full show means

**What the app does:** Slack bursts apart and reassembles, the whale spouts, the Trash eats files, Antigravity floats and flips. Other icons pull out the things they look after.

**How it is doing**, from real data on your Mac:

| State | Move |
|---|---|
| Not running | Performs, then dozes off with a trail of Zs |
| Not opened for two weeks | Shakes off a layer of dust |
| High CPU use | Moves faster and steams |
| N items waiting | Drops N beads (up to 8) and keeps hopping at you |

## Install

You need macOS 14 or later, and Xcode 16 or later or the matching command line tools. The glass needs Xcode 26 or later.

```bash
git clone https://github.com/starding/liangxiang.git
cd liangxiang
./build.sh
ditto build/Liangxiang.app ~/Applications/Liangxiang.app
open ~/Applications/Liangxiang.app
```

On first launch, follow the window to turn on Liangxiang under System Settings → Privacy & Security → Accessibility. The app uses this to tell which Dock icon you are hovering. It makes no network requests.

It runs in the background with no Dock or menu bar icon. To pause or quit it, or to open it at login, open the app again.

Builds are ad-hoc signed by default, so you need to grant access again after you rebuild and replace the app.

The app is in Chinese on a Chinese system and in English everywhere else. To choose for this app only, go to System Settings → General → Language & Region → Applications.

## Change the lines and moves

Put these files in `~/Library/Application Support/Liangxiang/`. Changes apply on the next hover. Keys are bundle IDs.

`intros.en.json` holds the English lines, `intros.json` the Chinese ones:

```json
{ "com.apple.finder": "I keep all your files. Lost something? Ask me." }
```

`acts.json` holds the moves, written as a move followed by up to three props. A prop is an [SF Symbols](https://developer.apple.com/sf-symbols/) name or a few letters:

```json
{ "com.apple.finder": "plain doc.fill folder.fill photo.fill" }
```

| Move | Effect | Move | Effect |
|---|---|---|---|
| `plain` | Hops | `grow` | Parts grow one by one |
| `windmill` | Spins like a windmill | `steps` | Parts hop in turn |
| `spout` | Spouts water | `clones` | Splits into copies |
| `float` | Goes weightless | `beat` | Beats like a heart |
| `burst` | Parts scatter and regroup | `swallow` | Eats the props |

## How it works

Everything on screen is computed fresh for each frame, so one move flows into the next without a cut.

- `Sculptor.swift` finds the background plate from the icon's edge inward, cuts out the glyph and fills in the plate. Icons that cannot be separated cleanly come out whole.
- `Relief.swift` turns the pieces into textures: their colors, and the distance from every pixel to the nearest outline.
- `Instinct.swift` splits the glyph into connected parts, and reads color regions, seams, symmetry and balance to pick the everyday move.
- `Spirit.swift` is the everyday physics: springs, friction and detents pushed by the pointer. It stops refreshing once everything is still.
- `Motion.swift` defines the full show as a function from time to pose, with gravity, squash and stretch, and landing aftershocks. `Props.swift` does the same for the beads, water, steam and props.
- `Shader.swift` and `Painter.swift` draw it all in Metal. Inside its icon, the glyph is a thin tile lit from above. Outside, it is a sheet of tinted glass, ray marched from the distance textures: its rim catches the light, its lower half lets the background through, and its shadow keeps its color, all of it turning with the glyph.
- `Glass.swift` puts the system's Liquid Glass behind the glyph, and builds the card and the droplets that carry the props from it. The card grows out of the Dock's own name label.
- `Show.swift` runs one performance from start to finish. `Stage.swift` puts it on the icon and follows the Dock when it slides.
- `Dock.swift` watches the Dock's selected item through the Accessibility API.
- `icon/AppIcon.icon` is the app icon. Open it in Icon Composer to change it, then compile it with the command in `build.sh`.

To look at the drawing without hovering, run the app binary with `--help` for a list of commands that render moves to an image.

## License

[MIT](LICENSE). App icons and names shown in the demo belong to their owners. This project is not affiliated with them.

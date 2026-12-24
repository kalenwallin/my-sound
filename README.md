![MySound cover art](.github/readme/cover.png)

# MySound

Set the volume of each app on your Mac. MySound is a small remake of [SoundSource](https://rogueamoeba.com/soundsource/) with only the parts I use.

![The MySound window and menu bar panel](.github/readme/screenshots.png)

- Change the volume of any app, or mute it
- Pin apps to the top of the list
- Change the volume and device of the output, input and sound effects
- Use it from the menu bar or in a window

## Set up

You need macOS 14.4 or newer, and Xcode to build it.

```sh
./build.sh
```

This installs MySound in /Applications and opens it at login. It signs with your Apple Development certificate if there is one. If you have several, put `SIGN_IDENTITY=<hash>` in `signing.local`.

The first time you change an app, macOS asks to let MySound record system audio. Changing the volume of an app depends on it. MySound doesn't save or send any audio.

Quit SoundSource and similar apps first, so two apps aren't changing the same sound.

## Using it

Click the faders in the menu bar, or open MySound from Applications to get a window. It is only in the Dock while the window is open.

Apps are listed once they play something, and stay until they quit. **Add App** pins one that hasn't played yet. Volumes, mutes and pins are remembered.

## How it works

- macOS has no volume setting for each app. MySound silences the app with a [Core Audio tap](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps) and plays its sound again at the volume you chose. There is no driver to install.
- Apps at 100% are left alone.
- Playing keeps a Mac awake, so MySound stops five seconds after the app does.
- Browsers and many other apps play sound from a helper process. macOS knows which app each helper belongs to, so they show up as one app.
- If MySound quits or crashes, every app goes back to full volume.

Two things use parts of macOS that Apple doesn't document: checking the audio permission, and finding the app a helper belongs to. A macOS update could break them.

### Limits

- An app can be turned down but not boosted past 100%.
- An app that isn't at 100% plays in stereo on the Mac's output device, even if you picked another device in that app.
- Some devices, like most HDMI displays, have no volume control of their own. Their apps can still be turned down one by one.

## Development

```sh
test/run.sh       # mixing, sorting and saved settings
test/playback.sh  # plays a quiet tone, turns it down and measures the result
```

The second one needs MySound's audio permission. After changing `art/logo.svg`, run `art/render-icon.sh`.

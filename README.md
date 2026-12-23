# ClipVoice

ClipVoice is a menu-bar app for macOS that keeps a clipboard history and lets you paste or copy items by voice. It can also take screenshots of an area you choose.

## Requirements

- macOS 26 or later
- Xcode 26 or later (provides Swift 6.2 or later). Open Xcode once after installing it so the command line tools are set up.
- No third-party dependencies.

## Build and install

From the project root:

```sh
scripts/install.sh
```

This builds the release app, quits a running copy, copies `build/ClipVoice.app` to `/Applications` and opens it.

To build without installing:

```sh
scripts/build_app.sh
```

The app is written to `build/ClipVoice.app`. The script prints the path when it finishes.

Do not start the binary from Terminal. macOS then gives the permissions to Terminal, not to ClipVoice.

An icon is optional. Put `Resources/AppIcon.icns`, or a `Resources/AppIcon.iconset` folder, in place and the build uses it. Without either, the app uses the generic icon.

## Permissions

Grant these from the Setup section of the main window, which opens while any is missing. ClipVoice does not ask by itself, except that macOS may show the clipboard alert. Open System Settings > Privacy & Security to check them.

| Permission | Why |
|---|---|
| Microphone | Hears your voice commands. Audio is not saved. |
| Speech Recognition | Turns speech into text to match commands. |
| Accessibility | Sends Cmd+C and Cmd+V to the app you are using, and detects the hold key. |
| Screen Recording | Takes screenshots. macOS may ask you to restart ClipVoice after you grant it. |
| Paste from Other Apps | Lets ClipVoice read the clipboard. macOS may show an alert on first use. |

## Signing certificate

macOS ties permissions to the app's signature. With ad-hoc signing (no certificate), macOS forgets the permissions after every rebuild. Create a local certificate once:

1. Open Keychain Access (Applications > Utilities).
2. Choose Keychain Access > Certificate Assistant > Create a Certificate.
3. Name: `ClipVoice Dev`. Identity Type: Self Signed Root. Certificate Type: Code Signing.
4. Click Create, then Done. Keep it in the login keychain.
5. Double-click `ClipVoice Dev`, open Trust, set "When using this certificate" to Always Trust, and close the window. Enter your password when asked.
6. Run `scripts/install.sh` again.

The build chooses the signing identity in this order:

1. `CODESIGN_IDENTITY` if you set it, for example `CODESIGN_IDENTITY="Apple Development: Your Name (TEAMID)" scripts/install.sh`
2. The first "Apple Development" identity in your keychain
3. The `ClipVoice Dev` certificate
4. Ad-hoc signing, with a warning

## Voice commands

Say a command as the whole phrase. Extra words such as "I will copy that later" do nothing. Leading "please", "okay" or "hey" and trailing "please" or "now" are ignored.

Numbers are counted from the newest item: 1 is the newest, and it is the first item in the list.

| Say | What it does |
|---|---|
| "copy" or "copy this", "copy that", "copy it", "copy selection" | Copies the selected text into the history |
| "copy 7", "copy number 7", "copy item 7" | Pastes item 7 at the cursor |
| "paste" or "paste this", "paste that", "paste it" | Pastes item 1 (the newest) |
| "paste 7", "paste number 7", "paste item 7" | Pastes item 7 at the cursor |
| "open clipboard", "show clipboard", "show the list" | Shows the clipboard box |
| "hide clipboard", "close clipboard", "hide the list" | Hides the clipboard box |
| "screenshot", "take a screenshot", "take screen shot" | Outlines the saved area briefly, then takes a screenshot of it. With no saved area, asks you to draw one |
| "change area", "change the screenshot area" | Shows the saved area so you can move, resize or redraw it |
| "take it" | Takes the screenshot of the area you are drawing |
| "cancel", "cancel it", "cancel that" | Stops drawing an area. Otherwise closes the screenshot strip, or the list if no strip is open |
| "open screenshot", "open screenshots", "show my last screenshots" | Shows recent screenshots you can drag into other apps |

Notes:

- "copy 7" and "paste 7" both paste item 7. Neither reorders the list.
- Numbers can be digits or words, for example "seven", "twenty one", "one hundred and five", or "seventh".
- Some words that sound alike are accepted as numbers, for example "to" as 2 and "ate" as 8.
- Pasted text stays on the clipboard. ClipVoice does not restore the earlier clipboard.
- Screenshots never go to the clipboard or the text list, and ClipVoice never deletes screenshot files.
- Screenshots leave out ClipVoice's own windows.

By default the app is hands-free: it listens all the time, so just say a command. In Settings you can switch to hold mode, where the microphone is on only while you hold a key. The clipboard box opacity is set with the slider on the box or in Settings.

Clipboard history is stored unencrypted on this Mac. You can clear it in Settings.

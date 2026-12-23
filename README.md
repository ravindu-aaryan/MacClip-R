# ClipVoice

ClipVoice is a menu-bar app for macOS that keeps a clipboard history and lets you paste or copy items by voice. It can also take screenshots of an area you choose.

## Requirements

- macOS 26 or later
- An Apple silicon Mac (M1 or later) for the downloadable build below
- To build from source: Xcode 26 or later (provides Swift 6.2 or later). Open Xcode once after installing it so the command line tools are set up.
- No third-party dependencies.

## Download a build from GitHub Actions

Every push to `main` runs the Build workflow, which tests the code and packages the app.

1. Open the repository on GitHub and click the Actions tab.
2. Open the latest successful "Build" run on `main`.
3. Under Artifacts, download `ClipVoice-app`. The download is `ClipVoice-app.zip`. Double-click it to unzip, which gives `ClipVoice.app`.
4. Move `ClipVoice.app` to your Applications folder.

GitHub asks you to sign in to download artifacts. Each artifact is kept for 30 days. The build is for Apple silicon only; the build log shows the architecture (`lipo -archs`).

### First launch (Gatekeeper)

The downloaded app is not notarized by Apple, so macOS blocks it the first time:

1. Double-click `ClipVoice.app`. When macOS says it cannot be opened, click Done.
2. Open System Settings > Privacy & Security and scroll to the Security section.
3. Find the message about ClipVoice, click Open Anyway, and enter your password. The button appears only after that first blocked attempt.
4. Open ClipVoice again and click Open.

Do not switch Gatekeeper off to run ClipVoice. Only open a build you trust, such as one from this repository's Actions page.

### Permissions after each download

CI builds are signed ad-hoc, which means macOS identifies each build separately. Every new download loses the permissions you granted to the previous one. After each new download, open the Setup section of the main window and grant them again. To keep permissions across your own rebuilds, use a local signing certificate (see below).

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
| "paste pin 2", "paste pinned item 2" | Pastes pin 2 at the cursor |
| "open clipboard", "show clipboard", "show the list", "show my list" | Shows the clipboard box |
| "hide clipboard", "close clipboard", "hide the list" | Hides the clipboard box |
| "show pins", "show pinned items" | Shows the clipboard box, where pins are listed |
| "pin 3", "pin item 3", "pin number 3" | Pins item 3. Still being built |
| "pin this", "pin that", "pin it", "pin latest" | Pins item 1. Still being built |
| "unpin 2", "remove pin 2", "delete pin 2" | Removes pin 2. Still being built |
| "search the list for invoice", "search clipboard for invoice", "find invoice in the list" | Searches the clipboard box. Still being built |
| "search for invoice", "look for invoice", "find invoice" | Same search, but only in hold mode or after "clip". Still being built |
| "clear search", "clear the search", "stop searching" | Ends the search. Still being built |
| "screenshot", "take a screenshot", "take screen shot" | Outlines the saved area briefly, then takes a screenshot of it. With no saved area, asks you to draw one |
| "change area", "change the screenshot area" | Shows the saved area so you can move, resize or redraw it |
| "take it" | Takes the screenshot of the area you are drawing |
| "cancel", "cancel it", "cancel that" | Stops drawing an area. Otherwise closes the screenshot strip, or the list if no strip is open |
| "open screenshot", "open screenshots", "show my last screenshots" | Shows recent screenshots you can drag into other apps |
| "edit screenshot", "mark up the last screenshot", "annotate screenshot" | Opens the latest screenshot for markup |
| "save this area as chat", "save screenshot area as chat" | Saves the area you are drawing under a name of 1 to 3 words. Still being built |
| "screenshot of chat", "take a screenshot of the chat area" | Takes a screenshot of a saved area by name. Still being built |
| "delete area chat", "forget the chat area" | Deletes a saved area by name. Still being built |
| "copy text from the last screenshot", "copy screenshot text" | Copies the text read from a screenshot. Still being built |

Commands marked "Still being built" are recognised, but ClipVoice answers "This command is not ready yet." until their feature ships.

Notes:

- "copy 7" and "paste 7" both paste item 7. Neither reorders the list.
- Numbers can be digits or words, for example "seven", "twenty one", "one hundred and five", or "seventh".
- Some words that sound alike are accepted as numbers, for example "to" as 2 and "ate" as 8.
- Pasted text stays on the clipboard. ClipVoice does not restore the earlier clipboard.
- Copying text that is already in the list moves it to the top. The list has no duplicates.
- Screenshots never go to the clipboard or the text list, and ClipVoice never deletes screenshot files.
- Screenshots leave out ClipVoice's own windows.

By default the app is hands-free: it listens all the time, so just say a command. In Settings you can switch to hold mode, where the microphone is on only while you hold a key. The clipboard box opacity is set with the slider on the box or in Settings.

Clipboard history is stored unencrypted on this Mac. You can clear it in Settings.

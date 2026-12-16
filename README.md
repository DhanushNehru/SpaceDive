# SpaceDive

Tell your Mac what to do, out loud or in writing, and watch it do it. SpaceDive clicks, types and opens apps for you, using a small AI model that runs entirely on your computer.

No account, no API key, no cloud.

## Install

You need a Mac with Apple silicon, macOS 14 or later, 16 GB of memory, 3 GB of free disk space and [Homebrew](https://brew.sh).

```sh
git clone https://github.com/DhanushNehru/SpaceDive.git
cd SpaceDive
sh run.sh
```

The first run installs [llama.cpp](https://github.com/ggml-org/llama.cpp), downloads the model (2.7 GB) and builds the app. After that, `sh run.sh` just opens it.

**Give it permission:** a bar appears at the bottom of the screen. Click **Open Settings**, then turn on SpaceDive in the list. The page is **System Settings › Privacy & Security › Accessibility**. SpaceDive can't see or click anything without this.

## Use

Press **Option-Shift-Space** to open the bar, then either:

- **Speak:** press **Option-Shift-Space** again, or click the microphone, and say the task. It starts when you stop talking.
- **Type:** write the task and press Return.

The first time you speak, macOS asks for the microphone and speech recognition. Allow both. Voice works in English only for now.

Some things to try:

- `open calculator`
- `search the web for best ramen in chennai`
- `make a new note that says buy eggs`
- `show me where to add a layer mask`
- `draw a sun`, with a drawing app such as [jspaint.app](https://jspaint.app) in front

**To stop a task,** press Escape twice, or Option-Shift-Space. If you move the mouse or type, SpaceDive waits for you to finish, then looks at the screen again.

**To hide the bar,** press Escape. SpaceDive keeps running in the menu bar.

**To quit,** click the power button in the bar, press Command-Q while the bar is active, or choose Quit from the menu bar icon. This also closes the model and frees its memory.

## Safety

- It asks before clicking buttons such as Send, Delete or Pay, before any key that could send or delete something, and before opening a web address that could carry your data. This check is in the code, so the model can't skip it.
- In Terminal, System Settings and password managers, it asks before every click and keystroke.
- It never reads or fills in password fields.
- The button check matches English names, so it can miss some. Text on a web page could also try to mislead the model. Don't leave SpaceDive alone with anything you can't undo.
- Your voice is turned into text on your Mac. Audio is never sent or saved, and the microphone is only on while the bar says "Listening…".
- The model runs on `127.0.0.1` only. SpaceDive itself sends nothing to the internet, but it can open web pages in your browser when a task calls for it.

Found a security problem? Please report it privately through the repository's **Security** tab instead of opening an issue.

## How it works

1. **Look:** read the front window's buttons, fields and text through the macOS Accessibility API. There are no screenshots, which is why a small text model is enough.
2. **Decide:** the model picks one action, such as "click 7".
3. **Act:** SpaceDive does it, then looks again.

| | |
|---|---|
| App | under 1 MB, about 20 MB of memory |
| Model | Qwen3.5 4B, 2.7 GB on disk, about 3.1 GB of memory while working |
| When idle | the model is unloaded after 5 minutes, leaving about 200 MB in use |
| Speed | about 2 seconds per step on simple screens, 10 or more on crowded ones; depends on your Mac |

## Limits

- It's a small model. Short, clear tasks work best, and it will get some wrong.
- Apps that don't support Accessibility, such as most games, are invisible to it. It can draw a sun, star, heart, smiley face, house, tree, flower, cat or a few simple shapes on a canvas, but nothing fancier, and it can't see what is already there.
- Keyboard shortcuts assume a US layout.

## Develop

The source is in `src/`, with no dependencies. `sh build.sh` builds it; full Xcode isn't needed.

```sh
APP=build/SpaceDive.app/Contents/MacOS/SpaceDive
$APP --check                             # test the safety rules
$APP --try "open the invoice" < screen.txt   # ask the model for one action
```

To see what the model sees, or run a task from the command line, make a developer build:

```sh
DEV=1 sh build.sh
open -n --stdout out.txt build/SpaceDive.app --args --dump          # text of the front app, after 3 seconds
open -n --stdout out.txt build/SpaceDive.app --args --run "open calculator"
```

Don't share developer builds. These commands let any program on the Mac use SpaceDive's permission.

- **Use another model:** set `SPACEDIVE_MODEL=/path/to/model.gguf` and run `$APP`.
- **Permission after a rebuild:** macOS treats each build as a new app, so you have to turn the permission on again. To avoid that, set `SIGN_ID` to a signing certificate before building.

## Uninstall

Delete this folder and `~/Library/Application Support/SpaceDive`.

## License

MIT. The model is downloaded separately and is licensed under Apache 2.0. SpaceDive is an independent project inspired by OpenAI's Skydive and is not affiliated with OpenAI.

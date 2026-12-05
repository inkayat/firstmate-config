# Surfaces: how to drive each one and capture evidence

Every step must leave an image file on disk (screenshot or rendered terminal). Pick a
driver that can do that. Say in `verdict.json → drivers` which one you used.

Contents: [Browser](#browser) · [CLI](#cli) · [API](#api) · [macOS app](#macos-app)

## Browser

### Driver choice (first that fits wins, unless the user/caller names one)

1. **Playwright** (Python or Node), headless is fine. Best default: deterministic, saves
   screenshots directly, works on any shell. Check `python3 -c "import playwright"` or
   `node -e "require('playwright')"`. If missing, install it **outside the product repo**
   (`pip install --user playwright && python3 -m playwright install chromium`, or
   `npx -y playwright@latest install chromium` from the run dir). If that's impossible,
   record a setup note and mark browser requirements BLOCKED.
2. **Claude in Chrome / the built-in browser**: only when the check needs the user's own
   signed-in session. Read their skill first. These tools show you screenshots but may not
   write files; if you cannot save an image file from them (e.g. a GIF export), the step
   has no evidence. Prefer asking the user for a test account usable in Playwright.

A unit test, curl on an HTML page or reading the template never replaces a browser for a
browser requirement.

### Pattern

Write one small probe script per requirement (or per flow) in `RUN_DIR/probes/`, not in
the repo. Screenshot after every meaningful action, then register each image with
`qa_accept.py shot`. Keep the action text concrete: what was clicked/typed, with the
visible label.

```python
# RUN_DIR/probes/r3_save_name.py
from playwright.sync_api import sync_playwright
OUT = "RUN_DIR/probes/out"
with sync_playwright() as p:
    b = p.chromium.launch()
    pg = b.new_page(viewport={"width": 1280, "height": 800})
    errors = []
    pg.on("pageerror", lambda e: errors.append(str(e)))
    pg.on("console", lambda m: m.type == "error" and errors.append(m.text))
    pg.goto("http://localhost:3000/settings")
    pg.screenshot(path=f"{OUT}/r3-1-start.png")
    pg.get_by_label("Display name").fill("Ada")
    pg.get_by_role("button", name="Save").click()
    pg.wait_for_timeout(500)
    pg.screenshot(path=f"{OUT}/r3-2-after-save.png")
    pg.reload()
    pg.screenshot(path=f"{OUT}/r3-3-after-reload.png")      # durable effect
    print("value after reload:", pg.get_by_label("Display name").input_value())
    print("errors:", errors)
    b.close()
```

Then:
```bash
qa_accept.py shot RUN_DIR --req R3 --action "Opened /settings" --observed "Name field shows 'Guest'" --image RUN_DIR/probes/out/r3-1-start.png
qa_accept.py shot RUN_DIR --req R3 --action "Typed 'Ada' into Display name, clicked Save" --observed "..." --image .../r3-2-after-save.png
qa_accept.py shot RUN_DIR --req R3 --action "Reloaded the page" --observed "Field still shows 'Ada'" --image .../r3-3-after-reload.png
```

Look at each screenshot (Read the image) before writing `observed`. Write what the image
shows, not what the script intended. Printed values (`input_value`, text contents) are a
good cross-check but the screenshot is the evidence.

Tips:
- Use `full_page=True` when the relevant element may be below the fold; or
  `locator.screenshot()` for a tight crop, plus one full-page shot for context.
- Responsive requirements: repeat the shot at the viewport the task names (e.g. 375×812).
- Read back form values before submitting; a fill can silently no-op.
- Wait on a visible condition (`expect(locator).to_be_visible()`), not just a timeout,
  when a requirement is about something appearing.
- Safety: stay on the target origin; never follow logout/delete/unsubscribe links unless
  the requirement is about them and the target is local; never type real credentials.

## CLI

Run every command through the recorder so it becomes a terminal screenshot plus raw
stdout/stderr:

```bash
qa_accept.py run RUN_DIR --req R2 --action "Add a task" -- ./todo add "buy milk"
qa_accept.py run RUN_DIR --req R2 --action "List tasks to confirm it was stored" -- ./todo list
```

- **Isolate state**: point HOME / XDG dirs / the tool's data-dir flag or env var at a temp
  dir (`--cwd` a scratch dir; `env HOME=/tmp/qa-home ./todo ...`), so you neither read
  the user's real data nor leave junk behind.
- **Check what a user would see**: exit code, the printed message, help text, error text
  for bad input, and the durable effect: run a second command (or `cat` the file the tool
  should write) through the recorder so the effect is on screen too.
- **Persistence/restart** requirements: run the tool again in a fresh process.
- Interactive prompts: pass input with `--stdin "y\n"`; if the tool needs a real TTY,
  wrap with `script -qec "<cmd>" /dev/null` (Linux) or `script -q /dev/null <cmd>` (macOS).
- Long-running servers: start them in the background yourself (log to RUN_DIR/logs/),
  then record the client-side commands that exercise them.

## API

Treat the API as a CLI: run `curl` (or `httpie`) through the recorder with `-sS -i` so the
status line and headers are in the terminal screenshot. Follow each write with a read
that proves the effect (`POST /tasks` → `GET /tasks/<id>`). Mask tokens: pass them via an
env var (`-H "Authorization: Bearer $API_TOKEN"`) so the command line shows the variable
name, and the recorder masks values that do leak into output.

## macOS app

Two jobs: drive the app, and save a screenshot file after each action.

**Driving**, in order of preference:
1. The app's own scriptable surface if the requirement can be shown through it
   (AppleScript dictionary, URL scheme, CLI companion).
2. UI scripting via `osascript` + System Events (`click button "Save" of window 1 of
   process "MyApp"`), which needs Accessibility permission for the terminal/agent.
3. Computer-use tools (`mcp__computer-use__*` or `mcp__remote-devices__computer_*`); read
   the computer-use skill first. Their screenshots come back to you, not to disk, so still
   save a file with `screencapture` after each action.

**Capturing** (needs Screen Recording permission for the process running the shell):

```bash
# whole main display, no sound
screencapture -x RUN_DIR/probes/out/r4-1.png
# just the app window: get its bounds via System Events, then capture that rectangle
B=$(osascript -e 'tell application "System Events" to tell process "MyApp" to get {position, size} of window 1' | tr -d ' ')
IFS=, read X Y W H <<< "$B"
screencapture -x -R"$X,$Y,$W,$H" RUN_DIR/probes/out/r4-1.png
```

Prefer the window crop: it keeps the user's other windows and notifications out of the
evidence. Launch with `open -a /path/to/MyApp.app` (or the built product from DerivedData /
`build/`), wait for the window, then screenshot the starting state.

If permissions are missing, the capture command fails or returns a blank/wallpaper-only
image: check the first image, and if it doesn't show the app, record a setup note
("grant Screen Recording to Terminal/agent in System Settings → Privacy & Security") and
mark macOS requirements BLOCKED rather than guessing.

Persistence requirements: quit (`osascript -e 'quit app "MyApp"'`), relaunch, screenshot.

# Desktop Friends

![A Shiba, a Golden Retriever and a Corgi, two poses each](docs/dogs.png)

Three 3D dogs that live at the bottom of your Mac's screen. They nap, walk around, and stare at you when you open distracting sites.

- **Shiba:** the chill one. Ignores your cursor.
- **Golden:** sits, faces you and smiles.
- **Corgi:** the busy one. Likes to show its fluffy bottom.

**Works best on a wide screen or with more than one display.** The dogs get more room, and they walk from screen to screen.

## Install

Needs a Mac with Apple silicon and macOS 15 or later (tested on macOS 27).

```bash
xcode-select --install   # only if you don't have Apple's Command Line Tools yet
git clone https://github.com/corneliusyanm/desktop-friends.git
cd desktop-friends
make release
open build/DesktopFriends.app
```

Look for the paw in the menu bar. To keep the app, move it to your Applications folder.

## Play

- **Click:** the dog sits and looks at you. **Double click:** it barks.
- **Stroke** with the mouse button down to pet it.
- **Drag up** to carry it, also to another screen.

## Privacy

No network code, no tracking. The only permission it asks for is Automation, to read the address of your current browser tab (Safari, Chrome, Brave, Edge, Arc). Say no, or turn the watcher off, and the dogs still work.

## Options

All in the paw menu, some under **Settings and Stats**.

| Option | What it does |
|---|---|
| Dogs | Show or hide each dog |
| Dogs' Energy | Chill (default) or Active |
| Dog Size | Per screen |
| Walk Between Screens | On or off |
| Walk on the screen edge | Instead of on top of the Dock |
| Give Treat, Throw Ball | Play |
| Watch for Distractions | Your own list of sites and apps, work hours, how fast the dogs react |
| Close the tab | Closes it if you stay too long (off by default) |
| Take a Break | A few minutes without being watched |
| Focus | 25 or 50 minutes, the dogs nap with you |
| Quiet Mode, Mute, Volume | Sound |
| Open at login | On or off |

Code and dogs: [MIT](LICENSE). Bark sounds: CC0, see [ASSETS.md](ASSETS.md).

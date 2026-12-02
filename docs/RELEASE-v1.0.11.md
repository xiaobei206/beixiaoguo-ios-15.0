# v1.0.11 · About, poster shelves, and app icon

- The personal dedication is now Chinese: “你负责开心，我负责一直偏心。”
- “A little iOS app, made just for you.” remains English but is reduced to a quiet 10 pt italic serif note.
- The About card uses a separate heart-and-sparkle ornament instead of reusing the Beixiaoguo crystal-apple brand artwork.
- Favorites and watch history are now horizontal poster shelves. Three posters are visible on a typical iPhone; swipe left for more. Context menus preserve unfavorite/delete actions, and clearing watch history remains available.
- The current crystal-apple source image is still used for the iOS app icon. The asset catalog has a new `BeixiaoguoCrystalIcon` name and the bundle explicitly declares that icon name, to help refresh stale iOS task-switcher icon metadata.
- SDK and playback business logic are unchanged.

Build: 1.0.11 (12)
Minimum iOS: 15.0
Bundle ID: com.xiaobei206.beixiaoguo

The cloud build validates compilation and packaging. Confirm the updated task-switcher icon on-device after installing the new IPA; iOS may retain cached artwork briefly.

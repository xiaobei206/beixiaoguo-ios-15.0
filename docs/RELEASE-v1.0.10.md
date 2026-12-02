# v1.0.10 · UI layout regression fixes

This release aligns the iOS 15.0 client with the screenshots captured in the user's 1.0.6 archive.

- Bottom navigation order: Recommendations, Rankings, New Releases, Search, My. My is the rightmost tab.
- About page title, information labels, and dedication copy are English-only. The final Chinese sentence remains exactly “感谢你把好时光交给贝小果。” with no translation.
- Series detail places the title, “全 N 集”, and Favorite as the final three rows beside the poster. The cover-based blurred gradient is more visible while fading into the grouped background.
- Player toolbar removes the dark translucent gradient, moves controls closer to the screen edges, and gives the right-side controls a separate, more relaxed spacing group.
- Static regression checks now protect tab order, About copy, detail hero ordering, blurred backdrop, and the player header.

Build: 1.0.10 (11)
Minimum iOS: 15.0
Bundle ID: com.xiaobei206.beixiaoguo

CI checks the simulator build, device archive, package structure, static compatibility guards, and core tests. A green cloud build does not substitute for real-device playback and rotation checks. The Release IPA is unsigned and is intended for import and signing by SideStore.

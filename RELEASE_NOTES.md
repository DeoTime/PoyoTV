PoyoTV is an iPad app for browsing anime and watching through miruro.tv or a paired streaming server.

- **Streams** lets you pair your own server over HTTPS with a one-time code. The iPad keeps its device key in Keychain.
- Use **Find releases** on a show, or hold an episode button to search for that episode. Compare Nyaa releases and choose a video before starting a download.
- Play while downloading, choose available audio and subtitle tracks, and manage transfers in **Streams → Downloads**. The server runs qBittorrent, so only select files you have permission to share.

- **Home, Search, Schedule and My List** are the app's own, with show details from AniList's public API.
- **Watch** finds the show on miruro, checks that it is the same one, and opens the episode in the site's player. It remembers where each show is.
- **Continue Watching** follows the episodes you open, also when the site goes on to the next one. It and your saved shows stay on the iPad.
- My List can also show an AniList account's public lists.
- **uBlock Origin Lite** blocks ads, trackers and pop-ups in the player. Its button at the bottom right has its settings and the element picker. It needs iPadOS 18.6 or later. The first start after installing takes it a minute or so to get ready, and ads can show until then.
- Video plays full screen, in picture in picture and over AirPlay, and the sound goes on in the background.
- Pages that try to send you to another site are blocked. Tap the notice to open one in Safari anyway.
- If the site moves, **Find Working Address** follows it, or type an address in Settings › Apps › PoyoTV.
- It says when there is a new version and has iPadOS install it.

uBlock Origin Lite is by Raymond Hill and contributors, under the GPLv3. See [NOTICES.md](https://github.com/DeoTime/PoyoTV/blob/master/NOTICES.md).

`PoyoTV.ipa` is unsigned. An iPad only installs it once it is signed with a certificate of your own.

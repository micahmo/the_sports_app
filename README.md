<img src="./assets/icon/app_icon.png" alt="App icon" width="64" height="64" />

# The Sports App

A Flutter app for watching live sports events with easy browsing, filtering, and personalized favorites management.

## About

The Sports App is a friendlier way to browse and watch the games on a sports streaming site, currently [ppv.st](https://ppv.st). The app **does not host or stream any content**: everything comes from that site.

The site can be swapped for another in one place in the code. Until October 2026 it was streamed.pk, which has since closed.

## Download

**Android:** add it to [Obtainium](https://github.com/ImranR98/Obtainium) with the button below to get updates automatically, or download `sports-<version>.apk` from the [latest release](https://github.com/micahmo/the_sports_app/releases/latest).

<a href="http://apps.obtainium.imranr.dev/redirect.html?r=obtainium://add/https://github.com/micahmo/the_sports_app">
  <img src="https://raw.githubusercontent.com/ImranR98/Obtainium/main/assets/graphics/badge_obtainium.png" width="25%" />
</a>

**Android TV / Google TV:** the same `.apk`, with a TV layout for the remote. Install it with a sideloading app such as Downloader from the latest release page above; from then on it offers new versions itself.

**Windows:** download `sports-windows-x64-<version>.zip` from the [latest release](https://github.com/micahmo/the_sports_app/releases/latest), unzip it anywhere and run `sports.exe`. Nothing to install.

**Roku:** there's also a Roku version, installed through the Roku's developer mode. It needs a small Chrome service running on your network; see [roku/README.md](roku/README.md) for setup.

## Features

- **Live Event Browser** - Browse all live sports events in real-time
- **Popular Events** - Easily discover trending and popular sports events
- **Favorites** - Create a personalized list of your favorite teams and sports
- **Advanced Filtering** - Filter events by:
  - Event name (search)
  - Date (today's events only)
  - Popularity (popular events only)
- **Multiple Categories** - Browse events by:
  - Live Now (all current live events)
  - Popular (trending events)
  - Favorites (events featuring your favorite teams)
  - Individual Sports (browse by specific sport type)
- **Pull-to-Refresh** - Manually refresh event lists with a simple swipe down
- **Stream Refresh** - Reload live streams on demand
- **Picture-in-Picture (PiP) Mode** - Watch streams while browsing other content
- **Auto-Resume to Live** - Automatically jump to the live event on app resume
- **Stream Notifications** - Quick-access notification appears when streaming, allowing you to jump back into your stream from anywhere
- **Multi-Source Streams** - Support for multiple streaming sources per event

## Screenshots

**Android**

| Home | Live | Streams |
|---|---|---|
| <img src="docs/screenshots/android-home.png" width="260" alt="Home: live now, most watched and all sports" /> | <img src="docs/screenshots/android-live.png" width="260" alt="Live games, filtered by sport" /> | <img src="docs/screenshots/android-streams.png" width="260" alt="A game's streams, grouped by source" /> |

**Windows**

<img src="docs/screenshots/windows-home.png" alt="Home on Windows" />

<img src="docs/screenshots/windows-matches.png" alt="A sport's games beside the chosen game's streams" />

## Known Issues

- **Live Status Limitation** - The "live" status indicator is based on the scheduled event start and end times. The site's API does not provide a real-time "live" flag, so this may not always reflect the actual streaming status

## Important Disclaimers

### Content & Streaming
This application is **not responsible for any content violations or streaming issues**. All streaming is handled by the site the app uses ([ppv.st](https://ppv.st)). Any copyright or content-related concerns should be directed to that site, not this app.

### Feature Limitations
Any missing functionality in this app is a direct limitation of the site's API. This app implements the features its API provides. Additional features would require API-level support.

### Streaming Issues
All streaming-related problems (buffering, disconnections, quality issues, etc.) are on the streaming site's side. This app simply provides an interface to access their streams.

## Attribution

[App Icon](https://www.flaticon.com/free-icon/volleyball_4542458) made by [Freepik](https://www.flaticon.com/authors/freepik) from [www.flaticon.com](https://www.flaticon.com/).

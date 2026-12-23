# Inutix Music Android customization

This directory vendors `audio_service` 0.18.19 under its original MIT License
(see `LICENSE`). All public Dart APIs and non-Android implementations remain
unchanged.

## Android 13–15 media notification reliability fixes

1. **Explicit `FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK`**: Uses
   `ServiceCompat.startForeground(..., ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)`
   on API 29+ instead of the legacy 2-argument `startForeground()`, fixing FGS
   type tracking on Android 14/15 (`targetSdk = 35`) and OEM skins such as
   Motorola MyUX / Hello UI.
2. **Immediate foreground display & transport metadata**: Explicitly sets
   `CATEGORY_TRANSPORT`, `FOREGROUND_SERVICE_IMMEDIATE`, `PRIORITY_LOW`,
   `setOnlyAlertOnce(true)`, and `VISIBILITY_PUBLIC` on both the notification
   builder and channel so Android 12–15 never defers or suppresses the media
   card.
3. **Resilient foreground entry & recovery**: Tracks `foregroundActive` so
   `setState(playing = true)` retries `enterPlayingState()` whenever foreground
   elevation was previously dropped or threw
   `ForegroundServiceStartNotAllowedException`, falling back to
   `NotificationManager.notify()` while keeping `MediaSessionCompat` active.
   Exposes `AudioService.ensureActiveNotificationPosted()` for synchronous
   re-posting from `MainActivity` on permission grant or `onUserLeaveHint()`.
4. **Never-null `contentIntent`**: Falls back to the package launch intent when
   `configure()` executes before `onAttachedToActivity()`, and refreshes
   `activityClassName` once the activity attaches.
5. **Loopback artwork URI hygiene**: Omits `http://127.0.0.1` /
   `http://localhost` from `METADATA_KEY_DISPLAY_ICON_URI` (which AOSP
   `MediaDataLoader` rejects) while keeping the decoded `Bitmap` in
   `METADATA_KEY_ALBUM_ART` / `METADATA_KEY_DISPLAY_ICON`.
6. **Recoverable `MediaBrowserCompat` bind**: Clears `mediaBrowser` and
   `serviceConnectionFailed` on transient `onConnectionFailed()` so cold-start
   retries cleanly reconnect instead of permanently bricking `configure()`.

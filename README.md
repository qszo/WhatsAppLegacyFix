# WhatsAppLegacyFix

A single compatibility tweak for **WhatsApp** (`net.whatsapp.WhatsApp`) and
**WhatsApp Business** (`net.whatsapp.WhatsAppSMB`) on **iOS 14.0 through early
iOS 15**, for both **rootful** and **rootless** jailbreaks.

It merges the jobs of several community tweaks into one package:

| Community tweak | What it did | What WhatsAppLegacyFix does |
| --- | --- | --- |
| [blockWAUpdates](https://github.com/0xkuj/blockWAUpdates) | Hid the "update WhatsApp" banner | Hides update banners in the chat list (`HideUpdateBanner`) |
| [fckzck](https://github.com/ifilipis/fckzck) | Spoofed a fixed app version and blocked build expiry | Spoofs a **configurable** app version and blocks `WAAppExpirationDate` / build-expiry methods (`BlockBuildExpiry`) |
| [Axolotl](https://github.com/Aeneon/Axolotl) | Spoofed the app version through SharedModules exports and payload accessors | Same hook targets, now configurable, with expiry and OS spoofing in one binary |
| [WAImmortal](https://github.com/teebee1337/WAImmortal) | Bypassed OS deprecation, expiry cutoffs and update warnings on iOS 14–18 | Same OS/deprecation/expiry target family plus optional jailbreak-flag hiding |
| [WAOSVersion](https://github.com/551UK/WAOSVersion) | Spoofed the iOS version and build WhatsApp sees, with configurable switches | Same hook families and settings/diagnostics architecture, for rootful and rootless iOS 14+ |
| [WALegacy](https://github.com/dayanch96/WALegacy) | Returned spoofed app-version payload fields from getters only | Getter-only `WAPBClientPayload_UserAgent_AppVersion` hooks; protobuf setters are never replaced |
| [FckZck-Revival](https://github.com/elpapafrita23/FckZck-Revival) | Kept WhatsApp alive on old iOS and worked on companion linking | Companion bootstrap, full-history request at link time and `history_sync_timeout` block (`FixCompanionSync`) |
| [WAMsgFix](https://github.com/551UK/WAMsgFix) | Raised the outgoing reporting-token version so messages are delivered instead of stuck on one tick | Same AB property `8860` fix, configurable (`FixMessageDelivery`), in both apps |

Confirmed working on **iPhone XS (`iPhone11,2`), iOS 14.5.1, rootful Taurine,
WhatsApp 25.1.83** (companion link, history sync and sending texts, photos
and videos).

No Logos is used: hooks are installed with the Objective-C runtime,
`MSHookFunction` (resolved at runtime), and dyld import rebinding.

## Features

- **WhatsApp app version spoof** (default `2.26.49.75`, i.e. App Store
  `26.49.75`, current as of December 2026):
  - `WAPBClientPayload_UserAgent_AppVersion` `primary` / `secondary` /
    `tertiary` / `quaternary` getters only (setters are left untouched)
  - SharedModules `WABuildVersion`, `WABuildHash` (MD5 of the version string),
    `WABuildDate`
  - App-version token in `WABuildHTTPUserAgentString`
  - Local `CFBundleShortVersionString` / `CFBundleVersion` reads through
    `NSBundle` so in-app "device no longer supported" checks see the same
    spoofed version (`26.49.75`)
- **iOS version and build spoof**:
  - Device-matched defaults: the newest iOS release that still supports the
    device model, derived from the hardware identifier (`hw.machine`)
  - Manual override with strict validation (`15.8.8` + `19H422` format)
  - Payload `WAPBClientPayload_UserAgent` `osVersion` / `osBuildNumber`
  - `UIDevice.systemVersion`, `NSProcessInfo.operatingSystemVersion`
    (`isOperatingSystemAtLeastVersion:` keeps describing the real installed OS)
  - `WASystemVersion`, `WASystemVersionFromOSVersion`, `METAOSGetVersionString`
  - `sysctlbyname` / `sysctl` MIB queries, `NSDictionary`
    `dictionaryWithContentsOfFile:` / `dictionaryWithContentsOfURL:`,
    `fopen` and `CFReadStreamCreateWithFile` for `SystemVersion.plist`
  - HTTP User-Agent (`iOS/<ver>` and, where present, `FBSV/<ver>`) and
    optional FOA session User-Agent methods
- **Update banners, alerts and expiry**:
  - `WADeprecationBanner isEligible` returns `NO`; notice views in the chat
    list that contain an "update iOS" message are hidden
  - Forced-update view controllers (`BuildExpired`, `OSDeprecated`,
    `PlatformDeprecated`, `UnsupportedOS` name families) are dropped when
    presented
  - Single-button acknowledgement alerts about updating iOS are dropped
  - `showWarningIfBuildExpiredFrom:` variants are ignored
  - Platform deprecation imports/exports report "not deprecated", the cutoff
    date is moved one year out, expiry dates are moved one year out, and
    `appExpirationDeviceDateFromServer` is hidden from `NSUserDefaults`
  - Optional local-notification keep-alive (`WAMessage needsLocalNotification`)
- **Companion chat sync fix** (default on): completes the companion
  history-sync bootstrap after linking this iPhone as a companion device and
  blocks only the `history_sync_timeout` logout (reason 11) that otherwise
  leaves WhatsApp on "Loading chats..." and disconnects after about a minute.
  It no longer marks the initial sync as finished early, and it asks the
  primary phone for the full chat history at link time (`requireFullSync` and
  higher history limits on the pairing client-props), so contacts, chats and
  message sessions are actually delivered instead of only the inline
  bootstrap.
- **Outgoing message delivery fix** (default on): raises WhatsApp's outgoing
  reporting-token version (`WAABProperties integerForKey:defaultValue:` for
  AB property `8860`, `rt_sender_reporting_token_version`) to at least `2`
  when it would otherwise be `1` or lower. Version 1 can leave ordinary texts,
  photos, videos and voice notes stuck on one tick; version 2 is the lowest
  value tested to deliver normally. Only that one key is changed and the token
  is kept. Messages already stuck on one tick need to be resent.
- **Optional jailbreak-flag hiding** (off by default): imports such as
  `WAGetIsDeviceJailbroken` return `NO`, `WamEventDaily iphone_jailbroken`
  reports `0.0`.
- **On-device diagnostics** (opt-in): a per-app status report showing which
  hook groups installed and whether they were reached.

## Requirements

- iOS **14.0 or newer** (target is early iOS 15; there is no iOS 15+-only API
  in the tweak)
- arm64 (all App Store apps, including WhatsApp, run as arm64 on iOS 14/15)
- A rootful jailbreak (checkra1n, unc0ver, Taurine, Odyssey, etc.) or a
  rootless jailbreak (Dopamine, palera1n rootless, etc.)
- MobileSubstrate/ElleKit, PreferenceLoader, and Theos to build

## Settings

Open **Settings → WhatsAppLegacyFix**. The page writes the global file
`/var/mobile/Library/Preferences/com.whatsapplegacyfix.settings.plist` and
copies it into every installed WhatsApp / WhatsApp Business data container
at `Documents/WhatsAppLegacyFix/settings.plist`. The tweak only reads its
sandboxed copy; this keeps the master switch honest and lets each app version
have its own copy.

| Setting | Default | Effect |
| --- | --- | --- |
| `Enabled` | ON | Master switch for both apps |
| `IncludeBusiness` | ON | Also apply to WhatsApp Business |
| `SpoofAppVersion` | ON | Spoof the WhatsApp app version |
| `AppVersion` | `2.26.49.75` | Payload/SharedModules app version. Entering a 3-part App Store version (`26.49.75`) adds the leading `2.` |
| `SpoofOSVersion` | ON | Spoof the iOS version/build WhatsApp sees |
| `DeviceSpecificVersion` | ON | Match the spoofed iOS to the device model automatically |
| `ManualFirmware` | — | `ProductVersion` + `ProductBuildVersion` used when automatic matching is off (validated) |
| `HideUpdateBanner` | ON | Hide the chat-list update banner |
| `HideUpdateAlerts` | ON | Drop forced-update screens and single-button update alerts |
| `BlockBuildExpiry` | ON | Treat the WhatsApp build as never expired |
| `KeepLocalNotifications` | ON | Keep `WAMessage needsLocalNotification` returning `YES` |
| `FixCompanionSync` | ON | Complete the companion history-sync bootstrap, request full chat history at link time, and block the `history_sync_timeout` logout |
| `FixMessageDelivery` | ON | Raise AB property `8860` (`rt_sender_reporting_token_version`) to at least version `2` so outgoing messages are delivered instead of staying on one tick |
| `HideJailbreakFlag` | OFF | Report common jailbreak checks as negative |
| `StatusDiagnostics` | OFF | Collect `/Documents/WhatsAppLegacyFix/hook-status.plist` in each app |

Changing any setting starts a new diagnostics session. Hook changes apply
after WhatsApp is fully closed and reopened.

### Automatic device matching

| Device identifier(s) | Spoofed iOS | Build |
| --- | --- | --- |
| iPhone8,x, iPhone9,x, iPod9,1, iPad5,x | 15.8.8 | 19H422 |
| iPhone10,x, iPad6,x | 16.7.16 | 20H392 |
| iPad7,1–6 | 17.7.11 | 21H461 |
| iPhone11,x, iPad7,11–12 | 18.7.12 | 22H390 |
| Any other identifier (newer devices) | 27.2.1 | 24B156 |

A manual target older than the installed iOS is rejected when the tweak
starts (the OS spoof is then reported as mismatched in diagnostics).

## Installation

### From a built package

- Rootless (`THEOS_PACKAGE_SCHEME=rootless`): install the `iphoneos-arm64` deb
  with Sileo / Zebra / `dpkg -i`. Files land under `/var/jb`, including the
  PreferenceLoader entry and the prefs bundle.
- Rootful: install the `iphoneos-arm` deb. Files land under `/Library`.

The package `postinst` seeds the global settings file on a fresh install only;
it never overwrites existing choices on upgrade.

1. After installing, respring if your package manager asks.
2. **Open Settings → WhatsAppLegacyFix once.** This copies the settings into
   each installed WhatsApp app container. Until this copy exists the tweak
   stays inactive (fail-closed), so nothing is half-configured.
3. Fully close and reopen WhatsApp.

If the iPhone is already linked as a companion, unlink it from the primary
phone and link it again after installing or updating. The full-history request
is sent in the pairing request, so it only takes effect on a new link.

Uninstalling removes the global settings file and the per-app settings/status
files this tweak wrote.

## Building

Requirements: [Theos](https://theos.dev) with an iOS SDK (the bundled
`iPhoneOS16.5.sdk` is enough) on macOS or Linux.

```sh
# Rootless package (files under /var/jb, iphoneos-arm64)
make clean package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless

# Rootful package (files under /, iphoneos-arm)
make clean package FINALPACKAGE=1
```

Output: `packages/com.whatsapplegacyfix_1.1.0_iphoneos-arm64.deb` (rootless)
and `packages/com.whatsapplegacyfix_1.1.0_iphoneos-arm.deb` (rootful).

Make sure `layout/DEBIAN/postinst` and `layout/DEBIAN/postrm` are executable
(`chmod +x`) — git only records that bit if it was set before committing. The
included GitHub Actions workflow
(`.github/workflows/build.yml`) builds both variants, ensures the scripts are
executable, and uploads the debs as artifacts.

## Updating the spoofed versions

- **WhatsApp app version:** Settings → WhatsAppLegacyFix → WhatsApp App
  Version, or change `WALF_DEFAULT_APP_VERSION` in `WALFSettings.h` and the
  `AppVersion` value in
  `layout/Library/Application Support/WhatsAppLegacyFix/DefaultSettings.plist`.
- **iOS profiles:** edit `WALFAutoFirmware()` in `WALFSettings.h`.
- **Diagnostics labels:** `WALFDiagNames()` in `prefs/WAPreferences.m` must
  match the `WALFDiagIndex` order in `StatusDiagnostics.h`.

## Diagnostics

Enable **Collect Hook Status**, fully close and reopen WhatsApp, then open
Settings → WhatsAppLegacyFix → **View Hook Status**. For each installed app
you get a per-group report:

- *Off* — the corresponding switch is off
- *Class missing* / *Property or signature mismatch* — this WhatsApp build
  does not expose the expected hook target (the tweak skips it safely)
- *Unavailable* — the symbol or hook engine was not usable
- *Installed* — the hook was installed (and whether it was reached)
- *Rebind registered (call not yet seen)* — import rebinding is in place

Status is collected locally and is only a map of installed/reached hooks. It
does not prove that WhatsApp's servers accept the spoofed values.

## Limitations

- This is not affiliated with WhatsApp or Meta. WhatsApp changes its internals
  often; every hook is optional and guarded, so a changed target is skipped
  rather than crashing, but a future server-side check may still require
  updates to the app version or to the hook list.
- The tweak was written against hook targets documented by the community
  tweaks listed above for 2025–2026 WhatsApp builds. It is confirmed working
  on iPhone XS with iOS 14.5.1 (rootful Taurine) and WhatsApp 25.1.83, but
  other devices and WhatsApp builds may differ.
- `WABuildVersion`, `WABuildHash`, `WABuildDate`, `WAAppExpirationDate` and
  deprecation helpers use `MSHookFunction`, which is resolved at runtime. An
  alternative hooking engine without an `MSHookFunction` export will simply
  leave those hooks uninstalled (diagnostics will show it), while
  Objective-C runtime hooks and dyld rebinding still work.
- The code targets arm64 only.
- The prefs page reads the app-container path through `LSApplicationProxy`;
  on unusual setups where that fails, settings are still saved globally and
  the page reports that no container was synced.

## Credits and sources

Full details, licenses and what each project contributed are in
[`SOURCES.md`](SOURCES.md); license texts are in `THIRD_PARTY_LICENSES.md`
(also installed under `Library/Application Support/WhatsAppLegacyFix/`).

- [WAOSVersion](https://github.com/551UK/WAOSVersion) — 551UK
- [WAImmortal](https://github.com/teebee1337/WAImmortal) — TurkBro / teebee1337 (MIT)
- [Axolotl](https://github.com/Aeneon/Axolotl) — Aeneon / MacThemes
- [blockWAUpdates](https://github.com/0xkuj/blockWAUpdates) — 0xkuj (GPLv3, behavioural reference only)
- [fckzck](https://github.com/ifilipis/fckzck) — ifilipis (behavioural reference only)
- [FckZck-Revival](https://github.com/elpapafrita23/FckZck-Revival) — elpapafrita23
- [WALegacy](https://github.com/dayanch96/WALegacy) — dayanch96
- [WAMsgFix](https://github.com/551UK/WAMsgFix) — 551UK (MIT)

WhatsApp is a trademark of Meta Platforms, Inc.

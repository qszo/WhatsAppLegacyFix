# Sources and credits

WhatsAppLegacyFix is an independent community tweak. It combines, reimplements
and builds on research from the projects below. None of these authors are
affiliated with WhatsAppLegacyFix, and WhatsAppLegacyFix is not affiliated
with WhatsApp LLC or Meta Platforms, Inc.

Where a project includes a license, the required license text is reproduced in
[`THIRD_PARTY_LICENSES.md`](THIRD_PARTY_LICENSES.md). Projects without a
license file are credited as research and hook references; if you plan to
redistribute or reuse code, check each upstream repository for its current
terms.

## Community tweaks and hook research

- **[WAOSVersion](https://github.com/551UK/WAOSVersion)** by **551UK**
  - No license file was present in the upstream snapshot reviewed.
  - Used for: the hook-switch architecture, settings and diagnostics patterns,
    `Rebind.c` (itself adapted from WAImmortal), hook-safety checks,
    `WABanner.m` banner/alert filtering, local OS query hooks,
    `SystemVersion.plist` readers, User-Agent rewriting, the device firmware
    table, and optional jailbreak/expiry hook targets. Much of `Tweak.m`,
    `WABanner.m`, `Rebind.c`, `HookSafety.h`, `HTTPUserAgent.h`,
    `StatusDiagnostics.h` and `WALFSettings.h` is adapted from this project.

- **[WAImmortal](https://github.com/teebee1337/WAImmortal)** by **teebee1337
  (TurkBro)**
  - License: MIT, Copyright (c) 2026 TurkBro.
  - Used for: the symbol-rebinding approach in `Rebind.c` (via WAOSVersion's
    adaptation), device-profile concepts, and the optional jailbreak-flag and
    expiry hook targets.

- **[Axolotl for WhatsApp](https://github.com/Aeneon/Axolotl)** by **Aeneon /
  MacThemes**
  - No license file was present in the upstream snapshot reviewed.
  - Used for: the WhatsApp app-version spoofing approach and hook targets
    (`WABuildVersion`, `WABuildHash`, `WABuildDate`, `WAAppExpirationDate`,
    the `WAPBClientPayload_UserAgent_AppVersion` accessors, and
    `WAMessage needsLocalNotification`), plus configurable preferences ideas.
    No Axolotl source code is copied; the hook targets and behaviour were
    reimplemented for this project.

- **[blockWAUpdates](https://github.com/0xkuj/blockWAUpdates)** by **0xkuj**
  - License: GNU General Public License v3.0.
  - Used for: behavioural reference only (hiding the WhatsApp "update"
    banner). No blockWAUpdates source code is included in this project.

- **[fckzck](https://github.com/ifilipis/fckzck)** by **ifilipis**
  - No license file was present in the upstream snapshot reviewed.
  - Used for: behavioural reference only (the fixed app-version spoof and the
    `WAAppExpirationDate` / build-expiry hooks). The app-version spoof here is
    configurable rather than fixed, and no fckzck source code is copied.

- **[FckZck-Revival](https://github.com/elpapafrita23/FckZck-Revival)** by
  **elpapafrita23**
  - No license file was present in the upstream snapshot reviewed.
  - Used for: the companion history-sync bootstrap, `history_sync_timeout`
    workaround and full-history request
    (`WACompanionRegistration.CompanionBootstrapLoading`,
    `WAHistorySyncCompanionService`, `WAAccountCleaner`,
    `WADevicePairingSession` and `DeviceProps` / `HistorySyncConfig` hooks)
    that prevents WhatsApp from unloading a linked companion device after the
    "Loading chats" timeout and makes the primary send the full chat history.
    Also the local `NSBundle` version-spoof pattern. The implementation here
    is re-expressed with validated Objective-C runtime hooks.

- **[WALegacy](https://github.com/dayanch96/WALegacy)** by **dayanch96**
  - No license file was present in the upstream snapshot reviewed.
  - Used for: the getter-only approach to spoofing
    `WAPBClientPayload_UserAgent_AppVersion` (`primary`, `secondary`,
    `tertiary`, `quaternary` return the spoofed values directly). Replacing
    the generated protobuf setters caused a launch crash on WhatsApp 25.1.83;
    the getter-only approach avoids it.

- **[WAMsgFix](https://github.com/551UK/WAMsgFix)** by **551UK**
  - License: MIT, Copyright (c) 2026 551.UK.
  - Used for: the outgoing message reporting-token fix — hooking
    `WAABProperties integerForKey:defaultValue:` and raising only AB property
    `8860` (`rt_sender_reporting_token_version`) to at least version `2` —
    plus the post-launch hook timing and signature-validation approach. The
    implementation is re-expressed in this project's validated
    runtime-hook style and reports to Hook Status.

## Build and runtime dependencies

These are not part of this repository and are installed separately:

- [Theos](https://github.com/theos/theos) — build system used by the Makefile.
- [Theos SDKs](https://github.com/theos/sdks) — patched iOS SDK used by CI.
- [ldid](https://github.com/ProcursusTeam/ldid) — ad-hoc signing in CI.
- [dpkg](https://git.dpkg.org/cgit/dpkg/dpkg.git) — Debian package creation in CI.
- Apple's iOS SDK headers (via Theos) — not redistributed here.
- MobileSubstrate-compatible tweak injection and PreferenceLoader, provided
  by the jailbreak and listed as package dependencies in `control`.
- GitHub Actions, used to build and upload the release packages.

## License texts

- MIT license texts for WAImmortal and WAMsgFix are included in
  [`THIRD_PARTY_LICENSES.md`](THIRD_PARTY_LICENSES.md).
- GPLv3 applies to blockWAUpdates; no blockWAUpdates code is included here.
- See each linked repository for its current license and terms.

# Third-party notices

WhatsAppLegacyFix is an independent, community-built tweak. It is not
affiliated with, endorsed by, or sponsored by WhatsApp LLC or Meta Platforms,
Inc. "WhatsApp" and "WhatsApp Business" are trademarks of Meta Platforms, Inc.

The implementation was written for this project, but it is based on research
into the following community tweaks. Their authors deserve credit for
documenting the hooks and behaviours that make WhatsApp work on older iOS
versions. Full source links and a per-project breakdown are in
[`SOURCES.md`](SOURCES.md).

## WAImmortal (MIT)

- Project: [WAImmortal](https://github.com/teebee1337/WAImmortal) (TurkBro / teebee1337)
- License: MIT, Copyright (c) 2026 TurkBro
- Used for: the symbol-rebinding approach in `Rebind.c` (via WAOSVersion's
  adaptation), device-profile concepts, and the optional jailbreak-flag and
  expiry hook targets.

```text
MIT License

Copyright (c) 2026 TurkBro

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## WAOSVersion (551UK)

- Project: [WAOSVersion](https://github.com/551UK/WAOSVersion) by 551UK
- Used for: the hook-switch architecture, settings and diagnostics patterns,
  `Rebind.c` (itself adapted from WAImmortal), hook-safety checks,
  banner/alert filtering (`WABanner.m`), local OS query hooks,
  `SystemVersion.plist` readers, User-Agent rewriting, device firmware table
  and the optional jailbreak/expiry hook targets. Much of `Tweak.m`,
  `WABanner.m`, `Rebind.c`, `HookSafety.h`, `HTTPUserAgent.h`,
  `StatusDiagnostics.h` and `WALFSettings.h` is adapted from this project.
- License: no license file was included in the upstream snapshot reviewed
  while building this project. All credit for the original ideas and code
  belongs to its author. If you redistribute this work, check the upstream
  repository for license terms and comply with them.

## Axolotl (macthemes)

- Project: [Axolotl for WhatsApp](https://github.com/Aeneon/Axolotl) by Aeneon / macthemes
- Used for: the WhatsApp app-version spoofing approach (`WABuildVersion`,
  `WABuildHash`, `WABuildDate`, `WAAppExpirationDate`, the
  `WAPBClientPayload_UserAgent_AppVersion` accessors, and
  `WAMessage needsLocalNotification`). No Axolotl source code is copied; the
  hook targets and behaviour were reimplemented for this project.
- License: no license file was included in the upstream snapshot reviewed
  while building this project. Check the upstream repository before
  redistributing.

## blockWAUpdates (0xkuj)

- Project: [blockWAUpdates](https://github.com/0xkuj/blockWAUpdates) by 0xkuj
- License: GNU General Public License v3.0
- Used for: behavioural reference only (hiding the WhatsApp "update" banner).
  No blockWAUpdates source code is included in this project.

## fckzck

- Project: [fckzck](https://github.com/ifilipis/fckzck) by ifilipis
- Used for: behavioural reference only (the fixed app-version spoof and the
  `WAAppExpirationDate` / build-expiry hooks). The app-version spoof here is
  configurable rather than fixed, and no fckzck source code is copied.
- License: no license file was included in the upstream snapshot reviewed
  while building this project. Check the upstream repository before
  redistributing.

## FckZck-Revival (elpapafrita23)

- Project: [FckZck-Revival](https://github.com/elpapafrita23/FckZck-Revival)
- Used for: the companion history-sync bootstrap, `history_sync_timeout`
  workaround and full-history request (`WACompanionRegistration.CompanionBootstrapLoading`,
  `WAHistorySyncCompanionService`, `WAAccountCleaner`,
  `WADevicePairingSession` and `DeviceProps` / `HistorySyncConfig` hooks) that
  prevents WhatsApp from unloading a linked companion device after the
  "Loading chats" timeout and makes the primary send the full chat history.
  Also the local `NSBundle` version-spoof pattern. The
  implementation here is re-expressed with validated Objective-C runtime
  hooks.
- License: no license file was included in the upstream snapshot reviewed
  while building this project. Check the upstream repository before
  redistributing.

## WALegacy (dayanch96)

- Project: [WALegacy](https://github.com/dayanch96/WALegacy) by dayanch96
- Used for: the getter-only approach to spoofing
  `WAPBClientPayload_UserAgent_AppVersion` (`primary`, `secondary`,
  `tertiary`, `quaternary` return the spoofed values directly). Replacing the
  generated protobuf setters crashed WhatsApp 25.1.83 at launch.
- License: no license file was included in the upstream snapshot reviewed
  while building this project. No WALegacy source code is copied; the hook
  approach was reimplemented. Check the upstream repository before
  redistributing.

## WAMsgFix (551UK, MIT)

- Project: [WAMsgFix](https://github.com/551UK/WAMsgFix) by 551UK
- License: MIT, Copyright (c) 2026 551.UK
- Used for: the outgoing message reporting-token fix (`WAABProperties`
  `integerForKey:defaultValue:` for AB property `8860`,
  `rt_sender_reporting_token_version`, raised to at least version 2) and the
  post-launch hook-install timing/validation approach. The implementation here
  is re-expressed in this project's validated-runtime-hook style and reports
  to Hook Status.

```text
MIT License

Copyright (c) 2026 551.UK

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Apple headers and Theos

This project builds with [Theos](https://github.com/theos/theos) and the
patched [Theos SDKs](https://github.com/theos/sdks) using Apple's iOS SDK
headers. Those are not redistributed here. Theos and the SDKs are available
under their own licenses.

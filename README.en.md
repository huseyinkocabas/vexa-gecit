# Vexa Geçit

**A Discord and Roblox access app for macOS that leaves your Mac's settings intact.** It is not a VPN: your traffic does not leave the country and it does not slow your connection down the way a VPN does. Geçit only changes how the start of a blocked connection is sent, so the internet provider's filter cannot read it.

[Türkçe](README.md) · Version 0.3.1 · macOS 14 or later · Apple Silicon and Intel

Geçit was built for the Discord and Roblox blocks in Türkiye. Its interface is in Turkish.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/gecit-demo-koyu.gif">
    <img src="docs/gecit-demo-acik.gif" width="416" alt="Geçit's main window: Off, Connecting, Connected and Diagnostics screens in turn">
  </picture>
  <br>
  <sub>Start → Connecting → Discord and Roblox reachable → Diagnostics. The frames were drawn by the app's preview mode with sample data.</sub>
</p>

## Download and install

1. Download `Vexa-Gecit-<version>-universal.dmg` from the [Releases](../../releases) page.
2. Open the DMG and drag **Vexa Geçit** into **Applications**.
3. macOS warns you the first time you open Geçit, because the app is not notarized by Apple. Go to **System Settings → Privacy & Security** and choose **Open Anyway** for Geçit.
4. Press **Başlat** (Start). The first time, macOS asks once for administrator approval to install the helper service.

To check that the download was not altered, put the DMG, the ZIP and the `.sha256` file in one folder and run:

```sh
shasum -a 256 -c Vexa-Gecit-<version>-universal.sha256
```

### Updating

When a new version is out, a **Yeni sürüm** (new version) strip appears on Geçit's main screen. **İndir** (Download) opens the release on this page. Drag the new Geçit from the DMG over the old one in Applications. Each release is signed anew, so the first **Başlat** asks once more for administrator approval for the helper service. You can turn the check off under **Ayarlar → Güncellemeler** (Settings → Updates).

## Test status

| What | Result | Date |
| --- | --- | --- |
| Discord: messages and voice calls (opened with Geçit's **Aç** button) | ✅ Works, clear audio | 11 and 20 December 2026 |
| Roblox: signing in and joining a game | ✅ Works | 20 December 2026 |
| Discord voice when Discord is opened normally, with only the system setting | ❌ Doesn't work, use the **Aç** button | 20 December 2026 |
| Intel Mac | Not tested | |

If you tried it with another internet provider, please share the result in an issue.

## Why Geçit?

There are other DPI tools for macOS. Most of them bundle a ready-made engine (SpoofDPI, ByeDPI, zapret) or send all traffic through a virtual network interface. What Geçit does differently:

| | Geçit |
| --- | --- |
| **Engine** | Its own engine. Encrypted DNS, TLS parsing and the proxy are written in Swift; no outside program is downloaded. |
| **Scope** | Discord and Roblox have separate switches. A service you turn off is not routed at all, and the rest of your traffic goes as usual. |
| **System settings** | Only the proxy auto-configuration (PAC) setting changes, and it is restored on Stop or quit. System DNS, network routes, the firewall and certificates are left alone. |
| **Roblox** | The proxy is given only to the Roblox Player process that Geçit opens; other apps are not affected. |
| **Profile choice** | Finds the method that works on your network and remembers it per network. Recovers after sleep and network changes. |
| **Security** | The privileged helper only takes commands from the Geçit app whose code signature was pinned at install time. The engine's control endpoints require a random key. |
| **Privacy** | No telemetry, no account, no remote server. The only outside request is a once-a-day "what is the latest version?" question to GitHub, which you can turn off in Settings. Diagnostic logs never contain passwords, cookies or session tokens. |
| **Tests** | 93 automated tests run on GitHub with every change. |

The limits are clear too: Geçit does not carry UDP traffic. Roblox game traffic and Discord voice go directly. If your network also blocks UDP, Geçit cannot get around that.

## Building from source

```sh
bash Scripts/test.sh
bash Scripts/build-app.sh
```

The output is `build/Vexa Geçit.app`, plus `Vexa-Gecit-<version>-universal.zip`, `Vexa-Gecit-<version>-universal.dmg` and `Vexa-Gecit-<version>-universal.sha256` in `dist/Vexa Geçit <version>/`. Upload only these three files to a GitHub release. The default build is Universal 2 (arm64 + x86_64). For a quicker local build, use `GECIT_ARCH=arm64 bash Scripts/build-app.sh`; its output goes to `dist/yerel-arm64/` so it can't be mixed up with release files. The package is ad hoc signed; there is no Developer ID signature or notarization.

The full technical documentation (network paths, diagnostics, Roblox details) is in the [Turkish README](README.md).

## Disclaimer

Geçit is not affiliated with, endorsed by or connected to Discord or Roblox.

## License

The source code is released under the [MIT License](LICENSE): you may use, change and redistribute it, as long as you keep the license text and copyright line. The software is provided "as is", without warranty.

The "Vexa Media" name and the Vexa logos in `Packaging/Marka/` are not covered by this license. If you reuse the code in your own app, remove the logo or replace it with your own.

# Changelog

All notable changes to this project are documented in this file.

## [Unreleased]

## [0.3.0] - 2026-12-28

### Added
- **Wi-Fi Hotspot:** Full hotspot creation and management directly from the app
- **Enterprise Wi-Fi:** Support for 802.1X WPA2/WPA3-Enterprise networks
- **QR Code Sharing:** Share saved Wi-Fi networks and active hotspots by QR code
- **VPN Management:** Built-in creation and editing for OpenVPN and WireGuard profiles
- **Localization:** Multi-language support with Spanish (`es`) and Italian (`it`) translations
- **Nix Flake:** Native Nix and NixOS packaging support (#16)

### Changed
- **Refreshed UI:** Redesigned Saved Profiles, unified IP configuration forms, and added clearer loading and error feedback
- **Theming:** Simplified theme customization with an always-available built-in default fallback
- **Multi-Adapter Wi-Fi:** Improved network handling across multiple Wi-Fi radios and hidden networks

### Security
- **Hardened Hotspot Permissions:** Isolated privileged hotspot actions behind a dedicated helper with stricter polkit defaults and keyring-backed password storage

### Fixed
- **Hyprland 0.57+ Compatibility:** Fixed popup layering so clicks inside the panel are no longer intercepted
- **Dismiss Overlay Theming (#18):** Prevented user GTK4 themes from turning the transparent backdrop opaque
- **Hotspot Internet Sharing:** Fixed DNS forwarding issues that caused clients to report no internet
- **System Installs:** Fixed passwordless polkit detection and SELinux contexts on system installs
- **General Stability:** Improved reliability across VPN editing, rapid toggle interactions, and background refreshes

## [0.2.0] - 2026-04-29

### Added
- **Theming:** Built-in `catppuccin` theme (contributed by @alba4k)
- **Logging:** File-based logging with configurable levels  
- **CLI Utilities:** `--version` for version info, `--quit` to stop the daemon  

### Changed
- **UI/UX:** Stabilized Wi-Fi list rendering and improved network sorting priority  
- **UI/UX:** Disabled controls (Wi-Fi toggle, Add Network, refresh) when Flight Mode or adapter is off  
- **UI/UX:** Replaced combined lock icons with signal icon + padlock indicator  
- **UI/UX:** Added password visibility toggle in Add Network  
- **UI/UX:** Moved Flight Mode toggle to “More actions” menu  
- **Theming Architecture:** Switched to CSS variables

### Fixed
- **Ghost Networks:** Removed out-of-range saved profiles from available networks  
- **Popup/Focus Handling:** Fixed keyboard focus loss and improved click-away dismissal
- **Menu States:** Corrected stale active tab states  
- **Expand/Collapse Icons:** Fixed swapped arrow indicators  
- **Security:** Prevented recursion and directory traversal in CSS inliner

## [0.1.0] - 2026-04-17

### Added
- Initial public release of the `hypr-network-manager`.
- Comprehensive core network management: Wi-Fi, Ethernet, and VPN profiles.

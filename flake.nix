{
  description = "A GTK4-based network manager for Hyprland";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
  };

  outputs =
    { self, nixpkgs }:
    let
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
      ];

      forAllSystems = f: nixpkgs.lib.genAttrs supportedSystems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      packages = forAllSystems (pkgs: {
        hypr-network-manager = pkgs.stdenv.mkDerivation {
          pname = "hypr-network-manager";
          version = "0.3.0";

          src = ./.;

          nativeBuildInputs = with pkgs; [
            gettext
            meson
            ninja
            pkg-config
            vala
            glib
            wrapGAppsHook4
          ];

          buildInputs = with pkgs; [
            bash
            gtk4
            gtk4-layer-shell
            json-glib
            libsecret
            libnl
            networkmanager
          ];

          mesonFlags = [
            "-Dhelper-extra-path=${
              pkgs.lib.makeBinPath (
                with pkgs;
                [
                  bash
                  coreutils
                  dnsmasq
                  gawk
                  gnugrep
                  gnused
                  hostapd
                  iproute2
                  iptables
                  iw
                  networkmanager
                  procps
                  systemd
                  util-linux
                  which
                ]
              )
            }"
          ];

          nativeCheckInputs = with pkgs; [
            util-linux
          ];

          doCheck = true;
          dontWrapGApps = true;

          postInstall = ''
            install -Dm644 "$src/dotfiles/hypr-network-manager/config.json" \
              "$out/etc/xdg/hypr-network-manager/config.json"
            install -dm755 "$out/etc/xdg/hypr-network-manager/themes"
            cp -r "$src/dotfiles/hypr-network-manager/themes/." \
              "$out/etc/xdg/hypr-network-manager/themes/"
          '';

          preFixup = ''
            gappsWrapperArgs+=(
              --prefix XDG_CONFIG_DIRS : "$out/etc/xdg"
              --prefix PATH : "${
                pkgs.lib.makeBinPath (
                  with pkgs;
                  [
                    procps
                    iw
                  ]
                )
              }"
            )
          '';

          postFixup = ''
            wrapGApp "$out/bin/hypr-network-manager"
          '';

          meta = {
            description = "A GTK4-based network manager for Hyprland";
            homepage = "https://github.com/hypr-nm/hypr-network-manager";
            license = pkgs.lib.licenses.gpl3Plus;
            platforms = supportedSystems;
            mainProgram = "hypr-network-manager";
          };
        };

        default = self.packages.${pkgs.stdenv.hostPlatform.system}.hypr-network-manager;
      });

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          inputsFrom = [ self.packages.${pkgs.stdenv.hostPlatform.system}.hypr-network-manager ];

          packages = with pkgs; [
            vala-language-server
            uncrustify
          ];
        };
      });
    };
}

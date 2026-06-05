{
  description = "Time management utility for GNOME based on the pomodoro technique (GTK4 fork of gnome-pomodoro)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
      pkgsFor = system: nixpkgs.legacyPackages.${system};

      focus-timer =
        pkgs:
        pkgs.stdenv.mkDerivation (finalAttrs: {
          pname = "focus-timer";
          version = "1.1.3";

          src = self;

          # Compile schemas into the package's namespaced schema dir so the glib
          # setup hook (which relocates schemas to avoid conflicts) can find them.
          preFixup = ''
            glib-compile-schemas ${pkgs.glib.makeSchemaPath "$out" "${finalAttrs.pname}-${finalAttrs.version}"}
          '';

          nativeBuildInputs = with pkgs; [
            meson
            ninja
            gettext
            gobject-introspection
            libxml2
            pkg-config
            vala
            wrapGAppsHook4
            desktop-file-utils
            wayland-scanner
          ];

          buildInputs = with pkgs; [
            glib
            gtk4
            libadwaita
            libpeas2
            gom
            sqlite
            cairo
            pango
            graphene
            json-glib
            wayland
            gsettings-desktop-schemas
            gst_all_1.gstreamer
            gst_all_1.gst-plugins-base
            gst_all_1.gst-plugins-good
          ];

          meta = {
            homepage = "https://github.com/focustimerhq/focustimer";
            description = "Time management utility for GNOME based on the pomodoro technique (GTK4 fork of gnome-pomodoro)";
            mainProgram = "focus-timer";
            license = pkgs.lib.licenses.gpl3Plus;
            platforms = pkgs.lib.platforms.linux;
          };
        });
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
        in
        {
          focus-timer = focus-timer pkgs;
          default = focus-timer pkgs;
        }
      );

      devShells = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
        in
        {
          default = pkgs.mkShell {
            inputsFrom = [ self.packages.${system}.focus-timer ];
          };
        }
      );

      formatter = forAllSystems (system: (pkgsFor system).nixfmt);
    };
}

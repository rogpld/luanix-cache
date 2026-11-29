{
  description = "Packages built and published to the luanix binary cache";

  inputs = {
    emacs-overlay.url = "github:nix-community/emacs-overlay";
    nixpkgs.follows = "emacs-overlay/nixpkgs";
  };

  outputs =
    { nixpkgs, emacs-overlay, ... }:
    let
      systems = [
        "aarch64-darwin"
        "x86_64-linux"
      ];
      forAllSystems =
        f:
        nixpkgs.lib.genAttrs systems (
          system:
          f (
            import nixpkgs {
              inherit system;
              overlays = [ emacs-overlay.overlays.default ];
            }
          )
        );
    in
    {
      packages = forAllSystems (pkgs: {
        emacs-personal =
          (pkgs.emacs-igc.override (
            {
              withImageMagick = true;
              withCompressInstall = false;
            }
            // pkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
              withGTK3 = true;
            }
          )).overrideAttrs
            (old: {
              configureFlags = old.configureFlags ++ [ "--without-pop" ];
            });
      });
    };
}

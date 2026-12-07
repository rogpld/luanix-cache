{
  description = "Packages built and published to the luanix binary cache";

  inputs = {
    emacs-overlay.url = "github:nix-community/emacs-overlay";
    nixpkgs.follows = "emacs-overlay/nixpkgs";
    mps-src = {
      url = "github:Ravenbrook/mps";
      flake = false;
    };
  };

  outputs =
    {
      nixpkgs,
      emacs-overlay,
      mps-src,
      ...
    }:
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
      packages = forAllSystems (
        pkgs:
        let
          mps = pkgs.stdenv.mkDerivation {
            pname = "mps";
            version = "master-${mps-src.shortRev or "dirty"}";
            src = mps-src;
            buildPhase = ''
              runHook preBuild
              cd code
              $CC -c -O2 mps.c
              $AR rvs libmps.a mps.o
              runHook postBuild
            '';
            installPhase = ''
              runHook preInstall
              mkdir -p $out/include $out/lib
              cp mps*.h $out/include/
              cp libmps.a $out/lib/
              runHook postInstall
            '';
          };
          notMps = drv: (drv.pname or "") != "mps";
        in
        {
          inherit mps;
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
                buildInputs = builtins.filter notMps old.buildInputs ++ [ mps ];
                configureFlags = old.configureFlags ++ [ "--without-pop" ];
                postPatch = (old.postPatch or "") + ''
                  substituteInPlace lisp/ffap.el \
                    --replace-fail '(not (zerop (ignore-errors' '(not (eql 0 (ignore-errors'
                '';
                buildPhase = ''
                  runHook preBuild
                  make -j$NIX_BUILD_CORES SHELL=$SHELL $makeFlags "''${makeFlagsArray[@]}" lisp
                  make -j$NIX_BUILD_CORES SHELL=$SHELL $makeFlags "''${makeFlagsArray[@]}" $buildFlags "''${buildFlagsArray[@]}"
                  runHook postBuild
                '';
              });
        }
      );
    };
}

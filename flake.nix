{
  description = "Local checks for jj and git repositories: a pre-push gate and an on-demand CI runner";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs =
    { self, nixpkgs }:
    let
      inherit (nixpkgs) lib;

      # The release this tree follows: the last of jj-ci, kept on v1.x.
      release = "1.2.1";
      date = builtins.match "(.{4})(.{2})(.{2}).*" self.lastModifiedDate;
      version = "${release}-unstable-${lib.concatStringsSep "-" date}";

      forAllSystems = lib.genAttrs [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      package = pkgs: pkgs.callPackage ./nix/package.nix { inherit version; };
    in
    {
      overlays.default = final: _prev: { jj-ci = package final; };

      packages = forAllSystems (system: {
        default = package nixpkgs.legacyPackages.${system};
      });

      apps = forAllSystems (system: {
        default = {
          type = "app";
          program = lib.getExe self.packages.${system}.default;
          meta.description = "Run jj-ci";
        };
      });

      checks = forAllSystems (system: {
        package = self.packages.${system}.default;
        smoke = nixpkgs.legacyPackages.${system}.callPackage ./nix/smoke-test.nix {
          jj-ci = self.packages.${system}.default;
        };
      });

      homeModules.default = import ./nix/home-manager.nix { inherit version; };
    };
}

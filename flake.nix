{
  description = "NixOS configurations for avocado, g8way, headless and mars (ZFS, disko, deployed via nixos-anywhere)";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    # Security bridge for Tailscale ONLY (modules/tailscale.nix): the admin
    # console flagged < 1.104.5 as vulnerable, nixos-unstable still had 1.104.4,
    # and 1.104.5 needs Go 1.27, which our nixpkgs lacks (so a plain src
    # override can't work). Pinned to an exact master rev whose tailscale is
    # already on cache.nixos.org. modules/tailscale.nix picks whichever of the
    # two is newer, so once `just update nixpkgs` catches up this is dead
    # weight: delete it then (and its docs in docs/src/content/docs/platform/networking.md).
    nixpkgs-tailscale.url = "github:nixos/nixpkgs/009ded828c9c04e0b999850022ef8a2f9dff4ba1";

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Used as: nix run github:nix-community/nixos-anywhere
    nixos-anywhere = {
      url = "github:nix-community/nixos-anywhere";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Zerodha Kite MCP server — a Go MCP server for the Kite Connect trading
    # API, deployed on the cluster at avocado:<nodeport> (tailnet only). Pinned
    # source only (flake = false); built by pkgs/zerodha-kite. Bump: `just
    # update kite-mcp-server`, then recompute vendorHash in
    # pkgs/zerodha-kite/default.nix. Named "zerodha-kite" everywhere to avoid
    # collision with the Kite k8s dashboard (k8s/kite).
    kite-mcp-server = {
      url = "github:zerodha/kite-mcp-server";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      disko,
      ...
    }@inputs:
    let
      forAllSystems = nixpkgs.lib.genAttrs [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
        "x86_64-darwin"
      ];
    in
    {
      nixosConfigurations.avocado = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit inputs; };
        modules = [
          disko.nixosModules.disko
          ./hosts/avocado
        ];
      };

      # k3s agents (workers) joining avocado's control plane. g8way doubles as
      # the Cinnamon jumpbox; headless is a disposable laptop worker; mars is
      # a laptop worker with a healthy disk, so pinned workloads may keep
      # their volumes there.
      nixosConfigurations.g8way = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit inputs; };
        modules = [
          disko.nixosModules.disko
          ./hosts/g8way
        ];
      };

      nixosConfigurations.headless = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit inputs; };
        modules = [
          disko.nixosModules.disko
          ./hosts/headless
        ];
      };

      nixosConfigurations.mars = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit inputs; };
        modules = [
          disko.nixosModules.disko
          ./hosts/mars
        ];
      };

      # Standalone Home Manager config, so `nh home switch` works for
      # home-only iteration without a full `nixos-rebuild`. The same
      # ./home/rithviknishad module is also deployed system-wide via
      # modules/home-manager.nix during `nh os switch`.
      homeConfigurations."rithviknishad@avocado" = inputs.home-manager.lib.homeManagerConfiguration {
        pkgs = import nixpkgs {
          system = "x86_64-linux";
          config.allowUnfree = true;
        };
        extraSpecialArgs = { inherit inputs; };
        modules = [ ./home/rithviknishad ];
      };

      # Buildable packages. `*-image` are the OCI tarballs k3s preloads (see
      # modules/zerodha-kite.nix); `*-app` are the built
      # apps on their own.
      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};

          zerodha-kite = pkgs.callPackage ./pkgs/zerodha-kite {
            src = inputs.kite-mcp-server;
            version = inputs.kite-mcp-server.shortRev or "dev";
          };
        in
        {
          zerodha-kite-app = zerodha-kite.app;
        }
        // nixpkgs.lib.optionalAttrs pkgs.stdenv.isLinux {
          # dockerTools images build on Linux only.

          zerodha-kite-image = zerodha-kite.image;
        }
      );

      # `nix develop` — everything needed to work with this repo.
      devShells = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShellNoCC {
            packages = [
              pkgs.just
              pkgs.nixos-rebuild
              pkgs.sops
              pkgs.age
              pkgs.ssh-to-age
              pkgs.mkpasswd
              pkgs.nixfmt
              pkgs.git
              # `just box-*` ships files to lumine with --chown/--chmod, which
              # macOS's bundled openrsync doesn't support.
              pkgs.rsync
              pkgs.cloudflared
              pkgs.kubectl
              pkgs.kubernetes-helm
              pkgs.helmfile
              # The site in docs/ (Astro + Starlight): `just site-dev`,
              # `just site-check`. Same versions CI uses (package.json's
              # packageManager pins pnpm).
              pkgs.nodejs_22
              pkgs.pnpm
              inputs.nixos-anywhere.packages.${system}.default
            ];

            # Default the admin age key location so `sops` just works.
            # (Respects an already-set SOPS_AGE_KEY_FILE if you have one.)
            shellHook = ''
              export SOPS_AGE_KEY_FILE="''${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}"
              echo "avocado devshell ready — tools: sops age ssh-to-age mkpasswd nixos-anywhere nixfmt cloudflared kubectl helm helmfile rsync node pnpm"
              echo "SOPS_AGE_KEY_FILE=$SOPS_AGE_KEY_FILE"
            '';
          };
        }
      );

      # `nix fmt`
      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt);
    };
}

#
# Claude Code, built from a vendored upstream release manifest (./manifest.json)
# instead of nixpkgs', so it can track Anthropic's releases independently of
# the nixpkgs pin. A stale CLI gets new models gated off ("please update"), and
# bumping all of nixpkgs (kernel, ZFS, k3s on three nodes) just to chase a CLI
# release is the wrong trade.
#
# Bump with `just claude-code-update [version]`, which re-fetches the manifest
# (version + per-platform sha256) from downloads.claude.ai.
# modules/claude-code.nix uses the newer of this and nixpkgs' claude-code, so
# once a nixpkgs bump overtakes this pin, this is dead weight until the next
# claude-code-update.
#
# The recipe mirrors nixpkgs' plain-binary claude-code (as of our pin). Newer
# nixpkgs fetches zstd-compressed binaries (manifest.zst.json) instead, which is
# why this is a standalone derivation and not an override of pkgs.claude-code:
# an override would break the moment the nixpkgs recipe changed shape under it.
#
{
  lib,
  stdenvNoCC,
  fetchurl,
  installShellFiles,
  makeBinaryWrapper,
  autoPatchelfHook,
  alsa-lib,
  procps,
  ripgrep,
  bubblewrap,
  socat,
  versionCheckHook,
  writableTmpDirAsHomeHook,
}:
let
  stdenv = stdenvNoCC;
  baseUrl = "https://downloads.claude.ai/claude-code-releases";
  manifest = lib.importJSON ./manifest.json;
  platformKey = "${stdenv.hostPlatform.node.platform}-${stdenv.hostPlatform.node.arch}";
  platformManifestEntry = manifest.platforms.${platformKey};
in
stdenv.mkDerivation (finalAttrs: {
  pname = "claude-code";
  inherit (manifest) version;

  src = fetchurl {
    url = "${baseUrl}/${finalAttrs.version}/${platformKey}/${platformManifestEntry.binary}";
    sha256 = platformManifestEntry.checksum;
  };

  dontUnpack = true;
  dontBuild = true;
  __noChroot = stdenv.hostPlatform.isDarwin;
  # Otherwise the bun runtime is executed instead of the binary.
  dontStrip = true;

  nativeBuildInputs = [
    installShellFiles
    makeBinaryWrapper
  ]
  ++ lib.optionals stdenv.hostPlatform.isElf [ autoPatchelfHook ];

  strictDeps = true;

  # Same wrapper as nixpkgs: the store is read-only, so the self-updater is off
  # (updates come from `just claude-code-update`); ripgrep/procps for search and
  # process-tree kills; bubblewrap/socat for the Linux sandbox.
  installPhase = ''
    runHook preInstall

    installBin $src

    wrapProgram $out/bin/claude \
      --set DISABLE_AUTOUPDATER 1 \
      --set-default FORCE_AUTOUPDATE_PLUGINS 1 \
      --set DISABLE_INSTALLATION_CHECKS 1 \
      --set USE_BUILTIN_RIPGREP 0 \
      ${lib.optionalString stdenv.hostPlatform.isLinux ''
        --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ alsa-lib ]} \
      ''}--prefix PATH : ${
        lib.makeBinPath (
          [
            procps
            ripgrep
          ]
          ++ lib.optionals stdenv.hostPlatform.isLinux [
            bubblewrap
            socat
          ]
        )
      }

    runHook postInstall
  '';

  # Catches a release whose binary format changed (e.g. upstream dropping the
  # plain binaries for zstd-only) at build time, not on first run.
  doInstallCheck = true;
  nativeInstallCheckInputs = [
    writableTmpDirAsHomeHook
    versionCheckHook
  ];
  versionCheckKeepEnvironment = [ "HOME" ];
  versionCheckProgramArg = "--version";

  meta = {
    description = "Agentic coding tool that lives in your terminal";
    homepage = "https://github.com/anthropics/claude-code";
    changelog = "https://github.com/anthropics/claude-code/blob/main/CHANGELOG.md";
    license = lib.licenses.unfree;
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
    platforms = [
      "aarch64-darwin"
      "x86_64-darwin"
      "aarch64-linux"
      "x86_64-linux"
    ];
    mainProgram = "claude";
  };
})

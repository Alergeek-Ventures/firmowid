{ pkgs, config, ... }:

let
  # Owner of the Hex version; the lint job in ci.yml keeps CI and Containerfile.app in sync.
  hex-version = "2.8.0";

  # Shared with translations-prepare.yml, which installs Elixir without the whole devenv.
  beamPackages = import ./beam-packages.nix { inherit pkgs; };

  accent-cli-src = pkgs.fetchgit {
    url = "https://github.com/mirego/accent.git";
    rev = "d0bda12d64b9d9cb45102dccf07990296639cf35";
    hash = "sha256-QNKkrghlyhbTghMgtw491Wz0w3/2+wVMMxJt1jQG6hw=";
    sparseCheckout = [ "cli" ];
  };

  accent-cli = pkgs.buildNpmPackage {
    pname = "accent-cli";
    version = "0.19.0";
    src = accent-cli-src;
    sourceRoot = "${accent-cli-src.name}/cli";
    npmDepsHash = "sha256-WW7N+UPSVPCJGxg54prxMaLQGdNiBqAGZk0KKv9Zp+M=";
    npmBuildScript = "build";
    nodejs = pkgs.nodejs_26;
  };

  # Full official client archives, pinned to the release's SHA256SUMS.txt:
  # https://github.com/openai/tunnel-client/releases/download/v0.0.21/SHA256SUMS.txt
  tunnel-client-platforms = {
    x86_64-linux = {
      arch = "amd64";
      hash = "sha256-npGlOeOuHENtSZ8hah11FLPIbMd3kDL0GyoFgh10sDo=";
    };
    aarch64-linux = {
      arch = "arm64";
      hash = "sha256-eKUgLgc3GZIIoMPo98EjgFY0VGsKWHuDMDuXO39WrKY=";
    };
  };
  tunnel-client-system = pkgs.stdenv.hostPlatform.system;
  tunnel-client-platform =
    assert pkgs.lib.assertMsg (builtins.hasAttr tunnel-client-system tunnel-client-platforms)
      "OpenAI tunnel-client 0.0.21 is pinned only for x86_64-linux and aarch64-linux; other platforms need separately verified official release archives.";
    tunnel-client-platforms.${tunnel-client-system};

  tunnel-client = pkgs.stdenvNoCC.mkDerivation {
    pname = "tunnel-client";
    version = "0.0.21";
    src = pkgs.fetchurl {
      url = "https://github.com/openai/tunnel-client/releases/download/v0.0.21/tunnel-client-v0.0.21-linux-${tunnel-client-platform.arch}.zip";
      inherit (tunnel-client-platform) hash;
    };
    nativeBuildInputs = [ pkgs.unzip ];
    sourceRoot = ".";
    unpackPhase = ''
      runHook preUnpack
      unzip "$src"
      runHook postUnpack
    '';
    dontBuild = true;
    # Preserve the official static binaries rather than patching or stripping them.
    dontFixup = true;
    installPhase = ''
      runHook preInstall
      mkdir -p "$out/libexec/tunnel-client" "$out/bin"
      cp -r ./* "$out/libexec/tunnel-client/"
      chmod +x "$out/libexec/tunnel-client/tunnel-client" "$out/libexec/tunnel-client/cloudflared"
      ln -s "$out/libexec/tunnel-client/tunnel-client" "$out/bin/tunnel-client"
      runHook postInstall
    '';
    # Keep the matching companion and manifest adjacent, as upstream expects.
    # Only tunnel-client is on PATH; bundling does not enable Cloudflare or start a tunnel.
    meta = {
      description = "Official OpenAI Secure MCP Tunnel client";
      homepage = "https://github.com/openai/tunnel-client";
      license = pkgs.lib.licenses.asl20;
      platforms = builtins.attrNames tunnel-client-platforms;
      mainProgram = "tunnel-client";
    };
  };
in
{
  packages = with pkgs; [
    nodejs_26
    accent-cli
    beamPackages.elixir_1_20
    beamPackages.erlang
    infisical
    # Verifies the provenance of published translation snapshots.
    gh
    worktrunk
    # Keep in sync with the secret-scan image in ci.yml.
    betterleaks
    # For scripts/deps_update.py.
    osv-scanner
    bash
    curl
    jq

    # Build and native-library dependencies used by the application and npm tools.
    gcc
    gnumake
    pkg-config
    vips
    qpdf
    libxslt
    cacert

    # Builds native/script, which runs the assistant's scripts. Keep in sync with the image
    # of the script stage in deployment/Containerfile.app.
    cargo
    rustc
    rustfmt
    clippy

    # For dev.up.
    openssl
    postgresql
    tmux

    # For oxc.
    oxfmt
    oxlint
    tsgolint

    podman
    podman-compose

    # For mix stripe.listen.
    stripe-cli
  ]
  ++ lib.optionals stdenv.isLinux [
    tunnel-client
    glibcLocales
    # Linux-only file watching.
    inotify-tools
  ];

  # npm-distributed native binaries expect libstdc++ in the conventional location.
  env.LD_LIBRARY_PATH = pkgs.lib.makeLibraryPath [ pkgs.stdenv.cc.cc.lib ];

  # A versioned archive directory installs the pinned Hex instead of using ~/.mix.
  env.MIX_ARCHIVES = "${config.devenv.state}/mix-archives/hex-${hex-version}";
  enterShell = ''
    mix local.hex ${hex-version} --force --if-missing
    # .githooks/pre-push refuses a push that CI's lint job would reject. A hooks path or hooks that
    # the person already set stay.
    if [ -z "''${CI:-}" ] && command -v git > /dev/null && ! git config --get core.hooksPath > /dev/null &&
      ! ls "$(git rev-parse --git-common-dir)/hooks" 2> /dev/null | grep -qv '\.sample$'; then
      git config core.hooksPath .githooks || true
    fi
  '';

}

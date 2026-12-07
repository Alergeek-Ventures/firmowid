# Shared by devenv.nix and translations-prepare.yml, so both use the same Erlang and Elixir.
# CI requires .tool-versions and the Containerfile.app builder image to pin the same release.
{ pkgs }:

pkgs.beam29Packages

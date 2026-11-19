#!/usr/bin/env bash
# Moves a pkgs/craft-app.nix app module to another release: version, source hash
# and cargoHash. The file only changes once both hashes are known.
set -euo pipefail

repo=$1 file=$2 version=$3

name=$(grep -oP 'pname = "\K[^"]+' "$file")
echo "Bumping $name to $version"

hash=$(nix flake prefetch --json "github:storytold/$name/v$version" | jq -r .hash)

# Beside the original, so its relative import of pkgs/craft-app.nix still resolves.
draft=$file.bump
trap 'rm -f "$draft"' EXIT
sed -E -e "s|version = \"[^\"]+\";|version = \"$version\";|" \
  -e "s|( hash = )\"[^\"]+\";|\1\"$hash\";|" \
  -e "s|cargoHash = \"[^\"]*\";|cargoHash = \"\";|" "$file" >"$draft"

# The vendor build fails on the empty cargoHash and reports the one it wanted.
export DRAFT=$draft LOCK=$repo/flake.lock
cargoHash=$(nix build --no-link --impure --expr '
  let
    locked = (builtins.fromJSON (builtins.readFile (builtins.getEnv "LOCK"))).nodes.nixpkgs.locked;
    pkgs = import (builtins.fetchTree { inherit (locked) type url narHash; }) { };
    app = builtins.head (builtins.attrValues (import (builtins.getEnv "DRAFT")).apps);
  in (builtins.head (app.module { inherit pkgs; }).home.packages).cargoDeps' 2>&1 \
  | grep -oP 'got:\s+\K\S+' | head -1) || true
[[ -n $cargoHash ]] || { echo "No cargoHash reported for $name $version" >&2; exit 1; }

sed -i "s|cargoHash = \"\";|cargoHash = \"$cargoHash\";|" "$draft"
mv "$draft" "$file"
echo "$name $version: hash $hash, cargoHash $cargoHash"

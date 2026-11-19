#!/usr/bin/env bash
# What in the repo is behind upstream, as one JSON object for the updates popup:
#   pins    hand-built apps (pkgs/craft-app.nix) behind their newest release tag
#   inputs  flake inputs behind the branch or channel they track
#   apps    nixpkgs apps whose version moves with the next nixpkgs update
# Rows are { name, old, new, oldDate, newDate, behind, unit }; pins add file,
# inputs whether they track master. authed says whether gh was used.
# Versions come from git ls-remote; dates and counts from the GitHub API, which
# a row goes without when the API is unreachable or rate limited.
set -uo pipefail

repo=$1
lock=$repo/flake.lock
apps=$repo/modules/apps

# Logged-in gh gets 5000 API requests an hour, plain curl 60.
authed=false
if gh auth status >/dev/null 2>&1; then
  authed=true
  api() { timeout 15 gh api "$1" 2>/dev/null; }
else
  api() { curl -fsS --max-time 15 "https://api.github.com/$1" 2>/dev/null; }
fi

enabled() { grep -q 'enable = true; # Packages menu toggles this' "$1"; }

release_tags() {
  git ls-remote --tags --refs "https://github.com/$1" 'v*' 2>/dev/null \
    | sed 's|.*refs/tags/v||' | grep -E '^[0-9]+(\.[0-9]+)*$' | sort -V
}

pins=$(for f in "$apps"/*.nix; do
  enabled "$f" && grep -q craft-app.nix "$f" || continue
  name=$(grep -oP 'pname = "\K[^"]+' "$f")
  old=$(grep -oP 'version = "\K[^"]+' "$f")
  tags=$(release_tags "storytold/$name")
  new=$(tail -1 <<<"$tags")
  [[ -n $new && $new != "$old" && $(printf '%s\n%s\n' "$old" "$new" | sort -V | tail -1) == "$new" ]] || continue
  # Every release tag sorting above the pinned one.
  behind=$( { printf '%s\n' "$old"; printf '%s\n' "$tags"; } | sort -uV | sed "1,/^${old//./\\.}\$/d" | wc -l)
  dates=$(api "repos/storytold/$name/releases?per_page=100" \
    | jq -c 'map({key: .tag_name, value: (.published_at // "")[:10]}) | from_entries' 2>/dev/null)
  jq -nc --arg name "$name" --arg file "$f" --arg old "$old" --arg new "$new" \
    --argjson behind "$behind" --argjson dates "${dates:-{\}}" \
    '{name: $name, file: $file, old: $old, new: $new, behind: $behind, unit: "release",
      oldDate: ($dates["v" + $old] // ""), newDate: ($dates["v" + $new] // "")}'
done | jq -sc .)

# Commits between the locked and the newest revision, and the newest one's date.
github_row() {
  local name=$1 slug=$2 old=$3 new=$4 oldDate=$5 oldLabel=$6 newLabel=$7 behind newDate
  behind=$(api "repos/$slug/compare/$old...$new?per_page=1" | jq -r '.ahead_by // empty' 2>/dev/null)
  newDate=$(api "repos/$slug/commits/$new" | jq -r '.commit.committer.date // "" | .[:10]' 2>/dev/null)
  jq -nc --arg name "$name" --arg old "$oldLabel" --arg new "$newLabel" --arg oldDate "$oldDate" \
    --arg newDate "$newDate" --arg behind "$behind" \
    '{name: $name, old: $old, new: $new, oldDate: $oldDate, newDate: $newDate,
      behind: ($behind | tonumber? // null), unit: "commit"}'
}

inputs=$(jq -r '.nodes as $n | $n.root.inputs | to_entries[]
    | select(.value | type == "string") | $n[.value] as $node
    | [.key, $node.locked.type, ($node.locked.owner // "-"), ($node.locked.repo // "-"),
       ($node.locked.rev // "-"), ($node.locked.lastModified // 0), ($node.locked.url // "-"),
       ($node.original.type // "-"), ($node.original.ref // "-")] | @tsv' "$lock" \
  | while IFS=$'\t' read -r name type owner repoName rev modified url origType ref; do
    [[ $ref == - ]] && ref=""
    oldDate=$(date -d "@$modified" +%F)
    if [[ $type == github ]]; then
      new=$(git ls-remote "https://github.com/$owner/$repoName" "${ref:+refs/heads/$ref}" \
        2>/dev/null | awk '{ print $1; exit }')
      [[ -z $ref ]] && new=$(git ls-remote "https://github.com/$owner/$repoName" HEAD \
        2>/dev/null | awk '{ print $1; exit }')
      [[ -n $new && $new != "$rev" ]] || continue
      # master moves hundreds of commits a day, mostly ahead of the binary cache.
      github_row "$name" "$owner/$repoName" "$rev" "$new" "$oldDate" "${rev:0:7}" "${new:0:7}" \
        | jq -c --argjson master "$([[ $ref == master ]] && echo true || echo false)" '. + {master: $master}'
    elif [[ $origType == indirect && $url == https://releases.nixos.org/* ]]; then
      # The channel redirects to its current release: .../nixos-26.11pre1122823.04906337b6d5
      locked=${url%/*}
      release=$(curl -fsS -o /dev/null -w '%{redirect_url}' "https://channels.nixos.org/$ref")
      release=${release%/}
      [[ -n $release && $release != "$locked" ]] || continue
      github_row "$name" NixOS/nixpkgs "$rev" "${release##*.}" "$oldDate" \
        "${locked##*/nixos-}" "${release##*/nixos-}" \
        | jq -c --arg tarball "$release/${url##*/}" '. + {tarball: $tarball}'
    fi
  done | jq -sc .)

# App versions only move with nixpkgs, so compare against the release it would move to.
appsJson='[]'
NEW_TARBALL=$(jq -r '.[] | select(.name == "nixpkgs") | .tarball' <<<"$inputs")
if [[ -n $NEW_TARBALL ]]; then
  ATTRS=$(for f in "$apps"/*.nix; do
    # Hand-built and input-sourced apps do not move with nixpkgs.
    enabled "$f" && ! grep -qE 'craft-app\.nix|inputs\.' "$f" && basename "$f" .nix
  done | jq -Rsc 'split("\n") | map(select(. != ""))')
  OLD_URL=$(jq -r '.nodes.nixpkgs.locked.url' "$lock")
  OLD_HASH=$(jq -r '.nodes.nixpkgs.locked.narHash' "$lock")
  export NEW_TARBALL ATTRS OLD_URL OLD_HASH
  appsJson=$(nix eval --impure --json --expr '
    let
      env = builtins.getEnv;
      load = src: import src { config.allowUnfree = true; overlays = [ ]; };
      old = load (builtins.fetchTree { type = "tarball"; url = env "OLD_URL"; narHash = env "OLD_HASH"; });
      new = load (builtins.fetchTarball (env "NEW_TARBALL"));
      inherit (old) lib;
      # Files are named after the attribute, a set prefix joined by a dash
      # (kdePackages-kdenlive).
      paths = name:
        let parts = lib.splitString "-" name;
        in [ [ name ] [ (builtins.head parts) (lib.concatStringsSep "-" (builtins.tail parts)) ] ];
      version = pkgs: name:
        let
          found = builtins.filter (p: (builtins.tryEval (lib.hasAttrByPath p pkgs)).value) (paths name);
          r = builtins.tryEval (
            if found == [ ] then null else (lib.getAttrFromPath (builtins.head found) pkgs).version or null);
        in if r.success then r.value else null;
    in
      builtins.filter (a: a.old != null && a.new != null && a.old != a.new)
        (map (name: { inherit name; old = version old name; new = version new name; })
          (builtins.fromJSON (env "ATTRS")))' 2>/dev/null) || appsJson='[]'
fi

jq -nc --argjson pins "$pins" --argjson inputs "$inputs" --argjson apps "$appsJson" --argjson authed "$authed" \
  '{pins: $pins, inputs: ($inputs | map(del(.tarball))), apps: $apps, authed: $authed}'

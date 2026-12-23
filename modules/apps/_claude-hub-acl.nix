# Split from claude-hub.nix (no behavior change): the ACL oneshot script and
# the isolation check. The `_` prefix keeps import-tree from loading it as a
# module of its own; claude-hub.nix calls it as a plain function.
{
  pkgs,
  lib,
  cfg,
  userHome,
  stateDir,
  stateDirs,
  homeRepos,
  tools,
  fixState,
  q,
}:
{
  aclScript = pkgs.writeShellScript "hubd-acl" ''
    export PATH=${tools}
    ${lib.optionalString (homeRepos != [ ]) ''
      # Traverse only (no list, no read) so the repo path resolves.
      # First: it does not depend on the data disk.
      setfacl -m u:hubd:--x ${q userHome}
    ''}
    # Missing data disk (nofail) is not a failure of this oneshot.
    for _ in $(seq 60); do
      [ -d ${q stateDir} ] && break
      sleep 1
    done
    if [ ! -d ${q stateDir} ]; then
      echo "hubd-acl: ${stateDir} missing (data disk not mounted?), nothing more to do" >&2
      exit 0
    fi
    # The local dir is created by hand once: absent is not a failure here.
    ${lib.concatMapStrings (d: ''
      if [ -d ${q d} ]; then
        ${fixState d}
      fi
    '') stateDirs}
    for repo in ${lib.concatMapStringsSep " " q cfg.repos}; do
      if [ ! -d "$repo/.git" ]; then
        echo "hubd-acl: skip $repo (no .git)"
        continue
      fi
      # .git: recursive access ACL plus default ACL on directories so
      # objects hubd writes stay usable by tagp and the reverse.
      setfacl -R -m u:hubd:rwX,g:hubshare:rwX "$repo/.git"
      setfacl -R -d -m u:hubd:rwX,u:tagp:rwX,g:hubshare:rwX,m::rwX "$repo/.git"
      # Working tree (top dir included): merges rewrite tagp's tracked files.
      # Default ACL on dirs keeps new files writable for both users.
      # Pruned: .git (above), node_modules (pnpm hardlinks into tagp's
      # store, an ACL would change the store's inodes); symlinks skipped
      # (find does not follow them; e.g. nix `result`).
      # A failure (e.g. an immutable file) must not stop the other repos.
      if ! find "$repo" -xdev \( -path "$repo/.git" -o -name node_modules \) -prune \
        -o ! -type l -exec setfacl -m u:hubd:rwX,g:hubshare:rwX {} + \
        -type d -exec setfacl -m d:u:hubd:rwx,d:u:tagp:rwx,d:g:hubshare:rwx,d:m::rwx {} +; then
        echo "hubd-acl: $repo: working tree ACLs incomplete (see setfacl errors above)" >&2
      fi
      # No core.sharedRepository: it chmods new dirs g+s, which the unit's
      # RestrictSUIDSGID turns into EPERM (git worktree add fails).
    done
    # hub project add goes through hubd: file write plus dir write for the atomic rename.
    if [ -e ${q cfg.projectsFile} ]; then
      setfacl -m u:hubd:rw ${q cfg.projectsFile}
      setfacl -m u:hubd:rwx ${q (builtins.dirOf cfg.projectsFile)}
    fi
  '';

  checkIsolation = pkgs.writeShellScriptBin "hubd-check-isolation" ''
    export PATH=${lib.makeBinPath [ pkgs.coreutils ]}
    sudo=/run/wrappers/bin/sudo
    fail=0
    # Positive controls first: if sudo or the hubd user is broken every
    # probe would "fail" and a false PASS would follow.
    if ! "$sudo" -n -u hubd true; then
      echo "ABORT: 'sudo -n -u hubd true' failed (no passwordless sudo, user missing or nologin?): nothing was checked" >&2
      exit 2
    fi
    if ! "$sudo" -n -u hubd test -r /mnt/bigboi/dev; then
      echo "ABORT: hubd cannot read /mnt/bigboi/dev (data disk mounted? ACLs applied?): nothing was checked" >&2
      exit 2
    fi
    # Only probe paths that exist (checked as the invoking user, the owner),
    # otherwise a missing path would count as "denied".
    # Each probe must FAIL as hubd; success means a leak.
    denied() {
      for p in "$@"; do
        if [ ! -e "$p" ]; then
          echo "skip (absent): $p"
          continue
        fi
        if [ -d "$p" ]; then cmd=ls; else cmd=cat; fi
        if "$sudo" -n -u hubd "$cmd" "$p" >/dev/null 2>&1; then
          echo "LEAK: hubd can $cmd $p"
          fail=1
        fi
      done
    }
    denied ${userHome}/.ssh/id_* ${userHome}/.ssh
    denied ${userHome}/.claude ${userHome}/.claude.json ${userHome}/.config/hub
    denied ${userHome}/.gnupg ${userHome}/.mozilla ${userHome}/.bash_history
    denied ${userHome} /tmp/tmux-1000
    # This checks the host view (file permissions). The unit's own view has
    # a tmpfs home (ProtectHome=tmpfs): inspect it with
    # `sudo nsenter -t $(systemctl show -p MainPID --value hubd) -m ls ${userHome}`.
    if "$sudo" -n -u hubd test -w ${q stateDir}; then
      echo "ok: hubd writes ${stateDir}"
    else
      echo "WARN: hubd cannot write ${stateDir}"
    fi
    if [ "$fail" = 0 ]; then
      echo PASS
    else
      echo FAIL
      exit 1
    fi
  '';
}

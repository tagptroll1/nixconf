# claude-hub - managed by the Packages menu
#
# Package and service come from the hub repo (flake input `hub`, see flake.nix).
# `git+file` sees only committed or staged files: commit hub changes, then
# `nix flake update hub` here, or this keeps building the old revision.
#
# This machine is a runner (`hubd runner`) of the root hub at hub.ybmn.no: the
# root keeps the tasks and the UI, agents and their worktrees stay here. The unit
# only connects out; 127.0.0.1:8393 serves its own sessions.
#
# System scope: hubd runs as its own system user `hubd` so agents it spawns
# only reach what is granted below, not tagp's secrets. The `hub` CLI and
# hubctl stay in tagp's home and talk to the root with tagp's personal access
# token (~/.config/hub/token, created in the root UI). git and hooks stay local
# (-allow-remote): merge a task here with
#   HUB_ADDR=127.0.0.1:8393 HUB_TOKEN_FILE= hub task git FULL-ID merge PROJECT
#
# The runner's Kanidm API token is /var/lib/hubd/runner-token (owner hubd,
# 0600). systemd hands it to the daemon as a credential and hides the file from
# the unit: sessions run as hubd too and could otherwise read it.
#
# Projects are this machine's projects.json: edit it by hand, `hub project add`
# only reaches the root's own registry.
#
# Grants (nothing is "run as tagp"):
#   write  state dir, /var/lib/hubd, every services.hubd.repos path, projects.json
#   read   services.hubd.readPaths (+ extraHomeReadPaths, default none)
#   git    POSIX ACLs on each repo's .git and working tree (hubd-acl.service), group `hubshare`
#   nix    hubd in nix.settings.allowed-users
#   trust  git safe.directory for every services.hubd.repos path (git, libgit2/nix as hubd)
# tagp's tmux (/tmp/tmux-1000) is NOT reachable: the UI "Open" button stays
# unavailable on purpose.
#
# First login (hubd has its own claude login; no LoadCredential, claude
# refreshes and rewrites it, and the P5 token flag is gone):
#   sudo -u hubd env HOME=/var/lib/hubd CLAUDE_CONFIG_DIR=/var/lib/hubd/claude claude
#   then /login, exit, `sudo systemctl restart hubd`.
#
# MIGRATION from the old tagp user unit:
#   systemctl --user disable --now hubd        # BEFORE the switch
#   nh os switch -H tagp                        # log out/in: tagp joins hubshare
#   sudo chown -R hubd:hubshare /mnt/bigboi/dev/hub-state
#   sudo setfacl -R -m u:hubd:rwX,u:tagp:rwX,g:hubshare:rwX /mnt/bigboi/dev/hub-state
#   sudo setfacl -R -d -m u:hubd:rwX,u:tagp:rwX,g:hubshare:rwX,m::rwX /mnt/bigboi/dev/hub-state
#   (one-time, recursive; the unit only fixes the top dir on each start)
#   sudo systemctl start hubd-acl; then the claude login above; sudo systemctl restart hubd
# Merges rewrite tagp's tracked files: hubd-acl reapplies working tree ACLs on
# every boot/switch, so new files tagp makes get fixed there too (and by the
# default ACLs). node_modules is skipped: pnpm hardlinks it into tagp's store.
#
# Manual isolation check (also: hubd-check-isolation, prints PASS only if all fail):
#   sudo -u hubd cat /home/tagp/.ssh/id_*     # must fail
#   sudo -u hubd ls /home/tagp/.claude        # must fail
#   sudo -u hubd ls /home/tagp                # must fail (only --x traverse)
{ inputs, ... }:
{
  apps.claude-hub = {
    enable = true; # Packages menu toggles this
    scope = "system";
    module =
      {
        pkgs,
        lib,
        config,
        ...
      }:
      let
        cfg = config.services.hubd;
        user = "tagp";
        userHome = config.users.users.${user}.home;
        # hubd + hubctl + the `hub` command. The package wraps hubd's runtime
        # PATH (bwrap, git, tmux, nix, go, claude), so the unit sets none.
        hubPkg = inputs.hub.packages.${pkgs.stdenv.hostPlatform.system}.default;
        # tagp's `hub` (terminal session, `.mcp.json`) talks to the root. A wrapper,
        # so it needs no new login; set either variable to override, empty
        # HUB_TOKEN_FILE = send no token (the runner's loopback).
        hubCli = pkgs.symlinkJoin {
          name = "hub-cli-root";
          paths = [ hubPkg ];
          nativeBuildInputs = [ pkgs.makeWrapper ];
          postBuild = ''
            wrapProgram $out/bin/hub \
              --set-default HUB_ADDR ${rootUrl} \
              --set-default HUB_DIR /mnt/bigboi/dev/home \
              --run 'export HUB_TOKEN_FILE="''${HUB_TOKEN_FILE-$HOME/.config/hub/token}"'
          '';
        };
        # Worker / reviewer / commit-msg sessions all run at medium effort.
        # hubd runs claude --restricted (user settings ignored), so the flag rides on its claude.
        hubClaude = pkgs.symlinkJoin {
          name = "claude-code-hub";
          paths = [ pkgs.claude-code ];
          nativeBuildInputs = [ pkgs.makeWrapper ];
          postBuild = "wrapProgram $out/bin/claude --add-flags '--effort medium'";
        };
        # Service hubd: pnpm + node for the env prepare step (pnpm install --offline).
        hubdPkg = inputs.hub.lib.mkHubd {
          claude = hubClaude;
          extraPath = [
            pkgs.pnpm
            pkgs.nodejs
          ];
        };
        stateDir = "/mnt/bigboi/dev/hub-state";
        stateHome = "/var/lib/hubd";
        rootUrl = "https://hub.ybmn.no";
        runnerToken = "${stateHome}/runner-token";
        q = lib.escapeShellArg;

        underHome = p: lib.hasPrefix "${userHome}/" p;
        homeRepos = lib.filter underHome cfg.repos;
        # Outside tagp's home the path is plain; inside it needs a bind mount
        # because ProtectHome=tmpfs hides the rest of the home.
        plainRepos = lib.filter (p: !underHome p) cfg.repos;

        tools = lib.makeBinPath [
          pkgs.acl
          pkgs.coreutils
          pkgs.findutils
          pkgs.git
          pkgs.util-linux
        ];

        # Shared by the boot oneshot and (state part) the hubd start.
        waitState = ''
          # /mnt/bigboi is a nofail disk and hubd never creates a missing state
          # dir: wait here, fail after so Restart=on-failure retries.
          for _ in $(seq 60); do
            [ -d ${q stateDir} ] && break
            sleep 1
          done
          if [ ! -d ${q stateDir} ]; then
            echo "hubd: ${stateDir} missing (data disk not mounted?)" >&2
            exit 1
          fi
        '';

        # Top dir only: the tree under it can be huge, existing data gets the
        # one-time recursive command from the migration notes.
        fixState = ''
          # Disk root is 0700 tagp: traverse only so the state dir resolves.
          setfacl -m u:hubd:--x /mnt/bigboi
          chown hubd:hubshare ${q stateDir}
          chmod 2775 ${q stateDir}
          setfacl -m u:hubd:rwx,u:tagp:rwx,g:hubshare:rwx,m::rwx,d:u:hubd:rwx,d:u:tagp:rwx,d:g:hubshare:rwx,d:m::rwx ${q stateDir}
        '';

        # Root pre-start: runs outside the sandbox and before the unit's mount
        # namespace is built, so the data disk is mounted when it is set up.
        preStart = pkgs.writeShellScript "hubd-pre-start" ''
          export PATH=${tools}
          ${waitState}
          ${fixState}
        '';

        # Runs as hubd, not root: hubd owns these dirs and could swap them for
        # symlinks, which a root step would follow. Relinked on every start so a
        # switch that adds a repo applies it; the store file is read-only.
        gitLink = pkgs.writeShellScript "hubd-git-link" ''
          export PATH=${lib.makeBinPath [ pkgs.coreutils ]}
          mkdir -p ${q "${stateHome}/.config/git"}
          ln -sfn ${gitConfig} ${q "${stateHome}/.config/git/config"}
        '';

        # Repos are tagp-owned: git and libgit2 (nix git+file inputs) refuse
        # them as hubd without this. Listed one by one, never `*`.
        gitConfig = pkgs.writeText "hubd-gitconfig" ''
          [safe]
          ${lib.concatMapStringsSep "\n" (r: "\tdirectory = ${r}") cfg.repos}
        '';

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
          ${fixState}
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
      in
      {
        options.services.hubd = {
          repos = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [
              "/mnt/bigboi/dev/home"
              "${userHome}/nixos-dotfiles"
              "/mnt/bigboi/dev/C/mango"
              "/mnt/bigboi/dev/nix/nixos"
              "/mnt/bigboi/dev/rust/foreskin"
              "/mnt/bigboi/dev/go/nordeatransactionparser"
              "/mnt/bigboi/dev/go/kcal"
            ];
            # List EVERY registered project path: projects.json is not readable at
            # eval time. A repo missing here is read-only for hubd (no worktree merge)
            # and not a git safe.directory.
            description = "Absolute paths of registered repos hubd may write (.git ACLs, merges) and trusts as git safe.directory.";
          };
          readPaths = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [
              "/mnt/bigboi/dev"
              "/mnt/bigboi/Games"
              "/mnt/bigboi/Godot"
              "/mnt/bigboi/SteamLibrary"
              "/mnt/bigboi/Programming"
            ];
            description = "Directories hubd's sandboxes may read.";
          };
          extraHomeReadPaths = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            description = "Extra paths under tagp's home bind-mounted read-only for hubd.";
          };
          projectsFile = lib.mkOption {
            type = lib.types.str;
            default = "/mnt/bigboi/dev/home/projects.json";
            description = "Project registry hubd reads and rewrites.";
          };
        };

        config = {
          # `hub` CLI + hubctl for tagp, against the root.
          home-manager.users.${user}.home.packages = [ hubCli ];

          users.users.hubd = {
            isSystemUser = true;
            group = "hubd";
            home = stateHome;
            createHome = false; # StateDirectory creates it
            shell = "${pkgs.util-linux}/bin/nologin";
            description = "Claude Hub daemon";
          };
          users.groups.hubd = { };
          # Never add hubd to tagp's primary group: only this shared group.
          users.groups.hubshare.members = [
            user
            "hubd"
          ];

          # Unset means "*"; keep that meaning while naming hubd explicitly.
          nix.settings.allowed-users = lib.mkAfter [
            "*"
            "hubd"
          ];

          # bwrap needs user namespaces; make sure a hardened default is not 0.
          boot.kernel.sysctl."user.max_user_namespaces" = lib.mkDefault 65536;

          environment.systemPackages = [ checkIsolation ];

          systemd.services.hubd-acl = {
            description = "ACLs for hubd on registered repos and the state dir";
            wantedBy = [ "multi-user.target" ];
            after = [ "local-fs.target" ];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              ExecStart = aclScript;
            };
          };

          # Workers and checks (cargo, go test -race on all cores) yield to the desktop
          # under load; hard cap keeps 8 of 24 threads free even when the desktop is idle.
          systemd.slices.hub.sliceConfig = {
            CPUWeight = 20;
            IOWeight = 20;
            CPUQuota = "1600%";
          };

          systemd.services.hubd = {
            description = "Claude Hub runner for ${rootUrl}";
            wantedBy = [ "multi-user.target" ];
            after = [
              "local-fs.target"
              "network.target"
            ];
            wants = [ "hubd-acl.service" ];
            # The package wraps its own PATH.
            path = lib.mkForce [ ];
            environment = {
              HOME = stateHome;
              CLAUDE_CONFIG_DIR = "${stateHome}/claude";
              XDG_CONFIG_HOME = "${stateHome}/.config";
              # Post-merge hooks lock + build the dotfiles; HOME here is hubd's, not tagp's.
              HUB_DOTFILES = "${userHome}/nixos-dotfiles";
            };
            serviceConfig = {
              User = "hubd";
              Group = "hubd";
              SupplementaryGroups = [ "hubshare" ];
              StateDirectory = "hubd";
              StateDirectoryMode = "0750";
              # "+" = root, outside the sandbox (state dir ownership, ACL).
              ExecStartPre = [
                "+${preStart}"
                "${gitLink}"
              ];
              LoadCredential = "runner-token:${runnerToken}";
              ExecStart = builtins.concatStringsSep " " [
                "${hubdPkg}/bin/hubd runner"
                "-server ${rootUrl}"
                "-name desktop"
                "-state ${stateDir}"
                "-projects ${cfg.projectsFile}"
                "-kanidm https://auth.ybmn.no"
                "-token-file %d/runner-token"
                # What the root may ask of this machine. git, hooks and
                # env-command stay local only.
                "-allow-remote checks,env-deps,sync,chat,commitmsg,clone"
                # Sessions must not see the data disk outside these dirs.
                "-hide /mnt/bigboi:dev,Games,Godot,SteamLibrary,Programming"
                # The setup chat reads the dirs beside the state dir (read only).
                "-setup-root beside-state"
                # No -wrap flag: hubd always wraps sessions in bwrap and refuses to start without it.
              ];
              Restart = "on-failure";
              RestartSec = 5;

              # Files hubd creates stay group-writable for tagp via hubshare.
              UMask = "0002";

              # Own top-level slice: in system.slice the weight only competed with other
              # services, and system.slice vs user.slice split CPU 50/50 under load.
              Slice = "hub.slice";
              Nice = 10;

              # --- filesystem ---
              ProtectSystem = "strict"; # / read-only except the paths below
              # tmpfs home + binds: only the repos under tagp's home exist for hubd,
              # nothing else of it is even visible (read-only would show the tree).
              ProtectHome = "tmpfs";
              BindPaths = map (p: "-${p}") homeRepos;
              BindReadOnlyPaths = map (p: "-${p}") cfg.extraHomeReadPaths;
              ReadOnlyPaths = map (p: "-${p}") cfg.readPaths;
              # More specific RW paths are applied over the RO parents above.
              ReadWritePaths = map (p: "-${p}") (
                [
                  stateDir
                  (builtins.dirOf cfg.projectsFile)
                ]
                ++ plainRepos
              );
              # Defence in depth: invisible even if a bind or ACL is ever too wide.
              # The token: PID 1 reads it for LoadCredential outside this view.
              InaccessiblePaths = [ "-${runnerToken}" ] ++ map (p: "-${userHome}/${p}") [
                ".config/hub"
                ".ssh"
                ".gnupg"
                ".claude"
                ".claude.json"
                ".config/sops"
                ".config/gh"
                ".local/share/keyrings"
                ".password-store"
                ".bash_history"
                ".zsh_history"
                ".local/share/fish"
                ".mozilla"
                ".librewolf"
                ".config/chromium"
                ".config/discord"
                ".config/vesktop"
                ".config/Signal"
                ".config/Slack"
                ".netrc"
                ".git-credentials"
                ".env"
              ];
              PrivateTmp = true; # own /tmp; bwrap's tmpfs inside is separate
              PrivateDevices = true; # minimal /dev; bwrap `--dev /dev` rebuilds its own

              # --- privileges ---
              NoNewPrivileges = true; # no setuid escalation; bwrap is not setuid here
              CapabilityBoundingSet = ""; # unprivileged bwrap needs no caps (userns grants its own)
              RestrictSUIDSGID = true; # nothing may create setuid files
              LockPersonality = true; # no personality() tricks
              RestrictRealtime = true; # no realtime scheduling
              RemoveIPC = true; # drop SysV IPC when the unit stops

              # --- kernel surface ---
              ProtectKernelModules = true; # no module loading
              ProtectClock = true; # no clock changes
              ProtectProc = "default"; # hubd walks /proc for descendants()
              ProcSubset = "all"; # same reason
              SystemCallArchitectures = "native";
              # bwrap/claude need mount, unshare, setns, pivot_root, capset, seccomp.
              SystemCallFilter = [
                "@system-service"
                "@mount"
                "@pkey"
                "unshare"
                "setns"
                "pivot_root"
                "chroot"
                "capset"
                "seccomp"
                "clone3"
              ];
              SystemCallErrorNumber = "EPERM"; # report, do not kill, on a missed syscall
              # AF_NETLINK: bwrap sets up loopback in --unshare-net via rtnetlink.
              RestrictAddressFamilies = [
                "AF_UNIX"
                "AF_INET"
                "AF_INET6"
                "AF_NETLINK"
              ];
              # Directives left off:
              # RestrictNamespaces       bwrap creates user, mnt, pid, ipc, uts, cgroup, net namespaces.
              # MemoryDenyWriteExecute   Go and node JIT need W+X mappings.
              # ProtectKernelTunables    read-only overmounts on /proc/sys etc. make the kernel
              #                          refuse a fresh procfs in nested user namespaces (bwrap --proc).
              # ProtectKernelLogs        overmounts the file /proc/kmsg: same procfs refusal
              #                          ("bwrap: Can't mount proc on /proc"). Not needed: kmsg is
              #                          root-only, dmesg_restrict=1, syslog() is outside @system-service.
              # ProtectHostname          overmounts /proc/sys/kernel/{hostname,domainname}: same
              #                          refusal. sethostname is outside @system-service; bwrap
              #                          --unshare-uts gives sandboxes their own UTS.
              # ProtectControlGroups     same overmount risk, and bwrap --unshare-cgroup-try;
              #                          retest, enable if bwrap and claude still work.
              # IPAddressAllow           sessions need the internet.
              # ProtectProc=invisible /
              #   ProcSubset=pid         break descendants() and nested /proc mounts.
              # SystemCallFilter ~@privileged  capset/setns live there; bwrap needs them.
            };
          };
        };
      };
  };
}

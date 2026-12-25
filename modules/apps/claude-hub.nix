# claude-hub - managed by the Packages menu
#
# Package and service come from the hub repo (flake input `hub`, see flake.nix).
# `git+file` sees only committed or staged files: commit hub changes, then
# `nix flake update hub` here, or this keeps building the old revision.
#
# Hybrid setup, two independent system units (same user, slice and isolation,
# no Requires/BindsTo: the local hub works with the root down):
#   hubd         local standalone hub, http://hub.local (loopback :8390, LAN
#                read-only :8391, :80 redirects in hosts/tagp/configuration.nix).
#                State /mnt/bigboi/dev/hub-state-local. Proxies the root as hub
#                "root" (-remote-*): UI switcher, `hub --hub root ...`.
#   hubd-runner  runner `desktop` of the root hub.ybmn.no (`hubd runner`): the
#                root keeps its tasks, agents and worktrees stay here, state
#                /mnt/bigboi/dev/hub-state (must not move: root tasks in flight).
#                Only connects out; 127.0.0.1:8393 serves its own sessions.
#
# System scope: hubd runs as its own system user `hubd` so agents it spawns
# only reach what is granted below, not tagp's secrets. The `hub` CLI and
# hubctl stay in tagp's home and talk to the local hubd; `hub --hub root ...`
# or HUB_HUB=root goes through its proxy. A user-set HUB_ADDR/HUB_TOKEN_FILE
# still reaches the root directly (token from the root UI, ~/.config/hub/token).
#
# Tokens and ssh key (owner hubd, 0600; systemd hands each token to ONE unit and
# the ssh key to both as credentials, and hides all files from both units: sessions
# run as hubd and could read them):
#   root-token    (hubd)        root UI -> Settings -> access tokens -> new token
#                               `desktop-local-hub`, then
#     sudo install -m 0600 -o hubd -g hubd /dev/stdin /var/lib/hubd/root-token
#   runner-token  (hubd-runner) the runner's Kanidm API token
#     (same install command, path /var/lib/hubd/runner-token)
#   mealie-token  (hubd-runner) API token created in Mealie (recipe.ybmn.no),
#                               shared by all chat users: they read and write
#                               recipes with it
#     sudo install -m 0600 -o hubd -g hubd /dev/stdin /var/lib/hubd/mealie-token
#   git-ssh-key   (both)        passphrase-less key, public half added with write
#                               access on GitHub and git.ybmn.no (one key, both hosts):
#     sudo install -m 0600 -o hubd -g hubd /dev/stdin /var/lib/hubd/git-ssh-key
#   A unit does not start without the files it is handed: without mealie-token
#   only hubd-runner fails.
# The local state dir is created once by hand (the units fix its ACL, not create it):
#   sudo install -d -m 0750 -o hubd -g hubshare /mnt/bigboi/dev/hub-state-local
#
# Merging a root task: the runner accepts git and push (-allow-remote; hooks stays
# off), so auto merge, auto push and merge clicks in the root UI work. Whoever
# controls the root can merge into and push these repos. Also from the hub.local
# UI (switch to root), or
#   hub --hub root task git FULL-ID merge PROJECT
# env-command is on too, so command requests can be approved in the root UI (also
# from the phone). Cost: whoever controls the root can run any command in a task's
# sandbox here, with network.
#
# Restart test after a switch:
#   systemctl status hubd hubd-runner
#   hub remotes          # root listed and reachable
#   hub --hub root status
#   (and http://hub.local in the browser)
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
        # tagp's `hub` (terminal session, `.mcp.json`) talks to the local hubd
        # (127.0.0.1:8390, hub's own default) and reaches the root with
        # `--hub root` / HUB_HUB=root. A wrapper only for HUB_DIR; a user-set
        # HUB_ADDR / HUB_TOKEN_FILE still wins (direct root access).
        hubCli = pkgs.symlinkJoin {
          name = "hub-cli";
          paths = [ hubPkg ];
          nativeBuildInputs = [ pkgs.makeWrapper ];
          postBuild = ''
            wrapProgram $out/bin/hub --set-default HUB_DIR /mnt/bigboi/dev/home
          '';
        };
        # Worker / reviewer / commit-msg sessions all run at medium effort.
        # hubd runs claude --restricted (user settings ignored), so the flag rides on its claude.
        hubClaude = pkgs.symlinkJoin {
          name = "claude-code-hub";
          paths = [ pkgs.claude-code ];
          nativeBuildInputs = [ pkgs.makeWrapper ];
          # The sonnet/opus aliases still resolve to 5.5 in 2.1.355: point them at 5.6.
          postBuild = ''
            wrapProgram $out/bin/claude \
              --add-flags '--effort medium' \
              --set-default ANTHROPIC_DEFAULT_SONNET_MODEL claude-sonnet-5-6 \
              --set-default ANTHROPIC_DEFAULT_OPUS_MODEL claude-opus-5-6
          '';
        };
        # Service hubd: pnpm + node for the env prepare step (pnpm install --offline).
        hubdPkg = inputs.hub.lib.mkHubd {
          claude = hubClaude;
          extraPath = [
            pkgs.pnpm
            pkgs.nodejs
          ];
        };
        # Runner state (worktrees of root tasks in flight: must not move) and the
        # local hub's own state.
        stateDir = "/mnt/bigboi/dev/hub-state";
        localStateDir = "/mnt/bigboi/dev/hub-state-local";
        stateDirs = [
          stateDir
          localStateDir
        ];
        stateHome = "/var/lib/hubd";
        rootUrl = "https://hub.ybmn.no";
        runnerToken = "${stateHome}/runner-token";
        rootToken = "${stateHome}/root-token";
        mealieToken = "${stateHome}/mealie-token";
        gitSshKey = "${stateHome}/git-ssh-key";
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

        # Runs in the root pre-start. /mnt/bigboi is a nofail
        # disk: creating state dirs before it is mounted would put them on the
        # root fs, hidden once the mount lands (also why this is not tmpfiles).
        waitDisk = ''
          for _ in $(seq 60); do
            mountpoint -q /mnt/bigboi && break
            sleep 1
          done
        '';

        # Top dir only: the tree under it can be huge, existing data gets the
        # one-time recursive command from the migration notes.
        fixState = dir: ''
          mkdir -p ${q dir}
          # Disk root is 0700 tagp: traverse only so the state dir resolves.
          setfacl -m u:hubd:--x /mnt/bigboi
          chown hubd:hubshare ${q dir}
          chmod 2775 ${q dir}
          setfacl -m u:hubd:rwx,u:tagp:rwx,g:hubshare:rwx,m::rwx,d:u:hubd:rwx,d:u:tagp:rwx,d:g:hubshare:rwx,d:m::rwx ${q dir}
        '';

        # Root pre-start: runs outside the sandbox and before the unit's mount
        # namespace is built, so the data disk is mounted when it is set up.
        mkPreStart =
          dirs:
          pkgs.writeShellScript "hubd-pre-start" ''
            export PATH=${tools}
            ${waitDisk}
            # Fail so Restart=on-failure retries.
            if ! mountpoint -q /mnt/bigboi; then
              echo "hubd: /mnt/bigboi not mounted" >&2
              exit 1
            fi
            ${lib.concatMapStrings fixState dirs}
          '';

        # Runs as hubd, not root: hubd owns these dirs and could swap them for
        # symlinks, which a root step would follow. Relinked on every start so a
        # switch that adds a repo applies it; the store file is read-only.
        gitLink = pkgs.writeShellScript "hubd-git-link" ''
          export PATH=${lib.makeBinPath [ pkgs.coreutils ]}
          mkdir -p ${q "${stateHome}/.config/git"}
          ln -sfn ${gitConfig} ${q "${stateHome}/.config/git/config"}
          ln -sfn ${gitIgnore} ${q "${stateHome}/.config/git/ignore"}
        '';

        # tagp's global ignore is not visible to hubd: without this it sees
        # clean repos as dirty (`?? .claude/`) and auto push refuses them.
        gitIgnore = pkgs.writeText "hubd-gitignore" ''
          **/.claude/settings.local.json
          **/.claude/.cc-writes/
        '';

        # Repos are tagp-owned: git and libgit2 (nix git+file inputs) refuse
        # them as hubd without this. Listed one by one, never `*`.
        gitConfig = pkgs.writeText "hubd-gitconfig" ''
          [safe]
          ${lib.concatMapStringsSep "\n" (r: "\tdirectory = ${r}") cfg.repos}
        '';

        # ACL oneshot script and isolation check live in their own file.
        acl = import ./_claude-hub-acl.nix {
          inherit
            pkgs
            lib
            cfg
            userHome
            stateDir
            stateDirs
            homeRepos
            tools
            fixState
            q
            ;
        };
        inherit (acl) aclScript checkIsolation;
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
          # `hub` CLI + hubctl for tagp, against the local hubd.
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

          # hubd's fetch and push (-git-ssh-key uses StrictHostKeyChecking=yes):
          # host keys must be known, and Forgejo listens on 2222.
          programs.ssh.knownHosts = {
            "github.com".publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";
            "[git.ybmn.no]:2222".publicKey = "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQCykOZwMzG0LhqxevkfVp7nsUCEx2i/nZyiVZJIUGrezazDLuzFTHkssFDfC2palEf8s8xf0i6nX95A+t3uqncBTqmbQQe3eEBY9vfqZogUdHufp2HJkL3FGz4oLW9SaXmWWNtjcaK/qaZKVumnrSibNW6w9xIIUsgJcLEPE/dCX/eSBACoB2dOla6ZMDB1hwATdOqISt5r/9uIY7gld9cYfb4kMZQeNT8x5ICxcNCxwmFfx6DYK3rzgVxArLzL8HTLKF/670AZh+ZYxoY45T4JO0ZakPeD7UETGrNu3T/Sdhsg/hPoG85cygKu498l8ntk4SuRtHNTXlHBkildDht8t2ZYMjo/W+M67nYan9UHpftf3kaGY9olmfijJjVqBgGIKiG1235IuEMeaHrGDr7igpv+ogPwV6qhijGMU2lnnTRIqpeFnX89OK66v+//387ANmHFJ9RTt1pPjmz4XL7yhPDxx4WJfmVvk6ju9tcarY1z34zln7JVjv/zrxjoV9uf5L1x8HWQS4y/jfJPXqByMba9TvxRd57QWh4IZ9njmGvM0wD8W8hbOd1HEOV9IZwIbrA4HnEBhdnAN93akUNbFTSJcj9+H5r/BLvklbJ5GmsPBFJEJgsg+72LPqvyQlFjQxPql3T8dPg550iy3SeyBgU4fYPVM8R5ME5rcXV7AQ==";
          };
          programs.ssh.extraConfig = ''
            Host git.ybmn.no
              Port 2222
          '';

          # Workers and checks (cargo, go test -race on all cores) yield to the desktop
          # under load; hard cap keeps 8 of 24 threads free even when the desktop is idle.
          systemd.slices.hub.sliceConfig = {
            CPUWeight = 20;
            IOWeight = 20;
            CPUQuota = "1600%";
          };

          # Same user, slice, grants and isolation for both units; they differ in
          # state dir, credentials and flags.
          systemd.services =
          let
          mkUnit = { description, state, credentials, args }: {
            inherit description;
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
                "+${mkPreStart [ state ]}"
                "${gitLink}"
              ];
              LoadCredential = credentials ++ [ "git-ssh-key:${gitSshKey}" ];
              ExecStart = builtins.concatStringsSep " " (
                [ "${hubdPkg}/bin/hubd" ]
                ++ args
                ++ [
                  # Sessions must not see the data disk outside these dirs.
                  "-hide /mnt/bigboi:dev,Games,Godot,SteamLibrary,Programming"
                  # The setup chat reads the dirs beside the state dir (read only).
                  "-setup-root beside-state"
                  # Fetch and push key; hosts come from programs.ssh below.
                  "-git-ssh-key %d/git-ssh-key"
                  # No -wrap flag: hubd always wraps sessions in bwrap and refuses to start without it.
                ]
              );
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
                  state
                  (builtins.dirOf cfg.projectsFile)
                ]
                ++ plainRepos
              );
              # Defence in depth: invisible even if a bind or ACL is ever too wide.
              # All tokens and the ssh key, in both units: sessions run as hubd and
              # must not read them. PID 1 reads them for LoadCredential outside this view.
              InaccessiblePaths = [ "-${runnerToken}" "-${rootToken}" "-${mealieToken}" "-${gitSshKey}" ] ++ map (p: "-${userHome}/${p}") [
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
        in
        {
          hubd-acl = {
            description = "ACLs for hubd on registered repos and the state dirs";
            wantedBy = [ "multi-user.target" ];
            after = [ "local-fs.target" ];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              ExecStart = aclScript;
            };
          };

          # Local standalone hub: its own store, the root only through the proxy.
          # No dependency on hubd-runner: it must work with the root unreachable.
          hubd = mkUnit {
            description = "Claude Hub (local, hub.local)";
            state = localStateDir;
            credentials = [ "root-token:${rootToken}" ];
            args = [
              "-addr 127.0.0.1:8390"
              "-state ${localStateDir}"
              "-projects ${cfg.projectsFile}"
              "-host hub.local"
              # LAN: read-only listener (see configuration.nix for the :80 redirect).
              "-lan-addr 0.0.0.0:8391"
              "-lan-host 192.168.0.179:8391"
              "-lan-host 192.168.0.179"
              "-remote-name root"
              "-remote-url ${rootUrl}"
              "-remote-token-file %d/root-token"
              # Root tasks for this machine's projects go to the runner below.
              "-remote-runner-name desktop"
              "-remote-runner-addr 127.0.0.1:8393"
            ];
          };

          # Runner of the root hub: holds the worktrees of root tasks, so its
          # state dir stays where it is.
          hubd-runner = mkUnit {
            description = "Claude Hub runner for ${rootUrl}";
            state = stateDir;
            credentials = [
              "runner-token:${runnerToken}"
              "mealie-token:${mealieToken}"
            ];
            args = [
              "runner"
              "-server ${rootUrl}"
              "-name desktop"
              "-state ${stateDir}"
              "-projects ${cfg.projectsFile}"
              "-kanidm https://auth.ybmn.no"
              "-token-file %d/runner-token"
              # What the root may ask of this machine. git (merge) and push
              # are on for auto merge / auto push. env-command is on so the
              # user can approve command requests in the root UI; the cost:
              # whoever controls the root can run any command in a task's
              # sandbox here, with network. hooks stays off.
              "-allow-remote checks,env-deps,env-command,sync,chat,commitmsg,clone,git,push"
              # Mealie tools for the chats above: reads and writes, unconfirmed.
              "-mealie-url https://recipe.ybmn.no"
              "-mealie-key-file %d/mealie-token"
              "-mealie-mcp ${inputs.hub.packages.${pkgs.stdenv.hostPlatform.system}.mealie-mcp-server}/bin/mealie-mcp-server"
            ];
          };
          };
        };
      };
  };
}

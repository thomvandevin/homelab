# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running 'nixos-help').

{
  config,
  lib,
  pkgs,
  meta,
  ...
}:

{
  imports = [ ];

  nix = {
    package = pkgs.nix;
    extraOptions = ''
      experimental-features = nix-command flakes
    '';
    gc = {
      automatic = true;
      dates = "daily";
      options = "--delete-older-than 5d";
    };
  };

  # Configure sops secrets
  sops.defaultSopsFile = ./secrets.yaml;

  # This will automatically import SSH keys as age keys
  sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];

  # Secrets used in configuration
  sops.secrets.tailscale-auth-key = { };
  sops.secrets.k3s-token = { };

  # Use the systemd-boot EFI boot loader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  # /boot is 127 MB and a kernel with its initrd takes about 57, so it holds the running system and one to go back to.
  # The builder clears what falls outside the limit before it writes, so a new kernel always finds room.
  boot.loader.systemd-boot.configurationLimit = 2;
  boot.initrd.compressorArgs = [ "-19" "-T0" ];

  # Matter devices are onboarded over BLE before they join Thread. Home Assistant
  # drives hci0 and relays it to the Matter server's /ble proxy endpoint.
  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
  };

  networking.hostName = meta.hostname; # Define your hostname.
  # Pick only one of the below networking options.
  # networking.wireless.enable = true;  # Enables wireless support via wpa_supplicant.
  networking.networkmanager.enable = true; # Easiest to use and most distros use this by default.
  # Static, not DHCP: homelab-0 serves the LAN's DHCP (AdGuard), so it cannot lease
  # its own address, and the cluster must come up without it.
  # Without this NM creates its own DHCP profile at boot and can activate it before
  # `lan` is loaded; homelab-0 would then ask itself for an address.
  networking.networkmanager.settings.main.no-auto-default = "*";
  networking.networkmanager.ensureProfiles.profiles.lan = {
    connection = {
      id = "lan";
      type = "ethernet";
      interface-name = meta.interface;
      autoconnect-priority = 100;
    };
    ipv4 = {
      method = "manual";
      address1 = "${meta.ip}/24,192.168.178.1";
      dns = "9.9.9.9;1.1.1.1;";
    };
    ipv6.method = "auto";
  };

  # Set your time zone.
  time.timeZone = "Europe/Amsterdam";

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  # Select internationalisation properties.
  i18n.defaultLocale = "en_US.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "nl_NL.UTF-8";
    LC_IDENTIFICATION = "nl_NL.UTF-8";
    LC_MEASUREMENT = "nl_NL.UTF-8";
    LC_MONETARY = "nl_NL.UTF-8";
    LC_NAME = "nl_NL.UTF-8";
    LC_NUMERIC = "nl_NL.UTF-8";
    LC_PAPER = "nl_NL.UTF-8";
    LC_TELEPHONE = "nl_NL.UTF-8";
    LC_TIME = "nl_NL.UTF-8";
  };

  # Fixes for longhorn
  systemd.tmpfiles.rules = [
    "L+ /usr/local/bin - - - - /run/current-system/sw/bin/"
    # Longhorn replicas are sparse files under random 4K writes; btrfs CoW
    # multiplies the physical writes, and nodatacow is filesystem-wide, so the
    # attribute goes on the directory and new replica files inherit it
    "d /var/lib/longhorn 0700 root root -"
    "h /var/lib/longhorn - - - - +C"
  ];
  virtualisation.docker.logDriver = "json-file";

  # Delete stale Longhorn webhooks on boot to prevent deadlock.
  # Longhorn webhooks intercept Node resources with failurePolicy=Fail.
  # After a reboot, Longhorn pods aren't running yet to serve the webhooks,
  # which blocks k3s/flannel from annotating the Node, preventing all pod
  # networking from initializing. Longhorn manager recreates these webhooks
  # once its pods are running.
  systemd.services.k3s-longhorn-webhook-cleanup = lib.mkIf (meta.role == "server") {
    description = "Delete stale Longhorn admission webhooks to prevent boot deadlock";
    after = [ "k3s.service" ];
    requires = [ "k3s.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    path = [ pkgs.k3s pkgs.coreutils ];
    script = ''
      export KUBECONFIG=/etc/rancher/k3s/k3s.yaml

      # Wait for the API server to be reachable
      for i in $(seq 1 30); do
        if k3s kubectl get nodes > /dev/null 2>&1; then
          break
        fi
        sleep 2
      done

      k3s kubectl delete validatingwebhookconfiguration longhorn-webhook-validator --ignore-not-found
      k3s kubectl delete mutatingwebhookconfiguration longhorn-webhook-mutator --ignore-not-found
    '';
  };

  # Enable the X11 windowing system.
  # services.xserver.enable = true;

  # Configure keymap in X11
  # services.xserver.xkb.layout = "us";
  # services.xserver.xkb.options = "eurosign:e,caps:escape";
  # CoreDNS forwards to the resolv.conf the kubelet hands it. The host's own
  # resolv.conf is Tailscale's MagicDNS, which fails for minutes whenever
  # tailscaled rebinds (ISP prefix changes), taking all cluster DNS with it.
  # Tailnet names go to MagicDNS through the coredns-custom ConfigMap instead.
  # Not the router: it forwards to AdGuard, and cluster workloads stay unfiltered.
  environment.etc."k3s/resolv.conf".text = ''
    search snowy-gorgon.ts.net
    nameserver 9.9.9.9
    nameserver 1.1.1.1
  '';

  services.k3s = lib.mkMerge [
    {
      enable = true;
      role = meta.role;
      # there is no swap, so the kubelet must evict before the kernel runs out;
      # setting one hard threshold zeroes the unset ones, so all are listed
      extraKubeletConfig = {
        # The kubelet caps all pods together at what is left. The 16 GB workers need
        # 2Gi outside the pods for k3s, containerd and the iSCSI sessions; with less,
        # a heavy CI job stalls the whole node.
        systemReserved = {
          cpu = "500m";
          memory = if meta.role == "agent" then "2Gi" else "1Gi";
        };
        evictionHard = {
          "memory.available" = "500Mi";
          "nodefs.available" = "10%";
          "nodefs.inodesFree" = "5%";
          "imagefs.available" = "15%";
          "imagefs.inodesFree" = "5%";
        };
        # Images share the root disk with Longhorn, which stops placing replicas
        # below 25% free; the default 85% trigger let CI images fill homelab-1 past
        # that, so clean up from 60% and drop images unused for a week
        imageGCHighThresholdPercent = 60;
        imageGCLowThresholdPercent = 50;
        imageMaximumGCAge = "168h";
      };
    }
    (lib.mkIf (meta.role == "server") {
      clusterInit = true;
      extraFlags = toString [
        "--write-kubeconfig-mode \"0644\""
        "--disable servicelb"
        "--disable traefik"
        "--disable local-storage"
        "--resolv-conf /etc/k3s/resolv.conf"
      ];
    })
    (lib.mkIf (meta.role == "agent") {
      serverAddr = "https://192.168.178.151:6443";
      tokenFile = config.sops.secrets.k3s-token.path;
      # the kubelet may not self-assign node-role.kubernetes.io labels, so
      # workloads select on this one instead
      nodeLabel = [ "thomvandev.in/role=worker" ];
      extraFlags = "--resolv-conf /etc/k3s/resolv.conf";
      # drain this node's pods on reboot or poweroff instead of letting them
      # time out on the control plane
      gracefulNodeShutdown.enable = true;
    })
  ];

  # Without swap, a node short on memory thrashes on page cache instead of
  # OOM-killing, and the kubelet sees that cache as available, so it never
  # evicts. systemd-oomd watches memory pressure on the pod QoS slices and kills
  # the pod with the most reclaim activity once pressure stays above the limit.
  # Drop-ins, because the kubelet creates these slices itself.
  systemd.slices = lib.genAttrs [ "kubepods-burstable" "kubepods-besteffort" ] (_: {
    overrideStrategy = "asDropin";
    sliceConfig = {
      ManagedOOMMemoryPressure = "kill";
      ManagedOOMMemoryPressureLimit = "60%";
    };
  });

  services.openiscsi = {
    enable = true;
    name = "iqn.2016-04.com.open-iscsi:${meta.hostname}";
  };
  # Longhorn volumes run over iscsid's live sessions: restarting it in a switch
  # drops them and races iscsid.socket, which then fails the switch. A new
  # iscsid takes effect on the next reboot.
  systemd.services.iscsid.restartIfChanged = false;

  # Nobody has a password: SSH takes keys only, sudo asks for none and the console logs in by itself. This repo is
  # public, so a hash would not belong here either.
  users.mutableUsers = false;
  users.users.homelab = {
    isNormalUser = true;
    description = "homelab";
    extraGroups = [
      "networkmanager"
      "wheel"
    ];
    packages = with pkgs; [
      tree
      nano
    ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL0dyepv7Mynvj4EqLWfM0DtAz20ZI8+AfU/qhHiAsXP thomvandevin@thomvandevin-macbook.local"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBR653yMYwe9MQkwYTR0QUQu1cFAcgzxKIGqd6iIlz1o tvandevin@LMAC-N6CFJ7CWGC"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBCwVdk8rESs6g0+PGHDupz2ZyVePs7j2XQACRksX5JP workspace"
    ];
  };

  # Define a user account for GitHub runner
  users.users.github = {
    isNormalUser = true;
    extraGroups = [ "wheel" ]; # Enable 'sudo' for the user.
    packages = with pkgs; [

    ];
    openssh.authorizedKeys.keys = [
      "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQDUniQG2A2RLUqANeJl17uN5tHI0YVKFlDZWYB3TrIWh9OIQyFPiL1py2qP4J5Fzf1n/OpAr2T65ZCzqI6/N+dCcwfkkKMJzxe6AT7Ol7sigUUAFMm4u4Rc5BE9MqYU4lCM2oriYWUAyERbnbvUSG+Zxa1PHQGAo7MvMBPOFbePIIIwqxOK6fn+GgMxL8UrDGUfMuh0TMR4bmcnoruEC7lzmjg7oFyOl2XGHtqZHluOLp3fKel8g8go+0OaK6GuqbZewq11P0p/vxu/yOYt/oSPAqhMwahn+HhCncqlU1mj7Hq7X6y8iRCqFyDruUs4RpL+oNml1Wlpg9KAeS5/mCaVPXGz8X35UYEHoG2/c6tf9q+NTMrUnygQiNWBdjuBx9ljW4ii7xpF9t2oeTbcIdfihNGbJf6pJHDW7l/pOKvReBlkIYjo/7ClZvHrCXlKC/+3vkhPF5YfOwGHiZiAjlvGtZCQJlHW/nio6qDUQDoPLDsczqs7Q8ep0nAlWVuhM/B9syJ0ZCkUBsh+oL4dCAK2SGRH3li54ymA17Yd5z5ruowY/CtHmMVEzMwfeZHvqytFA35rniK5PD1M6Xu65lmVZQjpZLyaBA4khoJB2T9OW9mV9vqSwowgolMXN1yiEZk8QsQkQ9cLl7R9MT4EvSK2m5pME+Qps2t9aKwyGlgiuw== thomvandevin@thomvandevin-macbook.local"
    ];
  };

  # nixos-anywhere fix
  security.sudo.wheelNeedsPassword = false;

  # Enable automatic login for the user.
  services.getty.autologinUser = "homelab";

  # Allow unfree packages
  nixpkgs.config.allowUnfree = true;

  # List packages installed in system profile. To search, run:
  # $ nix search wget
  environment.systemPackages = with pkgs; [
    k3s
    cifs-utils
    nfs-utils
    git
    jq
    tailscale
    bat
    smartmontools
    # Longhorn formats every volume ext4, so recovering one from a replica image
    # needs e2fsck; the image is always dirty when copied from a live volume
    e2fsprogs
  ];

  # The SSD this cluster replaced died while SMART said FAILING_NOW and nobody saw it.
  # smartd appends each warning to /var/log/smart-warnings; the alerts-watch CronJob
  # (apps/templates/alerts.yaml) reads that file through the kubelet and sends it to
  # Pushover. Short test nightly at 02:00, long test Saturdays at 03:00.
  services.smartd = {
    enable = true;
    autodetect = true;
    notifications.wall.enable = false;
    defaults.monitored =
      let
        warn = pkgs.writeShellScript "smartd-warning" ''
          echo "$(${pkgs.coreutils}/bin/date -u +%FT%TZ) $SMARTD_DEVICE $SMARTD_FAILTYPE: $SMARTD_MESSAGE" >> /var/log/smart-warnings
        '';
      in
      "-a -o on -S on -s (S/.././02|L/../../6/03) -m <nomailer> -M exec ${warn}";
  };

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  # List services that you want to enable:

  # Enable the OpenSSH daemon.
  services.openssh = {
    enable = true;
    allowSFTP = false;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };

  # fail2ban
  services.fail2ban = {
    enable = true;
    # Ban IP after 5 failures
    maxretry = 5;
    ignoreIP = [
      "10.0.0.0/8" # k8s
      "192.168.0.0/16" # home network
      "100.64.0.0/10" # tailscale
    ];
  };

  # Open ports in the firewall.
  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  networking.firewall.enable = false;

  services.tailscale = {
    enable = true;
    openFirewall = true;
  };

  # create a oneshot job to authenticate to Tailscale
  systemd.services.tailscale-autoconnect = {
    description = "Automatic connection to Tailscale";

    # make sure tailscale is running before trying to connect to tailscale
    after = [
      "network-pre.target"
      "tailscaled.service"
    ];
    wants = [
      "network-pre.target"
      "tailscaled.service"
    ];
    wantedBy = [ "multi-user.target" ];

    # set this service as a oneshot job
    serviceConfig.Type = "oneshot";

    # have the job run this shell script
    script = with pkgs; ''
      # wait for tailscaled to settle
      sleep 2

      # check if we are already authenticated to tailscale
      status="$(${tailscale}/bin/tailscale status -json | ${jq}/bin/jq -r .BackendState)"
      if [ "$status" = "Running" ]; then # if so, then do nothing
        exit 0
      fi

      # otherwise authenticate with tailscale
      ${tailscale}/bin/tailscale up -authkey $(cat ${config.sops.secrets.tailscale-auth-key.path})
    '';
  };

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It's perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "24.11"; # Did you read the comment?

}

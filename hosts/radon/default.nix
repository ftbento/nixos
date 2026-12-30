# radon — personal workstation

{ config, lib, pkgs, inputs, users, ... }:

let
in
{
  imports = [
    ./hardware-configuration.nix
    ../../profiles/core.nix
    ../../profiles/desktop.nix
    ../../modules/core/gpu/amd.nix  # host-specific GPU driver
    ../../modules/software/prismlauncher.nix  # Prism Launcher (GTNH single-player)
    users.benjidev                  # primary user account (home/benjidev.nix)
  ];

  networking.hostName = "radon";
  workstation.user = "benjidev";

  # --- Static LAN IP on ethernet -------------------------------------------
  # radon's stable LAN address: 10.8.90.228. NetworkManager is already
  # enabled by the desktop profile, so the profile is declared the NM way.
  # The DHCP wifi (wlo1) is left completely alone as an ignored failover;
  # `autoconnect-priority` makes this wired profile win over the auto-created
  # "Wired connection 1" NM keeps around.
  networking.networkmanager.ensureProfiles.profiles.wired-enp8s0 = {
    connection = {
      id = "wired-enp8s0";
      type = "ethernet";
      interface-name = "enp8s0";
      autoconnect = true;
      autoconnect-priority = 100;
    };
    ipv4 = {
      method = "manual";
      address1 = "10.8.90.228/24,10.8.90.1";
      dns = "1.1.1.1;8.8.8.8;";
      dns-search = "";
      route-metric = 100;
    };
    ipv6 = {
      method = "auto";
      addr-gen-mode = "stable-privacy";
      dns-search = "";
    };
  };

  # Wake-on-LAN for the wired NIC so argon can power radon on after a
  # power loss / full shutdown. Also enable "Wake on PCIe/LAN" in BIOS and
  # disable ErP/deep power-off modes that cut standby power to the NIC.
  networking.interfaces.enp8s0.wakeOnLan.enable = true;

  # Auto-login into the Hyprland desktop session on boot so Sunshine (a user
  # service tied to graphical-session.target) starts without local interaction.
  # This is mainly for the rare power-loss/full-shutdown case (normal flow is
  # suspend/resume). It does NOT remove the account password or make sudo
  # passwordless; the session is locked immediately on start (see hypridle/exec
  # below) so physical console access still requires the password.
  services.displayManager.autoLogin = {
    enable = true;
    user = config.workstation.user;
  };
  services.displayManager.defaultSession = "hyprland-uwsm";

  # --- Tailscale SSH (remote recovery) -------------------------------------
  # Lets tailnet members ssh into radon using their Tailscale identity instead
  # of a host sshd/authorized_keys. `tailscale set --ssh` is applied at boot by
  # the NixOS module; the tailnet ACL policy must contain an `ssh` rule (see
  # the tailnet admin console). Port 22 on tailscale0 is opened for the
  # tailscaled SSH listener.
  services.tailscale.extraSetFlags = [ "--ssh" ];
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 22 ];


  # Auto-mount data drives (mounted by systemd at boot; nofail = won't block boot if absent)
  fileSystems."/mnt/games" = {
    device = "/dev/disk/by-uuid/9f0c7685-7d74-496d-94a1-f5fd7e6e21db"; # sdb1 ext4 "Games"
    fsType = "ext4";
    options = [ "nofail" "noatime" ];
  };

  fileSystems."/mnt/windows" = {
    device = "/dev/disk/by-uuid/5652DA3D52DA2213"; # sda3 ntfs "Basic data partition"
    fsType = "ntfs3";
    options = [ "nofail" "x-systemd.device-timeout=5" "ro" "uid=1000" "gid=100" "fmask=0111" "dmask=000" ];
  };

  fileSystems."/mnt/zorin" = {
    device = "/dev/disk/by-uuid/3d97e9d6-17f8-46b9-ab8c-c9f5acf2a2d2"; # nvme0n1p1 ext4 (Zorin OS)
    fsType = "ext4";
    options = [ "nofail" "ro" "noatime" ]; # read-only so NixOS never writes to Zorin's root
  };

  # Run AppImages directly via binfmt_misc
  programs.appimage = {
    enable = true;
    binfmt = true;
    # Some AppImages' bundled GIO TLS module needs libgnutls.so.30 from the
    # appimage-run FHS environment (e.g. SatisfactoryModManager HTTPS).
    package = pkgs.appimage-run.override {
      extraPkgs = pkgs: [ pkgs.gnutls ];
    };
  };

  # Run dynamically-linked, non-Nix binaries (e.g. prebuilt game servers/tools)
  programs.nix-ld.enable = true;

  # Host-specific system packages
  environment.systemPackages = with pkgs; [
    inputs.zen-browser.packages.${pkgs.stdenv.hostPlatform.system}.default
    sbctl  # create/enroll Secure Boot keys, re-sign the bootloader
  ];

  boot = {
    loader = {
      # The MSI firmware ignores BootOrder changes made by the OS and only
      # follows its own boot priority list. Don't let NixOS delete/recreate the
      # working "Limine" entry (that risks the BIOS dropping it again); the
      # entry is managed from the BIOS and the F11 menu. Limine is still
      # installed at the path that entry uses.
      efi.canTouchEfiVariables = false;

      # Limine replaces GRUB so the bootloader can be signed with sbctl for
      # UEFI Secure Boot, and so Windows (on its own ESP) can be chainloaded.
      # Limine signs itself during activation; the keys are enrolled into the
      # firmware separately, only after the signed loader has been verified
      # booting with Secure Boot still off.
      limine = {
        enable = true;
        maxGenerations = 5;  # max 5 versions in bootloader
        enableEditor = false;  # no `init=/bin/sh` root escape at the menu

        # Override the default (which follows canTouchEfiVariables) so Limine
        # still installs to \EFI\limine\BOOTX64.EFI, the path the existing
        # "Limine" NVRAM entry points at, instead of \EFI\BOOT\BOOTX64.EFI.
        efiInstallAsRemovable = false;

        # Note: this MSI PRO Z690-A does not follow the UEFI BootOrder variable
        # on its own. "Limine" must also be first in the BIOS boot priority
        # list; once set there, this managed entry is what the firmware boots.

        # Windows Boot Manager lives on the Windows SSD's ESP, separate from
        # NixOS's ESP. Chainload it by GPT partition GUID so it is independent
        # of drive enumeration. Limine lets the firmware verify the Microsoft
        # signature when Secure Boot is active.
        extraEntries = ''
          /Windows Boot Manager
            comment: Windows (500 GB SSD)
            protocol: efi
            path: guid(37a823d9-174c-419a-bf75-3546adcbf718):/EFI/Microsoft/Boot/bootmgfw.efi
        '';

        secureBoot = {
          # Limine is signed with our own sbctl key. Once `sbctl enroll-keys`
          # enrolls that key (plus Microsoft's, for Windows), the firmware
          # will verify Limine before booting it.
          enable = true;
        };
      };
    };
  };

  # Host-specific display state that the desktop profile deliberately keeps out
  # of the shared layer: Hyprland monitor/workspace layout lives in host.lua and
#   Noctalia wallpapers/widgets live here too. (The lock screen is hyprlock
  #   everywhere — hyprland.lua Super+Escape + Noctalia session Lock action.)
  home-manager.users.${config.workstation.user} = {
    # tmux is opted in per-host rather than from the shared user profile
    # (home/benjidev.nix), so it stays off on other machines unless their host
    # file imports home/modules/tmux.nix and sets home.tmux.enable too.
    imports = [
      ../../home/modules/tmux.nix
      ../../home/modules/lazyvim.nix
    ];
    home.tmux.enable = true;

    # LazyVim replaces the simple shared nvim config on this host.
    home.nvim.enable = false;
    home.lazyvim.enable = true;

    # Stylix's neovim theme injects `require('mini.base16')` into init.lua,
    # which runs before Home Manager's packdir plugins are on the runtimepath,
    # so it fails. Disable stylix's neovim target for now; LazyVim brings its
    # own colorscheme (catppuccin).
    stylix.targets.neovim.enable = false;

    xdg.configFile."hypr/host.lua".source = ./hyprland-host.lua;

    # Open PDFs in Zen (the browser installed above) rather than LibreOffice
    # Draw, which otherwise claims application/pdf as its default handler.
    # Zen's bundled pdf.js viewer renders local files passed on the CLI.
    xdg.mimeApps.defaultApplications."application/pdf" = "zen-beta.desktop";

    programs.noctalia.settings = {
      # Pixelfed default.jpg on every output.
      wallpaper = {
        enabled = true;
        default.path = "/home/benjidev/Pictures/Wallpapers/default.jpg";
        monitors."DP-5".path     = "/home/benjidev/Pictures/Wallpapers/default.jpg";
        monitors."HDMI-A-5".path = "/home/benjidev/Pictures/Wallpapers/default.jpg";
      };

      # Desktop widgets configured in the GUI (audio visualizer, clock,
      # weather) on DP-5.
      desktop_widgets = {
        schema_version = 2;
        widget_order = [
          "desktop-widget-0000000000000001"
          "desktop-widget-0000000000000002"
          "desktop-widget-0000000000000004"
        ];
        grid = {
          cell_size = 16;
          major_interval = 4;
          visible = true;
        };
        widget = {
          "desktop-widget-0000000000000001" = {
            box_height = 80.0;
            box_width = 2560.0;
            cx = 1280.0;
            cy = 72.0;
            flip_y = true;
            output = "DP-5";
            placement_height = 1440.0;
            placement_width = 2560.0;
            rotation = 0.0;
            type = "audio_visualizer";
            settings = {
              background = false;
              bands = 100;
              centered = false;
              mirrored = true;
              reversed = false;
              show_when_idle = false;
            };
          };
          "desktop-widget-0000000000000002" = {
            box_height = 240.0;
            box_width = 304.0;
            cx = 1864.0;
            cy = 320.0;
            output = "DP-5";
            placement_height = 1440.0;
            placement_width = 2560.0;
            rotation = 0.0;
            type = "clock";
            settings = {
              background = false;
              clock_style = "analog";
              color = "on_surface";
              font_family = "";
              shadow = true;
              timezone = "America/New_York";
            };
          };
          "desktop-widget-0000000000000004" = {
            box_height = 64.0;
            box_width = 160.0;
            cx = 1872.0;
            cy = 464.0;
            output = "DP-5";
            placement_height = 1440.0;
            placement_width = 2560.0;
            rotation = 0.0;
            type = "weather";
            settings = {
              background = false;
              shadow = true;
              show_forecast = false;
            };
          };
        };
      };
    };
  };

  # System state version - DO NOT CHANGE this after first install
  system.stateVersion = "26.05";
}
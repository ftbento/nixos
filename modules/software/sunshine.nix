{ config, ... }:
{
  # Sunshine (Moonlight game-stream host) — lets a Moonlight client take over
  # this machine's desktop. The NixOS module registers a systemd *user* unit
  # started with graphical-session.target; pair clients and change settings at
  # https://localhost:47990.
  services.sunshine = {
    enable = true;
    autoStart = true;
    # Wayland (Hyprland) uses KMS/DRM capture, which requires CAP_SYS_ADMIN.
    # Only needed because the session is Wayland — drop it for an Xorg one.
    capSysAdmin = true;
    # Reachable over the tailnet only (see the tailscale0 rules below), not the
    # LAN. Localhost (the web UI) stays reachable regardless.
    openFirewall = false;

    # Pin the capture backend and display. Automatic capture mode probes the
    # XDG portal on every start, which pops up the desktop's screen picker; the
    # actual stream already uses wlroots (wlr) capture, so forcing it here skips
    # the prompt without changing how frames are captured. DP-5 is the primary
    # 2560x1440 monitor (see the wlgrab monitor list in sunshine.log).
    # NOTE: supplying settings makes this Nix-generated config authoritative —
    # these values can no longer be edited from Sunshine's web UI.
    settings = {
      capture = "wlr";
      output_name = "DP-5";
    };
  };

  # Sunshine ports, restricted to the Tailscale interface. Moonlight clients
  # must therefore be on the same tailnet.
  networking.firewall.interfaces."tailscale0" = {
    allowedTCPPorts = [ 47984 47989 47990 48010 ];
    allowedUDPPorts = [ 47998 47999 48000 48002 48010 ];
  };

  # Virtual mouse/keyboard emulation for streamed input. The Sunshine module
  # already enables hardware.uinput (kernel module, udev rule and "uinput"
  # group); the desktop user just needs to be in that group to use it.
  users.users.${config.workstation.user}.extraGroups = [ "uinput" ];
}

# Server networking baseline.
#
# Single purpose: a firewall and network stack for a headless server with a
# fixed address — no NetworkManager, no DHCP, nftables with a small open-port
# set, tailscale interface trusted. The actual addresses/gateways are static
# and provider-specific, so they live in the host config, not here.
{
  config,
  lib,
  ...
}:

let
  cfg = config.modules.firewall;
in

{
  options.modules.firewall = {
    enable = lib.mkEnableOption "server network/firewall baseline";

    openPorts = lib.mkOption {
      type = lib.types.listOf lib.types.port;
      default = [ ];
      description = ''
        TCP ports to open on the public interface.

        TCP only. A UDP listener needs `openPortsUDP` — nftables keeps the two
        protocols in separate sets, so a voice port listed here opens nothing.
      '';
    };

    openPortsUDP = lib.mkOption {
      type = lib.types.listOf lib.types.port;
      default = [ ];
      example = [
        9987
        25565
      ];
      description = ''
        UDP ports to open on the public interface.

        Needed for anything that is not TCP: TeamSpeak voice, the UDP half of a
        game server's allocation, VPN and DNS listeners. Listing a port here has
        no effect on TCP; the two sets are independent.
      '';
    };

    openPortRanges = lib.mkOption {
      type = lib.types.listOf (lib.types.attrsOf lib.types.port);
      default = [ ];
      example = [
        {
          from = 25565;
          to = 25599;
        }
      ];
      description = ''
        Inclusive TCP port ranges, as `{ from = 25565; to = 25599; }`.

        Prefer this over `openPorts` for anything the *provider* hands out a
        block of, such as game-server allocations. Listing 35 consecutive ports
        one by one encodes the same set while implying each one was chosen.

        nftables expands a range into its port set, so a range does not make the
        ruleset cheaper to match — it makes it cheaper to read and harder to get
        wrong.
      '';
    };

    openPortRangesUDP = lib.mkOption {
      type = lib.types.listOf (lib.types.attrsOf lib.types.port);
      default = [ ];
      example = [
        {
          from = 25565;
          to = 25599;
        }
      ];
      description = ''
        Inclusive UDP port ranges, same shape as `openPortRanges`.

        Needed for the UDP half of a game-server allocation: wings publishes
        both protocols for every allocated port, and a server listed only under
        TCP accepts the connection and then carries no traffic.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    networking = {
      useNetworkd = true;
      useDHCP = false;
      nftables.enable = true;
      firewall = {
        enable = true;
        # Ranges are passed straight through: NixOS accepts
        # `allowedTCPPortRanges = [ { from; to; } ]` and the option type is the
        # same attrset, so no expansion is needed here.
        allowedTCPPorts = cfg.openPorts;
        allowedTCPPortRanges = cfg.openPortRanges;
        allowedUDPPorts = cfg.openPortsUDP;
        allowedUDPPortRanges = cfg.openPortRangesUDP;
        # `tailscale up --ssh` terminates in tailscaled, but admin traffic to
        # the tailnet address should not be fought over by nftables.
        trustedInterfaces = [ "tailscale0" ];
      };
      # Mail servers must not depend on MagicDNS; hosts set real resolvers.
      resolvconf.enable = false;
    };
  };
}

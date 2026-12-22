{ config, lib, pkgs, ... }:

{
  nixpkgs.config.allowUnfreePredicate = pkg:
    builtins.elem (lib.getName pkg) [
      "tqsdk-ctpse"
      "tqsdk-sm"
      "ib-gateway"
      "ibapi"
    ];

  system.services.bestmcp = {
      process.argv = [
        (lib.getExe pkgs.bestmcp)
        "serve"
        "--config"
        "/run/credentials/bestmcp.service/config.toml"
      ];

      systemd.service = {
        environment.HOME = "/var/lib/bestmcp";

        serviceConfig = {
          DynamicUser = true;
          StateDirectory = "bestmcp";
          WorkingDirectory = "/var/lib/bestmcp";
          LoadCredential = "config.toml:/etc/bestmcp/config.toml";
          Restart = "on-failure";
        };
      };
  };

  services.caddy = {
    enable = true;
    environmentFile = "/var/lib/caddy/api.env";

    virtualHosts."${config.networking.hostName}.dsoleaf.top".extraConfig = ''
      @api path /api /api/*

      handle @api {
        @authorized expression `size({env.API_KEY}) == 64 && {header.X-Api-Key} == {env.API_KEY}`

        handle @authorized {
          handle /api/mcp/bestmcp {
            rewrite * /mcp
            reverse_proxy 127.0.0.1:8000 {
              header_up Host {upstream_hostport}
              header_up -X-Api-Key
            }
          }
        }
      }
    '';
  };
}

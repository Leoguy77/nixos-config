# Reverse proxy for asuna — replaces the traefik + docker-label setup.
#
# Traefik earned its place here through `providers.docker`, discovering routers
# from container labels. Since the services are declared in Nix instead, that
# advantage is gone and its routers → middlewares → services indirection only
# adds a layer for ~5 vhosts. nginx expresses each site as one attrset.
#
# Certificates are HTTP-01 via `enableACME`, the same shape hosts/mail uses.
# That matters for two reasons:
#   * DNS-01 would need the Cloudflare token readable by the ACME unit, i.e.
#     another sops secret wired into this host. HTTP-01 needs nothing.
#   * `meshview.aero-gaming.de` is in a zone this repo does not publish (see
#     hosts/asuna/migration/README.md §6). HTTP-01 does not care who publishes
#     the zone, only that the record resolves to this box — which it does.
{ config, myvars, ... }:
let
  # Every backend listens on loopback. nginx owns :80 and :443, so container
  # ports are remapped host-side rather than published publicly — which is also
  # what closes the ufw bypass documented in the migration notes (docker's
  # DOCKER chain used to expose 3000/9090/51821 straight to the internet).
  #
  # CONTRACT: these three numbers are half of a two-way agreement. The service
  # modules that declare the containers must publish to exactly these host
  # ports, or every request here returns 502. Keep the comments in both places.
  #
  # Measured on the old box, which is why they are not all the upstream port:
  #   wing      internal 8080 -> 8082, because 8080 is the panel's
  #   meshview  internal 8081 -> 8081, unchanged
  #
  # The panel is NOT in this list any more. It is no longer a container on a
  # TCP port: `services.pelican-panel` with `webserver = "none"` serves PHP
  # through php-fpm's unix socket, so its vhost uses fastcgi below.
  wingPort = 8082;
  meshviewPort = 8081;
  fpmSocket = "/run/phpfpm/pelican.sock";
  panelRoot = "/var/lib/pelican-panel/www/public";

  # Lifted from modules/nixos/mail.nix so both vhost sets send the same headers.
  secHeaders = ''
    add_header Strict-Transport-Security "max-age=31536000" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;
    add_header X-Frame-Options "SAMEORIGIN" always;
    add_header Permissions-Policy "geolocation=(), microphone=(), camera=(), payment=()" always;
  '';
in
{
  security.acme = {
    acceptTerms = true;
    defaults.email = myvars.email;
  };

  services.nginx = {
    enable = true;
    recommendedOptimisation = true;
    recommendedTlsSettings = true;
    serverTokens = false;

    virtualHosts = {
      # Pelican panel. Replaces the `pelican-secure` router.
      #
      # fastcgi, not proxyPass: the panel module hands PHP to php-fpm on a unix
      # socket and runs no web server of its own. A proxyPass here would be
      # 502 on every request.
      "pelican.lsinfra.de" = {
        enableACME = true;
        forceSSL = true;
        extraConfig = secHeaders;
        root = panelRoot;
        locations."/" = {
          index = "index.php";
          tryFiles = "$uri $uri/ /index.php?$query_string";
        };
        locations."~ \\.php$".extraConfig = ''
          include ${config.services.nginx.package}/conf/fastcgi_params;
          fastcgi_pass unix:${fpmSocket};
          fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
        '';
        locations."~ /\\.ht".extraConfig = "deny all;";
      };

      # Wings. The panel's node row is `wing.lsinfra.de` port 443, so it reaches
      # wings through here. Wings speaks websockets for its console, hence
      # proxyWebsockets; without it the server console hangs on connect.
      "wing.lsinfra.de" = {
        enableACME = true;
        forceSSL = true;
        extraConfig = secHeaders;
        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString wingPort}";
          proxyWebsockets = true;
          extraConfig = ''
            proxy_read_timeout 3600s;
            proxy_send_timeout 3600s;
          '';
        };
      };

      # Meshview's own hostname. `cors` was a traefik middleware granting `*`
      # on three headers — reproduced per-location because nginx drops every
      # `add_header` in a block that defines its own.
      "meshview.lsinfra.de" = {
        enableACME = true;
        forceSSL = true;
        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString meshviewPort}";
          proxyWebsockets = true;
          extraConfig = secHeaders + ''
            add_header Access-Control-Allow-Origin "*" always;
            add_header Access-Control-Allow-Methods "*" always;
            add_header Access-Control-Allow-Headers "*" always;
          '';
        };
      };

      # The old name, kept as a permanent redirect — this is traefik's
      # `redirect-to-newdomain` (redirectregex ^https?://meshview.aero-gaming.de/(.*)
      # → https://meshview.lsinfra.de/${1}, permanent = true).
      "meshview.aero-gaming.de" = {
        enableACME = true;
        forceSSL = true;
        locations."/".return = "301 https://meshview.lsinfra.de$request_uri";
      };
    };
  };
}

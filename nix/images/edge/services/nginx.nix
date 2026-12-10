# Copyright (C) 2026  wormt <209373679+wormt@users.noreply.github.com>
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU Affero General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU Affero General Public License for more details.
#
# You should have received a copy of the GNU Affero General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

{ pkgs, inputs, ... }:

let
  roc-packages = {
    "5A3CxTLQNwJ4g1Fx1DCCx7du6bytCLUKJ6KnJ7f19JyG" = pkgs.fetchurl {
      url = "https://github.com/lukewilliamboswell/basic-ssg/releases/download/0.16.2/5A3CxTLQNwJ4g1Fx1DCCx7du6bytCLUKJ6KnJ7f19JyG.tar.zst";
      hash = "sha256-p3AJTRwXW2gOH0BDRGNfAIi0OoXV246K/bq+CwEgfS4=";
    };
    "7YfABZPwJAXtLBY2vm8FqMyGAtNxncCJ65HdNKHFGNnE" = pkgs.fetchurl {
      url = "https://github.com/roc-lang/path/releases/download/4.0.0/7YfABZPwJAXtLBY2vm8FqMyGAtNxncCJ65HdNKHFGNnE.tar.zst";
      hash = "sha256-Q1SZx/+081fSlW47soAqgSZPby9QyJbJkT+4b3vHUrs=";
    };
    "8mU1KkLF5L8UhHVrYwY66QCwH73omXWgDuwhn26ZjJab" = pkgs.fetchurl {
      url = "https://github.com/niclas-ahden/roc-xml/releases/download/2.0.5/8mU1KkLF5L8UhHVrYwY66QCwH73omXWgDuwhn26ZjJab.tar.zst";
      hash = "sha256-dma69NIWUIIT7Fu5xCmpnih0MtZEuF3HONIw800MsLc=";
    };
  };

  blog =
    pkgs.runCommand "blog-www"
      {
        nativeBuildInputs = [
          inputs.roc-overlay.packages.x86_64-linux."nightly-2026-11-26-890d6c8"
          pkgs.dart-sass
          pkgs.lightningcss
          pkgs.zstd
        ];
      }
      ''
        cp -r ${../../../../package} package
        cp -r ${../../../../content} content

        export HOME="$PWD"
        export XDG_CACHE_HOME="$HOME/.cache"
        export ROC_CACHE_DIR="$XDG_CACHE_HOME/roc"
        mkdir -p "$ROC_CACHE_DIR/packages"
        ${pkgs.lib.concatStringsSep "\n" (
          pkgs.lib.mapAttrsToList (name: tarball: ''
            mkdir -p "$ROC_CACHE_DIR/packages/${name}"
            tar --zstd -xf ${tarball} -C "$ROC_CACHE_DIR/packages/${name}"
          '') roc-packages
        )}

        roc build package/Render.roc --output=render
        mkdir -p css
        sass --style=expanded --no-source-map package/styles/main.scss | lightningcss --minify -o css/site.css
        ./render ./content/ ./www/
        for f in article base home; do
          sass --style=expanded --no-source-map package/styles/$f.scss | lightningcss --minify -o css/$f.css
        done
        mkdir -p $out/var/www/blog
        cp -r www/. $out/var/www/blog/
        cp -r css $out/var/www/blog/css
        cp -r package/badges $out/var/www/blog/badges
        cp -r content/images $out/var/www/blog/images
      '';
  # nginx needs certs at start time, but also has to be running to serve /var/www/challenges
  # so start it with a fake cert.
  init-cert = pkgs.writeShellScript "nginx-init-cert" ''
    set -eu
    umask 077
    mkdir -p /etc/nginx/certs
    chmod 700 /etc/nginx/certs
    for domain in brainworm.homes awk.brainworm.homes; do
      if [ ! -s "/etc/nginx/certs/$domain.key" ]; then
        ${pkgs.openssl}/bin/openssl genrsa -out "/etc/nginx/certs/$domain.key" 4096
      fi
      if [ ! -s "/etc/nginx/certs/$domain.crt" ]; then
        ${pkgs.openssl}/bin/openssl req -x509 -new \
          -key "/etc/nginx/certs/$domain.key" \
          -subj "/CN=$domain" \
          -days 2 \
          -out "/etc/nginx/certs/$domain.crt"
      fi
    done
  '';

  init-cert-path = builtins.unsafeDiscardStringContext "${init-cert}";
  nginx-bin-path = builtins.unsafeDiscardStringContext "${pkgs.nginx}/bin/nginx";

  nginx-closure = pkgs.closureInfo {
    rootPaths = [
      pkgs.nginx
      blog
    ];
  };
in
{
  environment.systemPackages = [ pkgs.nginx ];

  layeredImage.contents = [ blog ];

  users.groups.nginx = { };
  users.users.nginx = {
    isSystemUser = true;
    group = "nginx";
    description = "NGINX web server";
    home = "/etc/nginx";
    createHome = true;
    shell = "${pkgs.shadow}/bin/nologin";
  };

  selinux.fileContexts = {
    "/var/www/challenges(/.*)?" = "httpd_sys_content_t";
    "/nix/store/[a-z0-9][^/]*-nginx-[^/]+/bin/nginx" = "httpd_exec_t";
    "/nix/store/[a-z0-9][^/]*-nginx-[^/]+/conf(/.*)?" = "httpd_config_t";
    "/nix/store/[a-z0-9][^/]*-blog-www(/.*)?" = "httpd_sys_content_t";
    "/etc/nginx(/.*)?" = "httpd_config_t";
    "/var/log/nginx(/.*)?" = "httpd_log_t";

    # writeShellScript outputs not covered by caliga
    "${init-cert-path}" = "bin_t";
  };

  systemd.tmpfiles.settings."20-nginx-etc" = {
    "/etc/nginx".d = {
      mode = "0700";
      user = "nginx";
      group = "nginx";
    };
    "/etc/nginx".Z = { };
  };

  systemd.tmpfiles.settings."20-nginx-var-log" = {
    "/var/log/nginx".d = {
      mode = "0700";
      user = "nginx";
      group = "nginx";
    };
    "/var/log/nginx".Z = { };
  };

  systemd.tmpfiles.settings."20-challenges-var-www" = {
    "/var/www/challenges".d = {
      mode = "0755";
      user = "root";
      group = "root";
    };
    "/var/www/challenges".Z = { };
  };

  systemd.tmpfiles.settings."20-nginx-bin"."${nginx-bin-path}".Z = { };

  environment.etc."nginx/nginx.conf".text = ''
    user nginx nginx;
    worker_processes auto;
    error_log syslog:server=unix:/dev/log,nohostname error;
    pid /run/nginx/nginx.pid;
    daemon off;

    events {
      worker_connections 1024;
    }

    http {
      include ${pkgs.nginx}/conf/mime.types;
      default_type application/octet-stream;
      sendfile on;
      keepalive_timeout 65;
      access_log syslog:server=unix:/dev/log,nohostname;
      limit_req_zone $binary_remote_addr zone=awk_api:10m rate=10r/s;

      server {
        listen 443 ssl default_server;
        listen [::]:443 ssl default_server;
        server_name brainworm.homes _;
        http2 on;

        ssl_certificate /etc/nginx/certs/brainworm.homes.crt;
        ssl_certificate_key /etc/nginx/certs/brainworm.homes.key;

        client_max_body_size 16m;
        ignore_invalid_headers off;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host $http_host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        add_header Strict-Transport-Security "max-age=31536000";
        add_header Content-Security-Policy "default-src 'none';style-src 'self';img-src 'self';media-src 'self';base-uri 'none';sandbox allow-scripts;upgrade-insecure-requests;frame-ancestors 'none'";

        root ${blog}/var/www/blog;
        index index.html;

        location / {
          try_files $uri $uri/ =404;
        }
      }

      server {
        listen 443 ssl;
        listen [::]:443 ssl;
        server_name awk.brainworm.homes;
        http2 on;

        ssl_certificate /etc/nginx/certs/awk.brainworm.homes.crt;
        ssl_certificate_key /etc/nginx/certs/awk.brainworm.homes.key;

        add_header Strict-Transport-Security "max-age=31536000";

        location = / {
          return 302 /v1/;
        }

        location /v1 {
          limit_req zone=awk_api burst=20 nodelay;
          client_max_body_size 256k;
          include ${pkgs.nginx}/conf/fastcgi_params;
          fastcgi_param SCRIPT_FILENAME /usr/local/libexec/awk-cgi;
          fastcgi_param DOCUMENT_URI $uri;
          fastcgi_connect_timeout 2s;
          fastcgi_read_timeout 5s;
          fastcgi_send_timeout 5s;
          fastcgi_pass unix:/run/awk-api/fcgiwrap.sock;
        }

        location / {
          return 404;
        }
      }

      server {
        listen 80;
        listen [::]:80;
        server_name _;

        root ${blog}/var/www/blog;
        index index.html;

        location /.well-known/acme-challenge/ {
          default_type "text/plain";
          alias /var/www/challenges/;
        }
        location / {
          try_files $uri $uri/ =404;
        }
      }
    }
  '';

  # environment.etc files are owned by root so we have to be world readable
  environment.etc."nginx/nginx.conf".mode = "0644";

  systemd.services.nginx-store-relabel = {
    description = "Relabel the nginx store closure for SELinux";
    before = [ "nginx.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "/bin/sh -c '/usr/sbin/restorecon -RFvi $(cat ${nginx-closure}/store-paths)'";
    };
  };

  systemd.services.nginx = {
    description = "NGINX";
    requires = [ "nginx-store-relabel.service" ];
    after = [
      "nginx-store-relabel.service"
      "network.target"
    ];
    wantedBy = [ "multi-user.target" ];

    serviceConfig = {
      Type = "simple";
      AmbientCapabilities = [ "CAP_NET_BIND_SERVICE" ];
      RuntimeDirectory = "nginx";
      ExecStartPre = [
        "+/usr/sbin/restorecon -RFvi /etc/nginx /run/nginx /var/log/nginx /var/www/challenges"
        init-cert
        "+/usr/sbin/restorecon -RFvi /etc/nginx /run/nginx"
      ];
      ExecStart = "${pkgs.nginx}/bin/nginx -c /etc/nginx/nginx.conf";
      ExecReload = "${pkgs.nginx}/bin/nginx -s reload -c /etc/nginx/nginx.conf";
      ExecStop = "${pkgs.nginx}/bin/nginx -s quit -c /etc/nginx/nginx.conf";
      Restart = "on-failure";
      User = "nginx";
      Group = "nginx";
    };
  };
}

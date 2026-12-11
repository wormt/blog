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

{
  pkgs,
  awk-wasm,
  awkCgiEnv,
  ...
}:

let
  awk-cgi = pkgs.runCommand "awk-cgi" { } ''
    install -Dm755 ${../../../../scripts/awk-cgi/awk_cgi.py} $out/usr/local/libexec/awk-cgi
    substituteInPlace $out/usr/local/libexec/awk-cgi \
      --replace-fail "/usr/bin/env python3" "${awkCgiEnv}/bin/python" \
      --replace-fail "@wasmtime@" "${pkgs.wasmtime}/bin/wasmtime" \
      --replace-fail "@awk_cwasm@" "${awk-wasm}/share/awk/awk.cwasm"
  '';

  awk-closure = pkgs.closureInfo {
    rootPaths = [
      pkgs.fcgiwrap
      pkgs.wasmtime
      awkCgiEnv
      awk-wasm
      awk-cgi
    ];
  };
in
{
  layeredImage.contents = [ awk-cgi ];

  users.groups.awk-api = { };
  users.users.awk-api = {
    isSystemUser = true;
    group = "awk-api";
    description = "AWK WASI CGI API";
    home = "/run/awk-api";
    shell = "${pkgs.shadow}/bin/nologin";
  };

  selinux.fileContexts = {
    "/run/awk-api(/.*)?" = "httpd_var_run_t";
    "/nix/store/[a-z0-9][^/]*-fcgiwrap-[^/]+/bin/fcgiwrap" = "httpd_exec_t";
    "/nix/store/[a-z0-9][^/]*-wasmtime-[^/]+/bin/wasmtime" = "bin_t";
    "/nix/store/[a-z0-9][^/]*-awk-wasm-[^/]+/share/awk/awk\\.cwasm" = "lib_t";
    "/nix/store/[a-z0-9][^/]*-awk-cgi/usr/local/libexec/awk-cgi" = "bin_t";
    "/nix/store/[a-z0-9][^/]*-awk-cgi-env/pyvenv\\.cfg" = "usr_t";
  };

  systemd.tmpfiles.settings."20-awk-api-run" = {
    "/run/awk-api".d = {
      mode = "0755";
      user = "root";
      group = "root";
    };
    "/run/awk-api".Z = { };
  };

  systemd.services.awk-store-relabel = {
    description = "Relabel the awk-api store closure for SELinux";
    before = [
      "awk-fcgiwrap.socket"
      "awk-fcgiwrap.service"
      "nginx.service"
    ];
    wantedBy = [
      "sockets.target"
      "multi-user.target"
    ];
    unitConfig.DefaultDependencies = false;
    after = [ "local-fs.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "/bin/sh -c '/usr/sbin/restorecon -RFvi /run/awk-api $(cat ${awk-closure}/store-paths); if /usr/sbin/selinuxenabled; then /usr/sbin/setsebool httpd_execmem on; fi'";
    };
  };

  systemd.sockets.awk-fcgiwrap = {
    description = "FastCGI wrapper socket for AWK API";
    requires = [ "awk-store-relabel.service" ];
    after = [ "awk-store-relabel.service" ];
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      ListenStream = "/run/awk-api/fcgiwrap.sock";
      SocketUser = "awk-api";
      SocketGroup = "nginx";
      SocketMode = "0660";
      DirectoryMode = "0755";
    };
  };

  systemd.services.awk-fcgiwrap = {
    description = "FastCGI wrapper for AWK WASI API";
    requires = [
      "awk-store-relabel.service"
      "awk-fcgiwrap.socket"
    ];
    after = [
      "awk-store-relabel.service"
      "awk-fcgiwrap.socket"
    ];
    serviceConfig = {
      Type = "simple";
      ExecStartPre = [ "+/usr/sbin/restorecon -RFvi /run/awk-api" ];
      ExecStart = "${pkgs.fcgiwrap}/bin/fcgiwrap -f -c 4";
      User = "awk-api";
      Group = "nginx";
      PrivateNetwork = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      NoNewPrivileges = true;
      MemoryMax = "256M";
      CPUQuota = "150%";
      Restart = "on-failure";
      RestartSec = "2s";
    };
  };
}

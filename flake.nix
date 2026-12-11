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
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    wormtpkgs.url = "github:wormt/nixpkgs";
    roc-overlay.url = "github:roc-lang/roc-overlay";
    roc-overlay.inputs.nixpkgs.follows = "nixpkgs";
    pyproject-nix = {
      url = "github:pyproject-nix/pyproject.nix";
      inputs.nixpkgs.follows = "wormtpkgs";
    };
    uv2nix = {
      url = "github:pyproject-nix/uv2nix";
      inputs.nixpkgs.follows = "wormtpkgs";
      inputs.pyproject-nix.follows = "pyproject-nix";
    };
    pyproject-build-systems = {
      url = "github:pyproject-nix/build-system-pkgs";
      inputs.nixpkgs.follows = "wormtpkgs";
      inputs.pyproject-nix.follows = "pyproject-nix";
      inputs.uv2nix.follows = "uv2nix";
    };
    nix-caliga = {
      url = "github:nix-caliga/nix-caliga/8ac61548814799cdd24638e277711aa828c2b6aa";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    bootc-image-prefetcher = {
      url = "github:nix-caliga/bootc-image-prefetcher/071f6fa9d9fdbb8272faf4b00b25ed060fbb407a";
      flake = false;
    };
    osbuild-src = {
      url = "github:osbuild/osbuild/05d245c8e9a4615bc05b9bbcd79324625d24cfbc";
      flake = false;
    };
    awk-src = {
      url = "github:wormt/awk";
      flake = false;
    };
  };

  outputs =
    inputs@{
      nixpkgs,
      roc-overlay,
      pyproject-nix,
      uv2nix,
      pyproject-build-systems,
      nix-caliga,
      osbuild-src,
      awk-src,
      ...
    }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};

      sass = pkgs.dart-sass;

      roc = roc-overlay.packages.${system}."nightly-2026-11-26-890d6c8";

      vhdWorkspace = uv2nix.lib.workspace.loadWorkspace { workspaceRoot = ./scripts/vhd; };
      vhdPythonBase = pkgs.callPackage pyproject-nix.build.packages { python = pkgs.python314; };
      vhdPython = vhdPythonBase.overrideScope (
        pkgs.lib.composeManyExtensions [
          pyproject-build-systems.overlays.wheel
          (vhdWorkspace.mkPyprojectOverlay { sourcePreference = "wheel"; })
        ]
      );
      vhdEnv = vhdPython.mkVirtualEnv "vhd-env" vhdWorkspace.deps.default;
      vhdDevEnv = vhdPython.mkVirtualEnv "vhd-dev-env" vhdWorkspace.deps.all;

      awkCgiWorkspace = uv2nix.lib.workspace.loadWorkspace { workspaceRoot = ./scripts/awk-cgi; };
      awkCgiPythonBase = pkgs.callPackage pyproject-nix.build.packages { python = pkgs.python314; };
      awkCgiPython = awkCgiPythonBase.overrideScope (
        pkgs.lib.composeManyExtensions [
          pyproject-build-systems.overlays.wheel
          (awkCgiWorkspace.mkPyprojectOverlay { sourcePreference = "wheel"; })
        ]
      );
      awkCgiEnv = awkCgiPython.mkVirtualEnv "awk-cgi-env" awkCgiWorkspace.deps.default;
      bootcHostPrepareRoot = pkgs.writeText "bootc-host-prepare-root.conf" ''
        [composefs]
        enabled = yes
        [sysroot]
        readonly = true
      '';
      osbuildModules = pkgs.runCommand "osbuild-modules-193" { nativeBuildInputs = [ vhdEnv ]; } ''
        mkdir -p "$out"
        cp -R \
          ${osbuild-src}/devices \
          ${osbuild-src}/inputs \
          ${osbuild-src}/mounts \
          ${osbuild-src}/osbuild \
          ${osbuild-src}/runners \
          ${osbuild-src}/schemas \
          ${osbuild-src}/sources \
          ${osbuild-src}/stages \
          "$out/"
        chmod -R u+w "$out"
        patchShebangs "$out"
        substituteInPlace "$out/osbuild/buildroot.py" \
          --replace-fail \
            '        mounts = []' \
            '        mounts = ["--dir", "/nix", "--ro-bind", "/nix/store", "/nix/store"]' \
          --replace-fail \
            '            "PATH": "/usr/sbin:/usr/bin",' \
            '            "PATH": os.getenv("PATH", "/usr/sbin:/usr/bin"),' \
          --replace-fail \
            '        mounts += ["--dir", "/etc"]' \
            '        mounts += ["--dir", "/etc", "--dir", "/etc/ostree", "--ro-bind", "${bootcHostPrepareRoot}", "/etc/ostree/prepare-root.conf"]'

        test -f "$out/osbuild/__init__.py"
        grep -Fq -- '"--ro-bind", "/nix/store", "/nix/store"' "$out/osbuild/buildroot.py"
        grep -Fq -- '"PATH": os.getenv("PATH"' "$out/osbuild/buildroot.py"
        grep -Fq -- '"/etc/ostree/prepare-root.conf"' "$out/osbuild/buildroot.py"
      '';
      bootupctlBios = pkgs.writeShellApplication {
        name = "bootupctl";
        text = ''
          if (( $# >= 2 )) && [[ $1 == backend && $2 == install ]]; then
            exec /usr/bin/bootupctl backend install --component BIOS "''${@:3}"
          fi
          exec /usr/bin/bootupctl "$@"
        '';
      };
      vhdRuntimeInputs = [
        bootupctlBios
        vhdEnv
        pkgs.bootc
        pkgs.bubblewrap
        pkgs.coreutils
        pkgs.curl
        pkgs.e2fsprogs
        pkgs.ostree
        pkgs.qemu-utils
        pkgs.skopeo
        pkgs.util-linux
      ];
      awk-wasm = pkgs.stdenv.mkDerivation {
        pname = "awk-wasm";
        version = "20121220";
        src = awk-src;
        nativeBuildInputs = [
          pkgs.bison
          pkgs.wasmtime
          pkgs.zig
        ];
        buildPhase = ''
          runHook preBuild
          export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-global-cache"
          export ZIG_LOCAL_CACHE_DIR="$TMPDIR/zig-local-cache"
          mkdir -p "$ZIG_GLOBAL_CACHE_DIR" "$ZIG_LOCAL_CACHE_DIR"

          bison -d -o ytab.c awkgram.y
          cp ytab.h awkgram.tab.h
          $CC -o maketab maketab.c -I.
          ./maketab ytab.h > proctab.c

          zig cc -DWASI -D__wasi__ -D_WASI_EMULATED_SIGNAL -O2 \
            -target wasm32-wasi -Wl,--export-memory -mllvm -wasm-enable-sjlj \
            main.c lex.c parse.c run.c b.c lib.c tran.c ytab.c proctab.c wasi_stub.c \
            -o awk.wasm

          wasmtime compile -C cache=n --target x86_64-unknown-linux-gnu -W epoch-interruption=y awk.wasm -o awk.cwasm
          runHook postBuild
        '';
        installPhase = ''
          runHook preInstall
          install -Dm644 awk.wasm "$out/share/awk/awk.wasm"
          install -Dm644 awk.cwasm "$out/share/awk/awk.cwasm"
          runHook postInstall
        '';
      };

      edge = nix-caliga.lib.makeCaligaConfigurations {
        inherit pkgs;
        specialArgs = { inherit inputs awk-wasm awkCgiEnv; };
        modules = [
          ./nix/images/edge
          ./nix/images/edge/users
          ./nix/images/edge/services
        ];
      };
      imageTar = pkgs.runCommand "blog-image.tar" { } ''
        mkdir -p "$out"
        ${edge.config.build.image} > "$out/image.tar"
      '';
      vhd = pkgs.writeShellApplication {
        name = "blog-vhd";
        runtimeInputs = vhdRuntimeInputs;
        text = ''
          if (( EUID != 0 )); then
            echo "blog-vhd must run as root because osbuild needs loop devices and mount privileges" >&2
            exit 1
          fi
          if (( $# != 1 )); then
            echo "usage: blog-vhd OUTPUT.vhd" >&2
            exit 2
          fi

          export PYTHONPATH=${osbuildModules}''${PYTHONPATH:+:$PYTHONPATH}
          exec python ${./scripts/vhd/vhd.py} \
            --libdir ${osbuildModules} \
            --skopeo ${pkgs.skopeo}/bin/skopeo \
            ${imageTar}/image.tar \
            "$1"
        '';
      };
    in
    {
      caligaConfigurations.${system}.edge = edge;

      packages.${system} = {
        default = vhd;
        inherit imageTar vhd awk-wasm;
      };

      apps.${system} = {
        vhd = {
          type = "app";
          program = "${vhd}/bin/blog-vhd";
        };

        build = {
          type = "app";
          program = "${
            pkgs.writeShellApplication {
              name = "blog-build";
              runtimeInputs = [
                roc
              ];
              text = ''
                echo "[blog] building renderer..."
                roc build package/Render.roc --output=render
              '';
            }
          }/bin/blog-build";
        };

        css = {
          type = "app";
          program = "${
            pkgs.writeShellApplication {
              name = "blog-css";
              runtimeInputs = [
                sass
                pkgs.lightningcss
              ];
              text = ''
                echo "[blog] processing CSS..."
                sass --style=expanded --no-source-map package/styles/main.scss | lightningcss --minify -o www/css/site.css
                for f in article base home; do
                  sass --style=expanded --no-source-map package/styles/$f.scss | lightningcss --minify -o www/css/$f.css
                done
              '';
            }
          }/bin/blog-css";
        };

        ssg = {
          type = "app";
          program = "${
            pkgs.writeShellApplication {
              name = "blog-ssg";
              runtimeInputs = [ pkgs.coreutils ];
              text = ''
                echo "[blog] rendering HTML..."
                ./render ./content/ ./www/
                cp -r package/badges www/badges
                mkdir -p www/images
                cp -r content/images/. www/images/
              '';
            }
          }/bin/blog-ssg";
        };

        render = {
          type = "app";
          program = "${
            pkgs.writeShellApplication {
              name = "blog-render";
              runtimeInputs = [
                sass
                pkgs.coreutils
                pkgs.lightningcss
              ];
              text = ''
                echo "[blog] processing CSS..."
                sass --style=expanded --no-source-map package/styles/main.scss | lightningcss --minify -o www/css/site.css
                for f in article base home; do
                  sass --style=expanded --no-source-map package/styles/$f.scss | lightningcss --minify -o www/css/$f.css
                done
                echo "[blog] rendering HTML..."
                ./render ./content/ ./www/
                cp -r package/badges www/badges
                mkdir -p www/images
                cp -r content/images/. www/images/
              '';
            }
          }/bin/blog-render";
        };

        all = {
          type = "app";
          program = "${
            pkgs.writeShellApplication {
              name = "blog-all";
              runtimeInputs = [
                roc
                sass
                pkgs.coreutils
                pkgs.lightningcss
              ];
              text = ''
                echo "[blog] building renderer..."
                roc build package/Render.roc --output=render
                echo "[blog] processing CSS..."
                sass --style=expanded --no-source-map package/styles/main.scss | lightningcss --minify -o www/css/site.css
                for f in article base home; do
                  sass --style=expanded --no-source-map package/styles/$f.scss | lightningcss --minify -o www/css/$f.css
                done
                echo "[blog] rendering HTML..."
                ./render ./content/ ./www/
                cp -r package/badges www/badges
                mkdir -p www/images
                cp -r content/images/. www/images/
              '';
            }
          }/bin/blog-all";
        };
      };

      devShells.${system}.default = pkgs.mkShell {
        packages = [
          roc
          pkgs.nixd
          pkgs.nixfmt
          pkgs.racket
          pkgs.opentofu
          pkgs.tofu-ls
          pkgs.yamllint
          pkgs.just
          pkgs.just-lsp
          pkgs.nushell
          sass
          pkgs.lightningcss
          pkgs.javaPackages.compiler.temurin-bin.jdk-25
          pkgs.jdt-language-server
          pkgs.lombok
          pkgs.azure-cli
          pkgs.pulumi
          pkgs.pulumiPackages.pulumi-java
          pkgs.pulumiPackages.pulumi-azure-native
          pkgs.pulumiPackages.pulumi-random
          pkgs.pulumiPackages.pulumi-command
          pkgs.google-java-format
          pkgs.gradle
          pkgs.uv
          vhdDevEnv
        ];

        shellHook = ''
          export LOMBOK_PATH="${pkgs.lombok}/share/java/lombok.jar"
          raco pkg install --auto --skip-installed --user racket-langserver
        '';
      };
    };
}

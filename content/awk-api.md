---
title: AWK as a Service
date: 2026-12-11
tags: awk, wasm, nix
description: how to use awk.brainworm.homes/v1/
---

## The endpoint

i compiled a 14-year-old copy of One True AWK from [wormt/awk](https://github.com/wormt/awk) to WASI and exposed it as a REST API at `https://awk.brainworm.homes/v1/`! It accepts `POST` with `multipart/form-data` and rejects every other HTTP method.

## Examples

Upload a `.awk` file and a data file with `curl -F`:

`curl -s -F 'program=@script.awk' -F 'input=@data.csv' https://awk.brainworm.homes/v1/`

Render a Sierpinski triangle:

```sh
curl -s --form-string \
  'program=BEGIN{n=63;a[32]=1;for(r=0;r<16;r++){s="";for(i=1;i<=n;i++){s=s (a[i]?"#":" ");b[i]=(a[i-1]!=a[i+1])}print s;for(i=1;i<=n;i++)a[i]=b[i]}}' \
  https://awk.brainworm.homes/v1/
```

If you need `-F` or `-v`, set `FS` and your variables inside `BEGIN { ... }`. The endpoint only takes `program` and `input`.

## How it is built+ran

Nix builds `awk.wasm` with `bison` and [Zig](https://codeberg.org/ziglang/zig) to a wasm32-wasi target, then compiles it with [wasmtime](https://wasmtime.dev) into `awk.cwasm`.

```sh
wasmtime compile -C cache=n --target x86_64-unknown-linux-gnu \
  -W epoch-interruption=y awk.wasm -o awk.cwasm
```

On a VM, a web server proxies `/v1` over a unix socket to [fcgiwrap](https://github.com/gnosek/fcgiwrap). That invokes 130 lines of Python code. The script parses the body and passes it to awk.cwasm

```python
cmd = [
    WASMTIME, 'run', '-C', 'cache=n', '--allow-precompiled',
    '-W', f'timeout={TIMEOUT_MS}ms',
    '-W', f'max-memory-size={MAX_MEM}',
    '--argv0', 'awk', AWK_CWASM, '-safe', '--', req.program,
]
```
